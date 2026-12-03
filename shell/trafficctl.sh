#!/bin/bash
# ==============================================================================
# TrafficCtl 独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从 YusDyr/luci-app-trafficctl 官方 Releases latest 动态获取 OpenWrt 25.12 SDK 构建的全部 APK：
#    - 完整功能包：trafficctl-full_<ver>-r1_noarch.apk (v2.3.0+ 起 luci-app-trafficctl 依赖此包)
#    - 基础核心包：trafficctl_<ver>-r1_noarch.apk
#    - 扩展功能包：trafficctl-telegram、trafficctl-shaper、trafficctl-wifi 等
#    - Web 界面主包：luci-app-trafficctl_<ver>-r1_noarch.apk
#    - 中文语言包：luci-i18n-trafficctl-zh-cn_<ver>-r1_noarch.apk
# 2. 通过 apk adbdump 读取包内真实 name 与 version，按 <name>-<version>.apk 规范
#    重命名后注入 /home/build/immortalwrt/packages/（解决上游发布文件名与包元数据
#    不一致导致的 package mentioned in index not found 问题）
# 3. 仅当本地签名私钥存在时生成已签名 packages.adb，否则清理旧索引交由 ImageBuilder 签发
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/trafficctl.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 TrafficCtl 模块准备工作 (25.12 APK) ==="

REPO="YusDyr/luci-app-trafficctl"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/trafficctl-download"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

if ! resolve_github_latest_release "$REPO" "$SELF_FILE" "TrafficCtl"; then
    gha_error "$SELF_FILE" "TrafficCtl Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${REPO} 最新版本}"
    exit 1
fi

URLS=""
if [ -n "$GITHUB_ASSETS_URLS" ]; then
    # 优先筛选带有版本号规范命名的 APK（如 *_2.3.0-r1_noarch.apk），防止重复下载无版本别名文件
    URLS=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E '/[^/]+_[0-9][^/]*\.apk$' | sort -u || true)
    if [ -z "$URLS" ]; then
        URLS=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E '\.apk$' | grep -v '_noarch\.apk$' | sort -u || true)
    fi
fi

if [ -z "$URLS" ]; then
    gha_error "$SELF_FILE" "TrafficCtl 下载地址解析失败" "未在 ${REPO} (${GITHUB_LATEST_TAG:-unknown}) 找到相关 .apk 资产（最近错误: ${LAST_HTTP_REASON:-未匹配到目标资产}）"
    exit 1
fi

# 清理 packages 目录中的旧版本同名包
rm -f "${PKG_DIR}"/trafficctl*.apk "${PKG_DIR}"/luci-app-trafficctl*.apk "${PKG_DIR}"/luci-i18n-trafficctl*.apk

DOWNLOADED_COUNT=0
for url in $URLS; do
    [ -z "$url" ] && continue
    apk_name=$(basename "$url")
    dest="${TMP_DIR}/${apk_name}"
    echo "正在下载 TrafficCtl APK: $url"
    if ! http_fetch_to_file "$url" "$dest"; then
        gha_error "$SELF_FILE" "TrafficCtl APK 下载失败" "$LAST_HTTP_REASON"
        exit 1
    fi

    canonical_name=$(get_canonical_apk_name "$APK_BIN" "$dest")
    if [ -z "$canonical_name" ]; then
        gha_error "$SELF_FILE" "TrafficCtl APK 元数据解析失败" "无法从 $apk_name 解析包名或版本号"
        exit 1
    fi
    cp -v "$dest" "${PKG_DIR}/${canonical_name}"
    DOWNLOADED_COUNT=$((DOWNLOADED_COUNT + 1))
done

rm -rf "$TMP_DIR"

if [ "$DOWNLOADED_COUNT" -eq 0 ]; then
    gha_error "$SELF_FILE" "TrafficCtl 未下载到 APK" "未能成功下载任何 TrafficCtl APK"
    exit 1
fi

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== TrafficCtl 模块准备完成 ==="
