#!/bin/sh
# ==============================================================================
# Netify v5 日志合并、压缩与保留清理脚本
# 策略：保留最近 KEEP_DAYS 天，且目录总大小不超过 MAX_SIZE_MB（两者先到为准）
# ==============================================================================

DIR="/srv/logs/netify"

KEEP_DAYS=30          # 最大保留天数（可修改）
MAX_SIZE_MB=1024      # 目录最大总容量，单位 MB，1024 即 1GB（可修改）
OUT_SPLIT_MB=200      # 当天汇总文件达到该大小（MB）即切分压缩，避免单文件超 1GB（可修改）
KEEP_RECENT_RAW=2     # 合并时保留最新的 N 个原始分片文件不动，避免触碰正在写入的句柄
SRC_REGEX='^netify-flows-.*\.json$'
# 若 Netify 输出单行 JSONL 且仅保留内网流可用下式；留空 "" 则不过滤直接合并整文件。
# 注意：若你的 Netify 输出为多行缩进格式而非单行 JSONL，请务必将此处设为 ""。
FILTER_REGEX='"internal"[[:space:]]*:[[:space:]]*true'

[ -d "$DIR" ] || exit 0
cd "$DIR" || exit 1

MAX_SIZE_KB=$((MAX_SIZE_MB * 1024))
OUT_SPLIT_KB=$((OUT_SPLIT_MB * 1024))
DAY="$(date +%Y%m%d)"
OUT="$DIR/daily-$DAY.jsonl"
TMP_LIST="/tmp/.netify_merge.list.$$"

# 1. 安全合并旧原始分片（跳过最新 KEEP_RECENT_RAW 个分片）
rm -f "$TMP_LIST"
ls -1t 2>/dev/null | grep -E "$SRC_REGEX" | tail -n +"$((KEEP_RECENT_RAW + 1))" > "$TMP_LIST"

if [ -s "$TMP_LIST" ]; then
    while IFS= read -r src_file; do
        [ -n "$src_file" ] && [ -f "$src_file" ] || continue
        if [ -n "$FILTER_REGEX" ]; then
            grep -E "$FILTER_REGEX" "$src_file" >> "$OUT"
            rc=$?
            # grep 返回 0=命中, 1=无匹配行, >=2=文件/正则错误（出错时中止，防止误删源文件）
            if [ "$rc" -ge 2 ]; then
                rm -f "$TMP_LIST"
                exit 1
            fi
        else
            cat "$src_file" >> "$OUT" || { rm -f "$TMP_LIST"; exit 1; }
        fi
        rm -f "$src_file"
    done < "$TMP_LIST"
fi
rm -f "$TMP_LIST"

# 2. 若当天汇总文件过大则提前切分并压缩，防止单日文件突破 MAX_SIZE_MB
if [ -s "$OUT" ] && [ "$OUT_SPLIT_MB" -gt 0 ]; then
    out_kb=$(du -sk "$OUT" 2>/dev/null | awk '{print $1}')
    if [ "${out_kb:-0}" -ge "$OUT_SPLIT_KB" ]; then
        STAMP="$(date +%H%M%S)"
        SPLIT_FILE="$DIR/daily-$DAY-$STAMP.jsonl"
        mv "$OUT" "$SPLIT_FILE"
        gzip -f "$SPLIT_FILE" 2>/dev/null || true
    fi
fi

# 3. 压缩之前日期尚未压缩的 daily-*.jsonl
for f in "$DIR"/daily-*.jsonl; do
    [ -e "$f" ] || continue
    [ "$f" = "$OUT" ] && continue
    gzip -f "$f" 2>/dev/null || true
done

# 4. 条件一（按时间）：清理超过 KEEP_DAYS 天的历史归档
find "$DIR" -type f -name 'daily-*.jsonl*' -mtime +"$KEEP_DAYS" -exec rm -f {} \; 2>/dev/null || true

# 5. 条件二（按容量）：若未满 KEEP_DAYS 天但目录总大小已超过 MAX_SIZE_MB，优先删最旧归档直至达标
while :; do
    dir_kb=$(du -sk "$DIR" 2>/dev/null | awk '{print $1}')
    [ "${dir_kb:-0}" -le "$MAX_SIZE_KB" ] && break

    oldest=$(ls -1tr "$DIR"/daily-*.jsonl* 2>/dev/null | awk -v out="$OUT" '$0 != out { print; exit }')
    if [ -z "$oldest" ]; then
        # 若已无历史归档文件，再按最旧顺序清理超出 KEEP_RECENT_RAW 的零散原始 .json 分片
        oldest=$(ls -1t "$DIR"/netify-*.json 2>/dev/null | tail -n +"$((KEEP_RECENT_RAW + 1))" | tail -n 1)
    fi
    if [ -z "$oldest" ]; then
        # 极端兜底：仅剩当天 $OUT 本身且超过 MAX_SIZE_MB 时清空切分
        if [ -f "$OUT" ] && [ -s "$OUT" ]; then
            : > "$OUT"
            continue
        fi
        break
    fi
    rm -f "$oldest"
done

exit 0
