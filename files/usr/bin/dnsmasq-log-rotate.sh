#!/bin/sh
# ==============================================================================
# dnsmasq 日志轮转与保留清理脚本
# 策略：保留最近 KEEP_DAYS 天，且目录总大小不超过 MAX_SIZE_MB（两者先到为准）
# 配合 files/etc/uci-defaults/99-zz-dnsmasq.sh 与 cron 定时任务使用
# ==============================================================================

LOG="/srv/logs/dnsmasq/dnsmasq.log"
DIR="/srv/logs/dnsmasq"

KEEP_DAYS=30        # 最大保留天数（可修改）
MAX_SIZE_MB=1024    # 目录最大总容量，单位 MB，1024 即 1GB（可修改）
ROTATE_SIZE_MB=100  # 单文件达到该大小（MB）触发轮转；设为 0 则每次执行非空即轮转

[ -d "$DIR" ] || exit 0

MAX_SIZE_KB=$((MAX_SIZE_MB * 1024))
ROTATE_SIZE_KB=$((ROTATE_SIZE_MB * 1024))

# 1. 按阈值切分当前日志（防止单个活跃文件无限膨胀并避免频繁无效重启 dnsmasq）
if [ -s "$LOG" ]; then
    file_kb=$(du -sk "$LOG" 2>/dev/null | awk '{print $1}')
    if [ "$ROTATE_SIZE_MB" -le 0 ] || [ "${file_kb:-0}" -ge "$ROTATE_SIZE_KB" ]; then
        STAMP="$(date +%Y%m%d-%H%M%S)"
        ROTATED="$DIR/dnsmasq-$STAMP.log"
        mv "$LOG" "$ROTATED"
        # OpenWrt ujail 对 logfacility 单文件挂载，需通过 restart 重新创建并挂载新文件
        service dnsmasq restart >/dev/null 2>&1 || /etc/init.d/dnsmasq restart >/dev/null 2>&1
        sleep 2
    fi
fi

# 2. 压缩所有尚未压缩的历史轮转日志
for f in "$DIR"/dnsmasq-*.log; do
    [ -e "$f" ] || continue
    gzip -f "$f" 2>/dev/null || true
done

# 3. 条件一（按时间）：清理超过 KEEP_DAYS 天的历史归档
find "$DIR" -type f -name 'dnsmasq-*.log*' -mtime +"$KEEP_DAYS" -exec rm -f {} \; 2>/dev/null || true

# 4. 条件二（按容量）：若未满 KEEP_DAYS 天但目录总大小已超过 MAX_SIZE_MB，删除最旧归档直至达标
while :; do
    dir_kb=$(du -sk "$DIR" 2>/dev/null | awk '{print $1}')
    [ "${dir_kb:-0}" -le "$MAX_SIZE_KB" ] && break
    oldest=$(ls -1tr "$DIR"/dnsmasq-*.log* 2>/dev/null | head -n 1)
    [ -n "$oldest" ] || break
    rm -f "$oldest"
done

exit 0
