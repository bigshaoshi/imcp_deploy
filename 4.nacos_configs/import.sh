#!/bin/bash
# =============================================================================
# Nacos 配置批量导入脚本
# 用法: bash import.sh [nacos_url]
# 默认: bash import.sh http://localhost:8848
# =============================================================================
set -euo pipefail

NACOS_URL="${1:-http://localhost:8848}"
CONFIGS_DIR="$(cd "$(dirname "$0")" && pwd)/configs"

# Nacos 认证信息 (与 env/nacos-standalone-mysql.env 一致)
USERNAME="${NACOS_USERNAME:-nacos}"
PASSWORD="${NACOS_PASSWORD:-nacos}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_ok()   { echo -e "${GREEN}[OK]${NC}    $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_err()  { echo -e "${RED}[ERROR]${NC} $*"; }

# ───────────────────────────────────────────
# 登录 Nacos 获取 token
# ───────────────────────────────────────────
login() {
    local resp=$(curl -s -X POST \
        "${NACOS_URL}/nacos/v1/auth/login" \
        -d "username=${USERNAME}&password=${PASSWORD}" 2>/dev/null)

    if echo "$resp" | grep -q '"accessToken"'; then
        TOKEN=$(echo "$resp" | grep -o '"accessToken":"[^"]*"' | cut -d'"' -f4)
        log_ok "Nacos 登录成功"
        return 0
    else
        # Nacos 可能未开启鉴权
        log_warn "Nacos 未开启鉴权或登录失败，尝试无认证模式"
        TOKEN=""
        return 0
    fi
}

# ───────────────────────────────────────────
# 导入单个配置
# ───────────────────────────────────────────
publish_config() {
    local data_id=$1
    local file_path=$2
    local group=${3:-DEFAULT_GROUP}
    local config_type=${4:-yaml}

    local content=$(cat "$file_path")
    # 跳过空文件
    [ -z "$content" ] && return 0

    # URL-encode content
    local encoded_content=$(echo -n "$content" | curl -Gso /dev/null -w '%{url_effective}' --data-urlencode @- "" 2>/dev/null | cut -d'?' -f2 || true)

    local params="dataId=${data_id}&group=${group}&type=${config_type}&content=${encoded_content}"
    if [ -n "$TOKEN" ]; then
        params="${params}&accessToken=${TOKEN}"
    fi

    local resp=$(curl -s -X POST \
        "${NACOS_URL}/nacos/v1/cs/configs" \
        -d "$params" 2>/dev/null)

    if echo "$resp" | grep -q '"true"'; then
        log_ok "${data_id}"
        return 0
    else
        log_err "${data_id} — ${resp}"
        return 1
    fi
}

# ───────────────────────────────────────────
# 从文件名解析 group
# 格式: GROUP___dataId.yaml  → group=GROUP, dataId=dataId.yaml
#        dataId.yaml          → group=DEFAULT_GROUP
# ───────────────────────────────────────────
parse_filename() {
    local filename=$1
    if [[ "$filename" == *___* ]]; then
        GROUP="${filename%%___*}"
        DATA_ID="${filename#*___}"
    else
        GROUP="DEFAULT_GROUP"
        DATA_ID="$filename"
    fi

    # 从扩展名推断 type
    case "$DATA_ID" in
        *.yaml|*.yml) TYPE="yaml" ;;
        *.properties) TYPE="properties" ;;
        *.json)       TYPE="json" ;;
        *)            TYPE="text" ;;
    esac
}

# ───────────────────────────────────────────
# 主流程
# ───────────────────────────────────────────
echo ""
echo "  ╔══════════════════════════════════════════════════╗"
echo "  ║        Nacos 配置批量导入                       ║"
echo "  ╚══════════════════════════════════════════════════╝"
echo ""
echo "  Nacos: ${NACOS_URL}"
echo "  配置目录: ${CONFIGS_DIR}"
echo ""

if [ ! -d "$CONFIGS_DIR" ]; then
    log_err "配置目录不存在: ${CONFIGS_DIR}"
    exit 1
fi

# 等待 Nacos 就绪
echo "等待 Nacos 就绪 ..."
for i in $(seq 1 30); do
    if curl -sf "${NACOS_URL}/nacos/v1/console/health" &>/dev/null; then
        log_ok "Nacos 已就绪"
        break
    fi
    [ "$i" -eq 30 ] && { log_err "Nacos 未就绪，退出"; exit 1; }
    sleep 2
done

# 登录
login

# 遍历配置文件
echo ""
echo "导入配置:"
echo "──────────────────────────────────────────"

local count=0
local fail=0

for f in "$CONFIGS_DIR"/*.yaml "$CONFIGS_DIR"/*.yml "$CONFIGS_DIR"/*.properties "$CONFIGS_DIR"/*.json 2>/dev/null; do
    [ -f "$f" ] || continue
    local filename=$(basename "$f")
    parse_filename "$filename"
    if publish_config "$DATA_ID" "$f" "$GROUP" "$TYPE"; then
        ((count++))
    else
        ((fail++))
    fi
done

echo "──────────────────────────────────────────"
echo ""
if [ "$fail" -eq 0 ]; then
    log_ok "全部导入成功 (${count} 条)"
else
    log_warn "导入完成: ${count} 成功, ${fail} 失败"
fi

# 导出已导入的配置列表（备份）
BACKUP_FILE="${CONFIGS_DIR}/../backup_$(date +%Y%m%d_%H%M%S).txt"
echo "# Nacos 配置备份 — $(date)" > "$BACKUP_FILE"
for f in "$CONFIGS_DIR"/* 2>/dev/null; do
    [ -f "$f" ] || continue
    local filename=$(basename "$f")
    parse_filename "$filename"
    echo "=== ${GROUP} / ${DATA_ID} ===" >> "$BACKUP_FILE"
    cat "$f" >> "$BACKUP_FILE"
    echo "" >> "$BACKUP_FILE"
done
log_ok "已备份到: ${BACKUP_FILE}"
