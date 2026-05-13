#!/bin/bash
# =============================================================================
# IMCP Microservices — One-Click Deployment Script
# Run inside WSL:  bash /mnt/c/Users/sjw/Desktop/deploy/deploy.sh
# Or from Git Bash: MSYS_NO_PATHCONV=1 wsl bash /mnt/c/Users/sjw/Desktop/deploy/deploy.sh
# =============================================================================
set -euo pipefail

# ===================== 可配置项 =====================
PROJECT_ROOT="/mnt/c/Users/sjw/Desktop/deploy"
BACKEND_SOURCE="${BACKEND_SOURCE:-}"       # 后端源码路径（可选，留空则使用预编译JAR）
FRONTEND_SOURCE="${FRONTEND_SOURCE:-}"     # 前端源码路径（可选，留空则跳过前端构建）
SKIP_DOCKER_INSTALL="${SKIP_DOCKER_INSTALL:-false}"
SKIP_INFRA="${SKIP_INFRA:-false}"
SKIP_BACKEND="${SKIP_BACKEND:-false}"
SKIP_FRONTEND="${SKIP_FRONTEND:-false}"

# ===================== 颜色 =====================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

# ===================== 日志函数 =====================
log_info()  { echo -e "${BLUE}[INFO]${NC}  $(date '+%H:%M:%S') $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC}    $(date '+%H:%M:%S') $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $(date '+%H:%M:%S') $*"; }
log_err()   { echo -e "${RED}[ERROR]${NC} $(date '+%H:%M:%S') $*"; }
log_phase() { echo ""; echo -e "${CYAN}============================================================${NC}"; echo -e "${CYAN}  $*${NC}"; echo -e "${CYAN}============================================================${NC}"; }

# ===================== 工具函数 =====================
check_cmd() { command -v "$1" &>/dev/null; }

wait_for_health() {
    local url=$1 name=$2 max_wait=${3:-120}
    log_info "等待 ${name} 就绪 (${url}) ..."
    local start=$(date +%s)
    while true; do
        if curl -sf --connect-timeout 3 "${url}" &>/dev/null; then
            log_ok "${name} 已就绪"
            return 0
        fi
        local elapsed=$(($(date +%s) - start))
        if [ "$elapsed" -ge "$max_wait" ]; then
            log_err "${name} 健康检查超时 (${max_wait}s)"
            return 1
        fi
        printf "." >&2
        sleep 2
    done
}

confirm() {
    local msg=$1
    read -r -p "$(echo -e "${YELLOW}${msg} [y/N]:${NC} ")" reply
    case "$reply" in
        [Yy]*) return 0 ;;
        *) return 1 ;;
    esac
}

# ===================== Phase 0: 环境检查 =====================
phase0_prereq() {
    log_phase "Phase 0: 前置检查"

    # 检查是否在 WSL/Linux 环境
    if ! uname -a | grep -qi "linux"; then
        log_err "请在 WSL 或 Linux 环境中运行此脚本"
        exit 1
    fi
    log_ok "运行环境: $(uname -o)"

    # 检查 Docker
    if check_cmd docker; then
        log_ok "Docker CLI: $(docker --version 2>/dev/null | head -1)"
    else
        log_warn "Docker 未安装"
        SKIP_DOCKER_INSTALL=false
    fi

    # 检查 Docker daemon
    if docker info &>/dev/null; then
        log_ok "Docker daemon 运行中"
    else
        log_warn "Docker daemon 未运行，尝试启动..."
        sudo systemctl start docker 2>/dev/null || sudo service docker start 2>/dev/null || {
            log_err "无法启动 Docker daemon，请手动启动后重试"
            exit 1
        }
        sleep 2
        if docker info &>/dev/null; then
            log_ok "Docker daemon 已启动"
        else
            log_err "Docker daemon 启动失败"
            log_info "请检查: sudo systemctl status docker"
            exit 1
        fi
    fi

    # 检查 docker compose 插件
    if docker compose version &>/dev/null; then
        log_ok "Docker Compose: $(docker compose version --short 2>/dev/null)"
    else
        log_err "docker compose 插件未安装，请先安装 docker-compose-plugin"
        exit 1
    fi

    # 检查端口占用
    local ports=(80 443 3306 6379 1433 8080 8081 8848 9000 9001 9969)
    local occupied=false
    for port in "${ports[@]}"; do
        if ss -tlnp 2>/dev/null | grep -q ":${port} "; then
            log_warn "端口 ${port} 已被占用"
            occupied=true
        fi
    done
    if [ "$occupied" = true ]; then
        confirm "部分端口被占用，继续部署？" || exit 0
    else
        log_ok "所有目标端口空闲"
    fi

    # 检查项目目录
    if [ -d "$PROJECT_ROOT" ]; then
        log_ok "项目目录: ${PROJECT_ROOT}"
    else
        log_err "项目目录不存在: ${PROJECT_ROOT}"
        exit 1
    fi
}

# ===================== Phase 1: 安装 Docker =====================
phase1_install_docker() {
    if [ "$SKIP_DOCKER_INSTALL" = true ] || check_cmd docker; then
        log_info "Phase 1: Docker 已安装，跳过"
        return 0
    fi
    log_phase "Phase 1: 离线安装 Docker"

    local docker_dir="${PROJECT_ROOT}/0.install_docker/offline_deb"
    if [ -d "$docker_dir" ] && ls "$docker_dir"/*.deb &>/dev/null; then
        log_info "检测到离线安装包，正在安装..."
        cd "$docker_dir"
        sudo apt-get update -qq
        sudo apt install -y ./*.deb
        sudo systemctl enable docker
        sudo systemctl start docker
        sleep 2
        if docker info &>/dev/null; then
            log_ok "Docker 安装并启动成功"
        else
            log_err "Docker 安装失败"
            exit 1
        fi
    else
        log_info "未找到离线包，尝试在线安装 Docker..."
        curl -fsSL https://get.docker.com | sudo bash
        sudo systemctl enable docker
        sudo systemctl start docker
        log_ok "Docker 在线安装完成"
    fi
}

# ===================== Phase 2: 主机目录 & 配置 =====================
phase2_host_setup() {
    log_phase "Phase 2: 主机环境准备"

    # 创建 nginx 相关目录
    local nginx_dirs=(
        /opt/nginx/html
        /opt/nginx/conf.d
        /opt/nginx/certs
    )
    for dir in "${nginx_dirs[@]}"; do
        if [ ! -d "$dir" ]; then
            sudo mkdir -p "$dir"
            log_info "创建目录: ${dir}"
        fi
    done

    # 复制 nginx 主配置文件
    local src_nginx_conf="${PROJECT_ROOT}/2.base_infrastructure/nginx_conf/nginx.conf"
    if [ -f "$src_nginx_conf" ]; then
        sudo cp "$src_nginx_conf" /opt/nginx/nginx.conf
        log_ok "Nginx 主配置 → /opt/nginx/nginx.conf"
    else
        log_warn "未找到 nginx 配置模板"
    fi

    # 复制 default.conf
    local src_default_conf="${PROJECT_ROOT}/2.base_infrastructure/nginx_conf/default.conf"
    if [ -f "$src_default_conf" ]; then
        sudo cp "$src_default_conf" /opt/nginx/conf.d/default.conf
        log_ok "Nginx 站点配置 → /opt/nginx/conf.d/default.conf"
    fi

    # 创建前端占位页
    if [ ! -f /opt/nginx/html/index.html ]; then
        echo '<html><body><h1>IMCP Deploy OK</h1><p>Frontend will be available soon.</p></body></html>' \
            | sudo tee /opt/nginx/html/index.html > /dev/null
        log_ok "创建前端占位页面"
    fi

    # 创建日志目录
    local log_dirs=(
        /logs/imcp/gateway-service
        /logs/imcp/system-service
        /logs/imcp/trans-service
        /logs/imcp/external-service
        /logs/imcp/xxl-admin
        /logs/imcp/xxl-exec
    )
    for dir in "${log_dirs[@]}"; do
        if [ ! -d "$dir" ]; then
            sudo mkdir -p "$dir"
            sudo chmod 777 "$dir"
            log_info "创建日志目录: ${dir}"
        fi
    done
    log_ok "主机环境准备完成"
}

# ===================== Phase 3: 基础镜像导入 =====================
phase3_base_images() {
    log_phase "Phase 3: 基础镜像准备"

    local images_dir="${PROJECT_ROOT}/1.base_images_import/base_images"

    # 检查是否需要的基础镜像
    local needed_images=(
        "nginx:1.29-alpine"
        "nacos/nacos-server:v3.2.1-2026.04.03"
        "mysql:8.0.45-bookworm"
        "redis:8.0-bookworm"
        "mcr.microsoft.com/mssql/server:2022-latest"
        "rustfs/rustfs:1.0.0-alpha.91-glibc"
        "eclipse-temurin:17-jre-jammy"
    )

    # 先尝试从离线包加载
    if [ -d "$images_dir" ] && ls "$images_dir"/*.tar* &>/dev/null; then
        log_info "发现离线镜像文件，正在导入..."
        for tar_file in "$images_dir"/*.tar*; do
            log_info "导入: $(basename "$tar_file")"
            docker load -i "$tar_file"
        done
        log_ok "离线镜像导入完成"
    fi

    # 检查缺失的镜像并拉取
    local missing=false
    for img in "${needed_images[@]}"; do
        if ! docker image inspect "$img" &>/dev/null; then
            log_warn "镜像缺失: ${img}"
            missing=true
        fi
    done

    if [ "$missing" = true ]; then
        if confirm "部分基础镜像缺失，是否在线拉取？"; then
            for img in "${needed_images[@]}"; do
                if ! docker image inspect "$img" &>/dev/null; then
                    log_info "拉取: ${img}"
                    docker pull "$img" || log_warn "拉取失败: ${img}（某些环境可能需要代理）"
                fi
            done
        else
            log_warn "跳过在线拉取，部署时 docker compose 将自动尝试拉取"
            return 0
        fi
    else
        log_ok "所有基础镜像已就绪"
    fi

    # 检查 eclipse-temurin (backend base image)
    if docker image inspect "eclipse-temurin:17-jre-jammy" &>/dev/null; then
        log_ok "后端基础镜像 (eclipse-temurin:17-jre-jammy) 就绪"
    else
        log_info "拉取后端基础镜像..."
        docker pull eclipse-temurin:17-jre-jammy || log_warn "拉取失败，构建时会自动尝试"
    fi
}

# ===================== Phase 4: 启动基础设施 =====================
phase4_infrastructure() {
    if [ "$SKIP_INFRA" = true ]; then
        log_info "Phase 4: 基础设施 — 已跳过"
        return 0
    fi
    log_phase "Phase 4: 启动基础设施"

    local infra_dir="${PROJECT_ROOT}/2.base_infrastructure"
    cd "$infra_dir"

    log_info "启动 MySQL / Redis / Nacos / MSSQL / RustFS / Nginx ..."
    docker compose up -d 2>&1 | while IFS= read -r line; do
        log_info "  ${line}"
    done

    log_info "等待基础设施服务健康检查..."

    # 按依赖顺序等待
    wait_for_health "http://localhost:3306"   "MySQL"    120 || true  # MySQL 无 HTTP, 用容器检查
    local mysql_ok=false
    for i in $(seq 1 30); do
        if docker exec mysql mysqladmin ping -h localhost --silent 2>/dev/null; then
            log_ok "MySQL 已就绪"
            mysql_ok=true
            break
        fi
        printf "." >&2
        sleep 2
    done
    if [ "$mysql_ok" = false ]; then
        log_err "MySQL 启动超时"
        docker compose logs mysql | tail -20
        exit 1
    fi

    wait_for_health "http://localhost:6379"    "Redis"    60  || true  # redis-cli ping
    if docker exec redis redis-cli -a "Gocom@123" --no-auth-warning ping 2>/dev/null | grep -q PONG; then
        log_ok "Redis 已就绪"
    else
        log_warn "Redis 检查：请确认密码配置正确"
    fi

    wait_for_health "http://localhost:8848/nacos/actuator/prometheus" "Nacos" 120
    wait_for_health "http://localhost:1433"    "MSSQL"     90  || log_warn "MSSQL 启动较慢，继续等待..."
    wait_for_health "http://localhost:9000/health" "RustFS" 60
    wait_for_health "http://localhost:80"      "Nginx"     30

    log_ok "基础设施全部启动完成"
    echo ""
    docker compose ps
    echo ""

    # ── Nacos 配置导入 ──
    local nacos_import_script="${PROJECT_ROOT}/4.nacos_configs/import.sh"
    if [ -f "$nacos_import_script" ]; then
        if ls "${PROJECT_ROOT}/4.nacos_configs/configs/"*.{yaml,yml,properties,json} 2>/dev/null | grep -q .; then
            if confirm "发现 Nacos 配置文件，是否导入？"; then
                log_info "导入 Nacos 配置..."
                bash "$nacos_import_script" "http://localhost:8848"
            else
                log_warn "跳过 Nacos 配置导入，服务将使用默认配置启动"
            fi
        else
            log_warn "4.nacos_configs/configs/ 中没有配置文件，跳过 Nacos 导入"
            log_info "可稍后通过 Web UI (http://localhost:8848/nacos) 手动添加配置"
        fi
    fi
}

# ===================== Phase 5: 构建后端镜像 =====================
phase5_build_backend() {
    if [ "$SKIP_BACKEND" = true ]; then
        log_info "Phase 5: 后端构建 — 已跳过"
        return 0
    fi
    log_phase "Phase 5: 构建后端 Docker 镜像"

    local backend_dir="${PROJECT_ROOT}/3.backend"
    local build_base="${backend_dir}/build"

    # 检查 JAR 文件是否存在
    local svc_dirs=(
        "gateway-service"
        "system-service"
        "trans-service"
        "external-service"
        "xxl-job-exec-service"
        "xxl-job-admin-service"
    )
    local missing_jars=()

    for svc in "${svc_dirs[@]}"; do
        local target_dir="${build_base}/${svc}/target"
        if [ ! -d "$target_dir" ] || ! ls "${target_dir}"/*.jar &>/dev/null; then
            missing_jars+=("$svc")
        else
            log_ok "${svc}: $(ls ${target_dir}/*.jar | head -1)"
        fi
    done

    if [ ${#missing_jars[@]} -gt 0 ]; then
        log_warn "以下服务缺少 JAR 文件:"
        for svc in "${missing_jars[@]}"; do
            echo "    - ${svc} → ${build_base}/${svc}/target/"
        done

        # 如果提供了后端源码路径，尝试编译
        if [ -n "$BACKEND_SOURCE" ] && [ -d "$BACKEND_SOURCE" ]; then
            if confirm "是否从源码编译 JAR？(路径: ${BACKEND_SOURCE})"; then
                cd "$BACKEND_SOURCE"
                log_info "执行 Maven 编译..."
                mvn clean package -DskipTests -q 2>&1 | tail -5
                # 复制 JAR 到对应的 target 目录
                for svc in "${missing_jars[@]}"; do
                    # 根据实际项目结构调整源目录映射
                    local src_jar=$(find . -name "*${svc}*.jar" -not -name "*sources*" | head -1)
                    if [ -n "$src_jar" ]; then
                        mkdir -p "${build_base}/${svc}/target"
                        cp "$src_jar" "${build_base}/${svc}/target/"
                        log_ok "复制 JAR: ${svc}"
                    fi
                done
            else
                log_err "缺少 JAR 文件，无法构建。请:"
                echo "  1. 将 JAR 文件放入对应的 build/<service>/target/ 目录"
                echo "  2. 或设置 BACKEND_SOURCE 环境变量指向后端源码目录"
                exit 1
            fi
        else
            log_err "缺少 JAR 且未设置 BACKEND_SOURCE，无法继续"
            log_info "请先编译后端并将 JAR 复制到对应 target/ 目录，或设置:"
            echo "  export BACKEND_SOURCE=/path/to/backend/source"
            exit 1
        fi
    fi

    # 构建所有后端 Docker 镜像
    cd "$backend_dir"
    log_info "开始构建 Docker 镜像..."
    docker compose build --parallel 2>&1 | while IFS= read -r line; do
        log_info "  ${line}"
    done

    if [ ${PIPESTATUS[0]} -eq 0 ]; then
        log_ok "后端镜像构建完成"
    else
        log_err "镜像构建失败"
        exit 1
    fi
}

# ===================== Phase 6: 启动后端服务 =====================
phase6_start_backend() {
    if [ "$SKIP_BACKEND" = true ]; then
        log_info "Phase 6: 后端启动 — 已跳过"
        return 0
    fi
    log_phase "Phase 6: 启动后端微服务"

    local backend_dir="${PROJECT_ROOT}/3.backend"
    cd "$backend_dir"

    log_info "启动后端服务..."
    docker compose up -d 2>&1 | while IFS= read -r line; do
        log_info "  ${line}"
    done

    # 按依赖顺序等待
    wait_for_health "http://localhost:8081/actuator/health" "Gateway"    90
    wait_for_health "http://localhost:9969/actuator/health" "XXL-Admin"  60
    wait_for_health "http://localhost:8082/actuator/health" "System"      60
    wait_for_health "http://localhost:8083/actuator/health" "Trans"       60
    wait_for_health "http://localhost:8086/actuator/health" "External"    60
    wait_for_health "http://localhost:9989/actuator/health" "XXL-Exec"    60

    log_ok "后端服务全部启动"
    echo ""
    docker compose ps
    echo ""
}

# ===================== Phase 7: 部署前端 =====================
phase7_deploy_frontend() {
    if [ "$SKIP_FRONTEND" = true ]; then
        log_info "Phase 7: 前端部署 — 已跳过"
        return 0
    fi
    log_phase "Phase 7: 前端部署"

    if [ -n "$FRONTEND_SOURCE" ] && [ -d "$FRONTEND_SOURCE" ]; then
        log_info "检测到前端源码: ${FRONTEND_SOURCE}"

        cd "$FRONTEND_SOURCE"
        if [ -f package.json ]; then
            log_info "安装依赖..."
            npm ci --silent 2>&1 | tail -3 || npm install --silent 2>&1 | tail -3

            log_info "构建前端..."
            npm run build 2>&1 | tail -5

            # 常见的构建输出目录
            local dist_dir=""
            for dir in dist build .next/out; do
                if [ -d "$dir" ]; then
                    dist_dir="$dir"
                    break
                fi
            done

            if [ -n "$dist_dir" ]; then
                log_info "部署前端到 /opt/nginx/html/ ..."
                sudo rm -rf /opt/nginx/html/*
                sudo cp -r "${dist_dir}/"* /opt/nginx/html/
                sudo chown -R 101:101 /opt/nginx/html/ 2>/dev/null || true
                log_ok "前端部署完成 ($(ls /opt/nginx/html/ | wc -l) 个文件)"
            else
                log_warn "未找到构建产物目录 (dist/build/.next/out)"
                return 1
            fi
        else
            log_warn "前端目录下未找到 package.json"
        fi
    else
        if [ -f /opt/nginx/html/index.html ]; then
            log_info "前端: 使用现有文件 (${FRONTEND_SOURCE:-未设置源码路径})"
        else
            log_warn "未设置 FRONTEND_SOURCE，且 /opt/nginx/html/ 为空"
            log_info "可稍后手动部署前端: export FRONTEND_SOURCE=/path/to/frontend && bash deploy.sh"
        fi
    fi

    # 重载 Nginx
    if docker exec nginx nginx -t &>/dev/null; then
        docker exec nginx nginx -s reload
        log_ok "Nginx 已重载"
    else
        log_warn "Nginx 配置检查失败，请检查配置文件"
    fi
}

# ===================== Phase 8: 部署验证 =====================
phase8_verify() {
    log_phase "Phase 8: 部署验证"

    local all_ok=true

    echo ""
    echo -e "${CYAN}  ┌─────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${CYAN}  │                    部署状态总览                              │${NC}"
    echo -e "${CYAN}  ├─────────────────────────────────────────────────────────────┤${NC}"

    # 检查基础设施
    check_svc() {
        local name=$1 url=$2
        if curl -sf --connect-timeout 5 "$url" &>/dev/null; then
            printf "${CYAN}  │${NC} %-20s ${GREEN}● OK${NC}     %s\n" "$name" "$url"
            return 0
        else
            printf "${CYAN}  │${NC} %-20s ${RED}● FAIL${NC}   %s\n" "$name" "$url"
            return 1
        fi
    }

    check_svc "Nginx"         "http://localhost:80"           || all_ok=false
    check_svc "Nacos"         "http://localhost:8848/nacos/"  || all_ok=false
    check_svc "Gateway"       "http://localhost:8081/actuator/health" || all_ok=false
    check_svc "XXL-Admin"     "http://localhost:9969/actuator/health" || all_ok=false
    check_svc "System"        "http://localhost:8082/actuator/health" || all_ok=false
    check_svc "Trans"         "http://localhost:8083/actuator/health" || all_ok=false
    check_svc "External"      "http://localhost:8086/actuator/health" || all_ok=false
    check_svc "XXL-Exec"      "http://localhost:9989/actuator/health" || all_ok=false
    check_svc "Redis"         "http://localhost:6379"         && : || true  # redis doesn't speak HTTP
    check_svc "RustFS"        "http://localhost:9000/health"  || all_ok=false
    check_svc "MSSQL"         "http://localhost:1433"         && : || true

    echo -e "${CYAN}  ├─────────────────────────────────────────────────────────────┤${NC}"

    # 资源使用
    echo -e "${CYAN}  │${NC} 容器资源使用:"
    docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}" 2>/dev/null | head -13 | while IFS= read -r line; do
        echo -e "${CYAN}  │${NC}   $line"
    done

    echo -e "${CYAN}  └─────────────────────────────────────────────────────────────┘${NC}"
    echo ""

    if [ "$all_ok" = true ]; then
        log_ok "所有服务正常运行!"
        echo ""
        echo -e "  ${GREEN}访问地址:${NC}"
        echo "    http://localhost          → 前端 + API 网关"
        echo "    http://localhost:8081     → Gateway (直连)"
        echo "    http://localhost:8848/nacos → Nacos 控制台"
        echo "    http://localhost:9969/xxl-job-admin → XXL-JOB 调度中心"
        echo "    http://localhost:9001     → RustFS 控制台"
    else
        log_warn "部分服务异常，请检查日志:"
        echo "  docker compose -f ${PROJECT_ROOT}/2.base_infrastructure/docker-compose.yaml logs"
        echo "  docker compose -f ${PROJECT_ROOT}/3.backend/docker-compose.yaml logs"
    fi
}

# ===================== 主流程 =====================
main() {
    echo ""
    echo -e "${CYAN}  ╔═══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}  ║        IMCP Microservices — 一键部署脚本                ║${NC}"
    echo -e "${CYAN}  ║        $(date '+%Y-%m-%d %H:%M:%S')                              ║${NC}"
    echo -e "${CYAN}  ╚═══════════════════════════════════════════════════════════╝${NC}"
    echo ""

    # 检查特殊参数
    case "${1:-}" in
        --skip-docker)  SKIP_DOCKER_INSTALL=true ;;
        --skip-infra)   SKIP_INFRA=true ;;
        --skip-backend) SKIP_BACKEND=true ;;
        --skip-frontend) SKIP_FRONTEND=true ;;
        --help|-h)
            echo "用法: bash deploy.sh [选项]"
            echo ""
            echo "选项:"
            echo "  --skip-docker    跳过 Docker 安装检查"
            echo "  --skip-infra     跳过基础设施启动"
            echo "  --skip-backend   跳过后端构建与启动"
            echo "  --skip-frontend  跳过前端构建与部署"
            echo ""
            echo "环境变量:"
            echo "  BACKEND_SOURCE   后端源码路径（用于自动编译 JAR）"
            echo "  FRONTEND_SOURCE  前端源码路径（用于自动编译 dist）"
            echo ""
            echo "示例:"
            echo "  # 全新部署"
            echo "  bash deploy.sh"
            echo ""
            echo "  # 仅重新部署后端"
            echo "  bash deploy.sh --skip-infra --skip-frontend"
            echo ""
            echo "  # 指定源码路径并一键部署"
            echo "  BACKEND_SOURCE=~/imcp-backend FRONTEND_SOURCE=~/imcp-web bash deploy.sh"
            exit 0
            ;;
    esac

    # 执行各阶段
    phase0_prereq           || exit 1
    phase1_install_docker   || exit 1
    phase2_host_setup       || exit 1
    phase3_base_images      || exit 1
    phase4_infrastructure   || exit 1
    phase5_build_backend    || exit 1
    phase6_start_backend    || exit 1
    phase7_deploy_frontend  || log_warn "前端部署未完成，可稍后重试"
    phase8_verify           || log_warn "部分服务未通过验证"

    echo ""
    log_ok "部署流程结束"
}

# ===================== 入口 =====================
main "$@"
