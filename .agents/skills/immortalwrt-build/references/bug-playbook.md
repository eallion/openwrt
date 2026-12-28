# 本项目 Bug 修复 Playbook

按“症状 -> 先验证什么 -> 常见根因 -> 正确修复”记录，避免重复踩坑。

## 1. GitHub `raw.githubusercontent.com` 返回 503 HTML

- 症状：构建脚本下载 `raw.githubusercontent.com/...` 报 HTTP 503；或 LuCI 前端请求 `raw.githubusercontent.com` 得到 `<!DOCTYPE html>`，`res.json()` 抛 `SyntaxError: Unexpected token '<'`。
- 先验证：`curl -sS -L -w '%{http_code} %{content_type}' -o /tmp/out <url>`，并查看 `head -c 200 /tmp/out`。
- 正确做法：
  - 构建脚本取仓库单文件：用 `fetch_github_content_file <repo> <ref> <path> <dest>`（Contents API + base64），不要依赖 raw CDN。
  - 前端读取外部 JSON：对 `res.json()` 加 try/catch 或先判断 `Content-Type`/响应文本，失败降级为空数据，不要阻断整个页面加载。
  - 不要把“本机/路由器能访问 GitHub”等同于该 CDN 资源一定成功。

## 2. 上游 Release 没有中文语言包 APK

- 症状：上游只发布主程序 APK，没有 `luci-i18n-*-zh-cn-*.apk`，界面中文缺失。
- 先验证：检查 Release 资产列表；在源仓库对应 tag 下确认存在 `po/zh_Hans/<domain>.po`。
- 正确做法：
  - 用 GitHub Contents API 下载对应 tag 的 `.po`（不要用默认分支）。
  - 用 `python3 shell/po2lmo.py input.po output.lmo` 编译。
  - 用 `apk mkpkg` 打包为 noarch APK，路径 `/usr/lib/lua/luci/i18n/<domain>.zh-cn.lmo`，`depends` 指向主应用包。
  - 版本号跟随主应用 APK 的规范版本，避免依赖解析失败。
  - 构建脚本生成后验证：`apk adbdump --format json` 查包名/版本/arch/depends；解包确认 `.lmo` 路径与大小。
- 注意：修改 `po2lmo.py` 时用官方 `po2lmo` 对同一 `.po` 做字节级对比，尤其检查 `msgctxt` 与复数。

## 3. `apk` 包文件名与包内元数据不一致

- 症状：`make image` 按包名找不到包，或下载后文件名与预期版本不同。
- 正确做法：
  - 不要从 URL 基名推断包名/版本；用 `apk adbdump --format json` 读取 `info.name`、`info.version`。
  - 用 `get_canonical_apk_name` 统一重命名，并调用 `update_local_pkg_index` 更新本地 `packages.adb`。
  - 签名 feed 需要把对应公钥放到 `/home/build/immortalwrt/keys/`（构建期）和 `files/etc/apk/keys/`（固件内）；公钥文件名与签名的 keyname 对齐。

## 4. 构建缓存仓库 `dubious ownership`

- 症状：容器内对挂载/缓存的 git 仓库执行 `fetch/checkout` 报 `detected dubious ownership`。
- 正确做法：在容器内执行 `git config --global --add safe.directory "$STORE_APK_REPO_DIR"` 后再操作；不要 `chown` 整个缓存或删缓存绕过。

## 5. GitHub Actions 发布或邮件失败

- Release 上传 401/403：workflow 需要 `permissions: contents: write`，`softprops/action-gh-release` 显式传 `token: ${{ github.token }}`。
- 邮件 501：Resend SMTP 用户名不是邮箱；发件人必须明确为 `Name <address>` 格式，例如 `from: 'ImmortalWrt Build <${{ secrets.MAIL_FROM }}>'`。
- 下载第三方源误命中 `/targets/` 路径：正则解析 `packages.adb` 时排除 `/targets/`，避免选中仅用于目标根文件系统的包。

## 6. LuCI 页面外部资源失败导致整页报错

- 症状：页面只显示 `SyntaxError` 或空白，服务端和包依赖都正常。
- 排查顺序：
  1. `curl` 页面静态 JS 是否 200、是否与官方包一致；
  2. 搜索 JS 中 `res.json()`、`JSON.parse`、外部 `http(s)://` 请求；
  3. 用 `curl -I` 检查外部 URL 的 HTTP 状态和 `Content-Type`；
  4. 若是混合内容，检查 HTTPS 页面里硬编码的 `http://`。
- 修复：用 `files/` 覆盖官方 JS，加最小容错或协议修复，记录修改原因并写进 README。

## 7. `sysupgrade.conf` 中的文件没有保留

- 先澄清：`/etc/sysupgrade.conf` 只影响 `sysupgrade` 的备份列表，且必须走保留配置的 sysupgrade。
- 常见失败原因：
  - 直接写盘/整盘刷写，未执行 sysupgrade 备份恢复；
  - 文件由包提供并被重装/升级，或由服务/首启脚本启动时覆盖；
  - 路径含 Windows CRLF、空格、引号，或备份时文件尚不存在；
  - 文件位于 tmpfs（`/tmp`、`/var`、`/run`）。
- 正确方案：固件需要固定的文件放仓库 `files/`；需要运行时生成则写到 `files/etc/uci-defaults/99-custom.sh`，并保证幂等（如删除重复条目、已存在则跳过）。

## 8. ext4 combined 镜像与保留配置

- 本项目输出 `immortalwrt-x86-64-generic-ext4-combined-efi.img.gz`，rootfs 是 ext4，不是 squashfs+overlay。
- 整个镜像写盘会覆盖 rootfs；依赖 sysupgrade 备份恢复才有“保留配置”。
- 不要把希望寄托在用户设备上的 `/etc/sysupgrade.conf`；仓库能内置就内置。

## 9. Docker 防火墙与默认配置

- `files/etc/uci-defaults/99-custom.sh` 会在首次启动运行，修改网络、防火墙、SSH、Docker zone。
- 修改该脚本时保持幂等：重复刷机保留配置时不能不断追加相同规则/条目。
- `99-zz-dnsmasq.sh` 必须在 `99-default-settings` 之后执行，避免被默认脚本覆盖。

## 10. 本地验证模块脚本的最小方法

```bash
# 模拟构建目录
sudo mkdir -p /home/build/immortalwrt/packages /home/build/immortalwrt/keys
sudo chown -R "$(id -u):$(id -g)" /home/build/immortalwrt

# 让模块脚本找到 apk
mkdir -p /tmp/opencode/test-bin
ln -sf /tmp/opencode/apk-tool/sbin/apk.static /tmp/opencode/test-bin/apk
PATH="/tmp/opencode/test-bin:$PATH" bash shell/appflow.sh

# 检查注入结果
ls -lh /home/build/immortalwrt/packages
apk adbdump --format json /home/build/immortalwrt/packages/luci-i18n-appflow-zh-cn-*.apk | head

# 测试后清理，避免污染仓库（注意 keys 可能写到 files/etc/apk/keys）
sudo rm -rf /home/build
git status --short
```

- 不要提交测试生成的 `files/etc/apk/keys/` 或 `files/etc/apk/repositories.d/`（已在 `.gitignore` 中常规忽略，但仍需检查）。
- 改动任何模块脚本后至少运行 `bash -n`；改动 Python 工具运行 `py_compile`；改动 JS 运行 `node --check`；最后 `git diff --check`。
