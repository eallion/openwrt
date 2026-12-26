#!/bin/bash
# ==============================================================================
# QoSmate 独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从 hudra0/qosmate 官方签名 APK feed 获取：
#    - 包索引：25.12/packages.adb
#    - 验签公钥：qosmate.pem（写入固件 /etc/apk/keys 与构建期 keys 目录）
#    - 包文件：qosmate 与 luci-app-qosmate（版本从签名索引中解析）
# 2. 通过 apk adbdump 读取包内真实 name 与 version，按 <name>-<version>.apk 规范
#    重命名后注入 /home/build/immortalwrt/packages/
# 3. 仅当本地签名私钥存在时生成已签名 packages.adb，否则清理旧索引交由 ImageBuilder 签发
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/qosmate.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 QoSmate 模块准备工作 (25.12 APK) ==="

FEED_BASE_URL="https://hudra0.github.io/qosmate"
FEED_URL="${FEED_BASE_URL}/25.12"
KEY_URL="${FEED_BASE_URL}/qosmate.pem"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/qosmate-download"
KEYS_DIR="files/etc/apk/keys"
BUILDER_KEYS_DIR="/home/build/immortalwrt/keys"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR" "$KEYS_DIR" "$BUILDER_KEYS_DIR"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

INDEX_FILE="${TMP_DIR}/packages.adb"
KEY_FILE="${TMP_DIR}/qosmate.pem"

echo "正在下载 QoSmate APK 签名索引: ${FEED_URL}/packages.adb"
if ! http_fetch_to_file "${FEED_URL}/packages.adb" "$INDEX_FILE"; then
    gha_error "$SELF_FILE" "QoSmate 索引下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载 QoSmate APK 验签公钥: ${KEY_URL}"
if ! http_fetch_to_file "$KEY_URL" "$KEY_FILE"; then
    gha_error "$SELF_FILE" "QoSmate 公钥下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

if ! grep -q 'BEGIN PUBLIC KEY' "$KEY_FILE"; then
    gha_error "$SELF_FILE" "QoSmate 公钥格式异常" "下载的 qosmate.pem 不是有效的 PEM 公钥"
    exit 1
fi

PACKAGE_VERSIONS=$("$APK_BIN" adbdump --format json "$INDEX_FILE" | python3 -c '
import json, sys

wanted = {"qosmate", "luci-app-qosmate"}
data = json.load(sys.stdin)
found = {}
for pkg in data.get("packages", []):
    name = pkg.get("name", "").strip()
    version = pkg.get("version", "").strip()
    if name in wanted and version:
        found[name] = version

missing = sorted(wanted - set(found))
if missing:
    raise SystemExit("missing packages in index: " + ", ".join(missing))

for name in sorted(found):
    print(f"{name}={found[name]}")
')
if [ -z "$PACKAGE_VERSIONS" ]; then
    gha_error "$SELF_FILE" "QoSmate 索引解析失败" "无法从 packages.adb 解析 qosmate 或 luci-app-qosmate 版本"
    exit 1
fi

get_index_version() {
    local pkg_name="$1"
    printf '%s\n' "$PACKAGE_VERSIONS" | sed -n "s/^${pkg_name}=//p" | head -n1
}

QOSMATE_VER=$(get_index_version "qosmate")
LUCI_QOSMATE_VER=$(get_index_version "luci-app-qosmate")
if [ -z "$QOSMATE_VER" ] || [ -z "$LUCI_QOSMATE_VER" ]; then
    gha_error "$SELF_FILE" "QoSmate 版本解析失败" "索引中缺少 qosmate 或 luci-app-qosmate 版本号"
    exit 1
fi

QOSMATE_URL="${FEED_URL}/qosmate-${QOSMATE_VER}.apk"
LUCI_QOSMATE_URL="${FEED_URL}/luci-app-qosmate-${LUCI_QOSMATE_VER}.apk"
QOSMATE_APK="${TMP_DIR}/qosmate-${QOSMATE_VER}.apk"
LUCI_QOSMATE_APK="${TMP_DIR}/luci-app-qosmate-${LUCI_QOSMATE_VER}.apk"
I18N_APK="${TMP_DIR}/luci-i18n-qosmate-zh-cn-${LUCI_QOSMATE_VER}.apk"
PO_FILE="${TMP_DIR}/qosmate.zh_Hans.po"
QOSMATE_TAG="v${QOSMATE_VER%-*}"

echo "正在下载 QoSmate 主程序 APK: ${QOSMATE_URL}"
if ! http_fetch_to_file "$QOSMATE_URL" "$QOSMATE_APK"; then
    gha_error "$SELF_FILE" "QoSmate 主程序 APK 下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载 QoSmate LuCI 应用 APK: ${LUCI_QOSMATE_URL}"
if ! http_fetch_to_file "$LUCI_QOSMATE_URL" "$LUCI_QOSMATE_APK"; then
    gha_error "$SELF_FILE" "QoSmate LuCI 应用 APK 下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载 QoSmate 中文翻译源文件 (${QOSMATE_TAG})..."
if ! fetch_github_content_file "hudra0/luci-app-qosmate" "$QOSMATE_TAG" "po/zh_Hans/qosmate.po" "$PO_FILE"; then
    gha_error "$SELF_FILE" "QoSmate 中文翻译源文件下载失败" "${LAST_HTTP_REASON:-无法获取 hudra0/luci-app-qosmate ${QOSMATE_TAG} 的 po/zh_Hans/qosmate.po}"
    exit 1
fi
build_luci_i18n_apk "$APK_BIN" "$I18N_APK" \
    "luci-i18n-qosmate-zh-cn" "$LUCI_QOSMATE_VER" "qosmate" "$PO_FILE" \
    "luci-app-qosmate" "GPL-3.0-or-later" "${SCRIPT_DIR}/po2lmo.py" "${TMP_DIR}/i18n-stage"

cp -v "$KEY_FILE" "${KEYS_DIR}/qosmate.pem"
cp -v "$KEY_FILE" "${BUILDER_KEYS_DIR}/qosmate.pem"

rm -f "${PKG_DIR}"/qosmate-[0-9]*.apk "${PKG_DIR}"/luci-app-qosmate-[0-9]*.apk "${PKG_DIR}"/luci-i18n-qosmate-zh-cn-[0-9]*.apk

copy_canonical_apk() {
    local pkg_name="$1"
    local expected_ver="$2"
    local apk_file="$3"
    local canonical_name
    canonical_name=$(get_canonical_apk_name "$APK_BIN" "$apk_file")
    if [ -z "$canonical_name" ]; then
        gha_error "$SELF_FILE" "QoSmate APK 元数据解析失败" "无法从 $(basename "$apk_file") 读取包名或版本号"
        exit 1
    fi
    if [ "$canonical_name" != "${pkg_name}-${expected_ver}.apk" ]; then
        gha_error "$SELF_FILE" "QoSmate APK 包信息不匹配" "期望 ${pkg_name}-${expected_ver}.apk，实际为 ${canonical_name}"
        exit 1
    fi
    cp -v "$apk_file" "${PKG_DIR}/${canonical_name}"
}

copy_canonical_apk "qosmate" "$QOSMATE_VER" "$QOSMATE_APK"
copy_canonical_apk "luci-app-qosmate" "$LUCI_QOSMATE_VER" "$LUCI_QOSMATE_APK"
copy_canonical_apk "luci-i18n-qosmate-zh-cn" "$LUCI_QOSMATE_VER" "$I18N_APK"

rm -rf "$TMP_DIR"

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== QoSmate 模块准备完成（qosmate ${QOSMATE_VER} / luci-app-qosmate ${LUCI_QOSMATE_VER}） ==="
