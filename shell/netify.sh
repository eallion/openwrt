#!/bin/bash
# ==============================================================================
# Netify Agent v5 独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从 Netify 官方 OpenWrt 25.12 x86_64 仓库 (https://download.netify.ai/5/openwrt/25.12/x86_64/)
#    动态获取 Netify 5 全量 .apk 包（涵盖 netifyd 5.x、netify-plm、netify-proc-* 与 netify-sink-*）
# 2. 通过 apk adbdump 读取包内真实 name 与 version，按 <name>-<version>.apk 规范
#    重命名后注入 /home/build/immortalwrt/packages/（供 ImageBuilder 解析依赖并优先安装 5.x）
# 3. 优先检查并复用本地/系统已存在的官方验签公钥，缺失时下载注入 files/etc/apk/keys/，
#    并生成 files/etc/uci-defaults/98-netify-feed.sh 在固件首次启动时检查复用或补齐 key 与源
# 4. 仅当本地签名私钥存在时生成已签名 packages.adb，否则清理旧索引交由 ImageBuilder 签发
# ==============================================================================

set -e

echo "=== 正在执行 Netify Agent v5 模块准备工作 (25.12 APK) ==="

REPO_URL="https://download.netify.ai/5/openwrt/25.12/x86_64"
KEY_URL="https://download.netify.ai/5/openwrt/netify-6a0f68af.rsa.pub"
FEED_LINE="${REPO_URL}/packages.adb"

PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/netify-download"
KEYS_DIR="files/etc/apk/keys"
UCI_DEFAULTS_DIR="files/etc/uci-defaults"

# 定位 apk-tools v3 可执行文件
APK_BIN="$(command -v apk || true)"
if [ -z "$APK_BIN" ] && [ -x /home/build/immortalwrt/staging_dir/host/bin/apk ]; then
    APK_BIN="/home/build/immortalwrt/staging_dir/host/bin/apk"
elif [ -z "$APK_BIN" ] && [ -x ./staging_dir/host/bin/apk ]; then
    APK_BIN="./staging_dir/host/bin/apk"
fi

if [ -z "$APK_BIN" ]; then
    echo "错误：未找到 apk 工具（请在 OpenWrt 25.12 ImageBuilder 容器环境中运行）"
    exit 1
fi

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

# 1. 检查本地/系统是否已存在 Netify 官方 APK 验签公钥：有则复用，无则下载
KEY_NAME="netify-6a0f68af.rsa.pub"
TARGET_KEY="${KEYS_DIR}/${KEY_NAME}"
EXISTING_KEY=""
for k in \
    "$TARGET_KEY" \
    "/home/build/immortalwrt/keys/${KEY_NAME}" \
    "/etc/apk/keys/${KEY_NAME}" \
    "${KEYS_DIR}"/*netify* \
    "/home/build/immortalwrt/keys"/*netify* \
    /etc/apk/keys/*netify*; do
    if [ -s "$k" ]; then
        EXISTING_KEY="$k"
        break
    fi
done

mkdir -p "$KEYS_DIR" "$UCI_DEFAULTS_DIR"
if [ -n "$EXISTING_KEY" ]; then
    echo "检测到已存在 Netify APK 验签公钥 (${EXISTING_KEY})，直接复用，跳过下载"
    KEY_BASENAME=$(basename "$EXISTING_KEY")
    if [ "$(dirname "$EXISTING_KEY")" != "$KEYS_DIR" ]; then
        cp -v "$EXISTING_KEY" "${KEYS_DIR}/${KEY_BASENAME}"
    fi
    ACTIVE_KEY="${KEYS_DIR}/${KEY_BASENAME}"
else
    KEY_FILE="${TMP_DIR}/${KEY_NAME}"
    echo "未检测到本地公钥，正在下载 Netify APK 验签公钥: $KEY_URL"
    curl -fsSL "$KEY_URL" -o "$KEY_FILE"
    if [ ! -s "$KEY_FILE" ]; then
        echo "错误：下载的 Netify 公钥文件为空"
        exit 1
    fi
    cp -v "$KEY_FILE" "$TARGET_KEY"
    ACTIVE_KEY="$TARGET_KEY"
fi

if [ -d /home/build/immortalwrt/keys ]; then
    BUILDER_KEY="/home/build/immortalwrt/keys/$(basename "$ACTIVE_KEY")"
    if [ ! -s "$BUILDER_KEY" ]; then
        cp -v "$ACTIVE_KEY" "$BUILDER_KEY" 2>/dev/null || true
    fi
fi

# 生成固件首启检查脚本：保留配置恢复后执行，若路由器已有 key/源则复用，缺失时再按需补齐
UCI_FEED_SCRIPT="${UCI_DEFAULTS_DIR}/98-netify-feed.sh"
cat > "$UCI_FEED_SCRIPT" <<EOF
#!/bin/sh

KEY_URL="${KEY_URL}"
KEY_FILE="/etc/apk/keys/${KEY_NAME}"
FEED_LINE="${FEED_LINE}"
CUSTOMFEEDS_FILE="/etc/apk/repositories.d/customfeeds.list"
EOF
cat >> "$UCI_FEED_SCRIPT" <<'EOF'

# 1. 检查路由器是否已存在 Netify APK 公钥，有则复用，无则尝试下载
KEY_FOUND=0
for k in "$KEY_FILE" /etc/apk/keys/*netify* /etc/apk/keys/*6a0f68af*; do
    if [ -s "$k" ]; then
        KEY_FOUND=1
        break
    fi
done

if [ "$KEY_FOUND" -eq 0 ]; then
    mkdir -p /etc/apk/keys
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 5 "$KEY_URL" -o "$KEY_FILE" >/dev/null 2>&1 || rm -f "$KEY_FILE"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 5 "$KEY_URL" -O "$KEY_FILE" >/dev/null 2>&1 || rm -f "$KEY_FILE"
    fi
fi

# 2. 检查路由器是否已配置 Netify v5 源，有则复用，无则追加到 customfeeds.list
FEED_FOUND=0
for f in /etc/apk/repositories /etc/apk/repositories.d/*.list; do
    [ -f "$f" ] || continue
    if grep -Fxq "$FEED_LINE" "$f" 2>/dev/null; then
        FEED_FOUND=1
        break
    fi
done

if [ "$FEED_FOUND" -eq 0 ]; then
    mkdir -p /etc/apk/repositories.d
    touch "$CUSTOMFEEDS_FILE"
    if [ -s "$CUSTOMFEEDS_FILE" ] && [ -n "$(tail -c 1 "$CUSTOMFEEDS_FILE" 2>/dev/null)" ]; then
        printf '\n' >> "$CUSTOMFEEDS_FILE"
    fi
    printf '%s\n' "$FEED_LINE" >> "$CUSTOMFEEDS_FILE"
fi

exit 0
EOF
chmod +x "$UCI_FEED_SCRIPT"
echo "已生成固件首启检查脚本: ${UCI_FEED_SCRIPT}"

# 2. 检索 Netify v5 25.12/x86_64 仓库目录下全部 .apk 下载链接
echo "正在检索 Netify v5 仓库目录: ${REPO_URL}/"
INDEX_HTML=$(curl -fsSL "${REPO_URL}/" 2>/dev/null || true)
if [ -z "$INDEX_HTML" ]; then
    echo "错误：无法访问 Netify v5 软件源目录 ${REPO_URL}/"
    exit 1
fi

APK_HREFS=$(printf '%s\n' "$INDEX_HTML" | grep -oE 'href="[^"]*netify[^"]*\.apk"' | cut -d '"' -f 2 | sort -u || true)
if [ -z "$APK_HREFS" ]; then
    echo "错误：未在 ${REPO_URL}/ 中解析到任何 netify*.apk 文件"
    exit 1
fi

get_canonical_apk_name() {
    local apk_file="$1"
    local adb_json
    adb_json=$("$APK_BIN" adbdump --format json "$apk_file") || return 1
    printf '%s' "$adb_json" | python3 -c "
import json, sys
data = json.load(sys.stdin)
info = data['info']
name = info['name'].strip()
version = info['version'].strip()
if not name or not version:
    raise ValueError('missing name or version')
print(f'{name}-{version}.apk')
"
}

# 3. 下载全量 Netify v5 APK 并按规范注入 packages 目录
rm -f "${PKG_DIR}"/netify*.apk

DOWNLOADED_COUNT=0
for href in $APK_HREFS; do
    [ -z "$href" ] && continue
    case "$href" in
        http://*|https://*)
            url="$href"
            ;;
        /*)
            url="https://download.netify.ai${href}"
            ;;
        *)
            url="${REPO_URL}/${href}"
            ;;
    esac

    apk_name=$(basename "$url")
    dest="${TMP_DIR}/${apk_name}"
    echo "正在下载 Netify APK: $url"
    curl -fsSL "$url" -o "$dest"
    if [ ! -s "$dest" ]; then
        echo "错误：下载的 Netify APK 文件为空: $apk_name"
        exit 1
    fi

    canonical_name=$(get_canonical_apk_name "$dest")
    if [ -z "$canonical_name" ]; then
        echo "错误：无法从 $apk_name 解析包名或版本号"
        exit 1
    fi
    cp -v "$dest" "${PKG_DIR}/${canonical_name}"
    DOWNLOADED_COUNT=$((DOWNLOADED_COUNT + 1))
done

rm -rf "$TMP_DIR"

if [ "$DOWNLOADED_COUNT" -eq 0 ]; then
    echo "错误：未能成功下载任何 Netify v5 APK"
    exit 1
fi

# 4. 索引处理：若本地签名私钥已存在则更新已签名 packages.adb；否则清理旧索引，
#    交由 ImageBuilder 在 make image (package_index) 阶段生成并签名，防止未签名索引跳过签名校验
if [ -f /home/build/immortalwrt/keys/local-private-key.pem ]; then
    echo "正在为 packages 目录生成/更新已签名 APK 索引数据库 (packages.adb)..."
    (cd "$PKG_DIR" && "$APK_BIN" mkndx \
        --keys-dir /home/build/immortalwrt/keys \
        --sign /home/build/immortalwrt/keys/local-private-key.pem \
        --allow-untrusted \
        -o packages.adb *.apk)
    echo "APK 索引数据库更新完成"
else
    rm -f "${PKG_DIR}/packages.adb"
fi

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== Netify Agent v5 模块准备完成 ==="
