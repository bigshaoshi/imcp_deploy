#!/bin/bash
# =============================================================================
# Nacos 配置批量导出/备份脚本
# 用法: bash export.sh [nacos_url]
# 将线上所有配置拉取到 ./backup/ 目录
# =============================================================================
set -euo pipefail

NACOS_URL="${1:-http://localhost:8848}"
BACKUP_DIR="$(cd "$(dirname "$0")" && pwd)/backup_$(date +%Y%m%d_%H%M%S)"

USERNAME="${NACOS_USERNAME:-nacos}"
PASSWORD="${NACOS_PASSWORD:-nacos}"
TOKEN=""

mkdir -p "$BACKUP_DIR"

log_ok()   { echo -e "\033[0;32m[OK]\033[0m    $*"; }
log_err()  { echo -e "\033[0;31m[ERROR]\033[0m $*"; }

# ── 登录 ──
resp=$(curl -s -X POST "${NACOS_URL}/nacos/v1/auth/login" \
    -d "username=${USERNAME}&password=${PASSWORD}" 2>/dev/null)
if echo "$resp" | grep -q '"accessToken"'; then
    TOKEN=$(echo "$resp" | grep -o '"accessToken":"[^"]*"' | cut -d'"' -f4)
    log_ok "已登录"
else
    TOKEN=""
fi

# ── 获取所有配置列表 ──
params="pageNo=1&pageSize=500"
[ -n "$TOKEN" ] && params="${params}&accessToken=${TOKEN}"

resp=$(curl -s "${NACOS_URL}/nacos/v1/cs/configs?${params}")
TOTAL=$(echo "$resp" | grep -o '"totalCount":[0-9]*' | cut -d: -f2)

if [ -z "$TOTAL" ] || [ "$TOTAL" -eq 0 ]; then
    log_err "未找到任何配置"
    exit 1
fi

log_ok "发现 ${TOTAL} 条配置"

# ── 逐条导出 ──
echo ""
echo "导出中..."
count=0
echo "$resp" | grep -o '"dataId":"[^"]*","group":"[^"]*"' | while read -r line; do
    dataId=$(echo "$line" | grep -o '"dataId":"[^"]*"' | cut -d'"' -f4)
    group=$(echo "$line" | grep -o '"group":"[^"]*"' | cut -d'"' -f4)

    # 获取配置内容
    get_params="dataId=${dataId}&group=${group}"
    [ -n "$TOKEN" ] && get_params="${get_params}&accessToken=${TOKEN}"

    content=$(curl -s "${NACOS_URL}/nacos/v1/cs/configs?${get_params}" \
        | grep -o '"content":"[^"]*"' | cut -d'"' -f4 2>/dev/null || true)

    # 保存到文件
    if [ "$group" = "DEFAULT_GROUP" ]; then
        filename="${dataId}"
    else
        filename="${group}___${dataId}"
    fi

    if [ -n "$content" ]; then
        echo -n "$content" > "${BACKUP_DIR}/${filename}"
        echo "  ${group} / ${dataId}"
        ((count++)) || true
    fi
done

echo ""
log_ok "导出完成 → ${BACKUP_DIR}"
echo ""
echo "可直接复制到 4.nacos_configs/configs/ 用于下次部署:"
echo "  cp ${BACKUP_DIR}/* ../4.nacos_configs/configs/"
