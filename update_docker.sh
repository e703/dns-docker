#!/bin/bash
set -euo pipefail

# ========================================================
# update_docker.sh — 自动检查并更新 DNS 栈（AGH + OxiDNS）容器镜像
# 
# 用法:
#   ./update_docker.sh             # 智能检查（自动跳过近期已确认最新的镜像）
#   ./update_docker.sh -f          # 强制联网检查全部服务（忽略冷却跳过机制）
#   ./update_docker.sh adguardhome # 仅检查 AdGuard Home
#   ./update_docker.sh -f oxidns   # 强制检查并更新 OxiDNS
# ========================================================

# 获取脚本所在的真实绝对路径
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$SCRIPT_DIR" || exit 1

# 状态记录文件（记录各镜像上次检查/更新成功的时间戳）
STATE_FILE="$SCRIPT_DIR/.update_state"

# 自动跳过冷却时间（秒）：默认 6 小时内已确认是最新，自动跳过网络 pull
# 既能防止反复无意义拉取，又能避免被 Docker Hub 限流 (429)
COOLDOWN_SECONDS=$(( 6 * 3600 ))

# 服务名与镜像映射
declare -A SERVICES=(
    ["adguardhome"]="adguard/adguardhome:latest"
    ["oxidns"]="svenshi/oxidns:latest"
)

# 显示名映射
declare -A DISPLAY_NAMES=(
    ["adguardhome"]="AdGuard Home"
    ["oxidns"]="OxiDNS"
)

FORCE_CHECK=0
TARGET_SERVICES=()

for arg in "$@"; do
    case "$arg" in
        -f|--force)
            FORCE_CHECK=1
            ;;
        adguardhome|oxidns)
            TARGET_SERVICES+=("$arg")
            ;;
        *)
            echo "【错误】未知参数: $arg"
            echo "用法: $0 [-f|--force] [adguardhome|oxidns]"
            exit 1
            ;;
    esac
done

if [ "${#TARGET_SERVICES[@]}" -eq 0 ]; then
    TARGET_SERVICES=("adguardhome" "oxidns")
fi

# 初始化状态文件
touch "$STATE_FILE"

get_last_check() {
    local svc="$1"
    grep -E "^${svc}_last_check=" "$STATE_FILE" 2>/dev/null | cut -d= -f2 || echo "0"
}

set_last_check() {
    local svc="$1"
    local ts="$2"
    sed -i "/^${svc}_last_check=/d" "$STATE_FILE" 2>/dev/null || true
    echo "${svc}_last_check=${ts}" >> "$STATE_FILE"
}

NOW=$(date +%s)
CURRENT_TIME=$(date '+%Y-%m-%d %H:%M:%S')
UPDATED_COUNT=0
SKIPPED_COUNT=0

echo "========================================================"
echo "开始检查 DNS 栈镜像更新: ${CURRENT_TIME}"
echo "目标服务: ${TARGET_SERVICES[*]} (强制检查模式: $([ "$FORCE_CHECK" -eq 1 ] && echo 开启 || echo 关闭))"
echo "========================================================"

for svc in "${TARGET_SERVICES[@]}"; do
    img="${SERVICES[$svc]}"
    display_name="${DISPLAY_NAMES[$svc]}"
    last_check=$(get_last_check "$svc")
    time_diff=$(( NOW - ${last_check:-0} ))

    echo "--------------------------------------------------------"
    # 判断是否处于冷却期内自动跳过
    if [ "$FORCE_CHECK" -eq 0 ] && [ "$time_diff" -lt "$COOLDOWN_SECONDS" ] && [ "$last_check" -gt 0 ]; then
        mins_ago=$(( time_diff / 60 ))
        hours_ago=$(( mins_ago / 60 ))
        remain_mins=$(( (COOLDOWN_SECONDS - time_diff) / 60 ))
        echo "【自动跳过】${display_name} 在 ${mins_ago} 分钟前已确认为最新版本。"
        echo "            （跳过网络拉取；还剩 ${remain_mins} 分钟冷却，使用 -f 参数可强制检查）"
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        continue
    fi

    echo "正在联网检查 [${display_name}] 镜像更新 ($img)..."
    
    # 1. 获取当前的镜像 ID
    OLD_ID=$(docker images -q "$img" | head -n 1)
    
    # 2. 拉取最新镜像（静默拉取，避免冗余输出产生误解）
    docker compose pull -q "$svc" >/dev/null 2>&1 || docker compose pull "$svc"
    
    # 3. 获取拉取后的镜像 ID
    NEW_ID=$(docker images -q "$img" | head -n 1)
    
    # 4. 记录本次更新/检查的时间戳
    set_last_check "$svc" "$NOW"
    
    # 5. 对比镜像是否变更
    if [ -n "$OLD_ID" ] && [ "$OLD_ID" = "$NEW_ID" ]; then
        echo "【提示】${display_name} 远程比对完成，当前已是最新版本，无需重启容器。"
    else
        echo "【检测到更新】${display_name} 镜像发生变更 ($OLD_ID -> $NEW_ID)，正在重新部署服务..."
        docker compose up -d "$svc"
        UPDATED_COUNT=$((UPDATED_COUNT + 1))
        echo "【成功】${display_name} 新版本已成功重新运行！"
    fi
done

echo "--------------------------------------------------------"
if [ "$UPDATED_COUNT" -gt 0 ]; then
    echo "【清理】正在清理未使用的悬空镜像..."
    docker image prune -f
    echo "【完成】本次共更新了 ${UPDATED_COUNT} 个服务。"
elif [ "$SKIPPED_COUNT" -gt 0 ]; then
    echo "【完成】本次共有 ${SKIPPED_COUNT} 个服务处于最新状态已自动跳过，无需任何操作。"
else
    echo "【完成】所有目标服务均已是最新，无任何容器重启。"
fi
echo "========================================================"
