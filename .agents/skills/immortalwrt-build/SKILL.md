---
name: immortalwrt-build
description: 维护本 ImmortalWrt 25.12 x86-64 ImageBuilder 仓库时使用，包括新增或升级自定义模块、修复 APK feed 与签名、LuCI 页面和中文 i18n、sysupgrade 保留文件、GitHub Actions 构建与发布问题。
---

# ImmortalWrt 构建维护

## 先了解仓库结构

- `x86-64/build.sh`：主构建入口。先合并 `shell/apk-custom-packages.sh` 中的 `CUSTOM_PACKAGES`，再按包名触发 `shell/*.sh` 模块，最后执行 `make image FILES="/home/build/immortalwrt/files" ROOTFS_PARTSIZE=4096`。
- `shell/apk-custom-packages.sh`：自定义模块启用开关。上游同步的包清单默认全部注释；不要擅自取消注释。
- `shell/module-common.sh`：模块公共库，提供 `http_fetch_to_file`、`resolve_github_latest_release`、`fetch_github_content_file`、`get_canonical_apk_name`、`build_luci_i18n_apk`、`update_local_pkg_index` 等。
- `shell/po2lmo.py`：纯 Python 的 gettext `.po` 转 LuCI `.lmo` 编译器，必须保留 `msgctxt`、复数与转义语义。
- `shell/generate-release.py`：根据构建产物 manifest、上游 commit 与构建参数生成 `release.md`（Release note）和 `email.html`（独立 HTML 邮件）。
- `shell/release-modules.tsv`：发布说明中“已启用模块”的元数据，格式为 `检测包名<TAB>模块名<TAB>说明`；是否显示由 manifest 中实际安装包动态决定。
- `files/`：ImageBuilder 构建时通过 `FILES` 直接注入固件的文件。能在这里解决的页面/脚本问题不要依赖 `sysupgrade.conf`。
- `x86-64/immortalwrt.config`：ImageBuilder 配置，当前为 ext4 combined EFI 镜像。
- 产物：`immortalwrt-x86-64-generic-ext4-combined-efi.img.gz`，根文件系统为 ext4，不走 squashfs overlay。

## 仓库约束

- 不要恢复 24.10 配置、workflow、opkg/IPK 相关内容；当前是 25.12 APK 体系。
- 不修改 `ROOTFS_PARTSIZE` 默认值（4096 MB）。
- 不添加自定义 PPPoE 开关；保留 ImmortalWrt 原生 PPPoE 配置。
- 构建使用免费 GitHub runner；发布使用 workflow 的 `${{ github.token }}`，不要恢复 `TOKEN_FOR_OPENWRT`。
- 不连接 SSH，不执行 `git push`、`git rebase`、`git reset`；删除文件用 `trash-put`（不可用时再 `rm`）。
- 不保留向后兼容层；修复问题选最简单、直接、可验证的方案。
- 修改后清理测试注入到仓库的产物（如 `files/etc/apk/keys/`）和 `shell/__pycache__`。

## 常见任务流程

### 1. 新增或升级第三方 APK 模块

1. 先读现有 `shell/appflow.sh`、`shell/qosmate.sh`、`shell/tailscale.sh` 等，复用 `module-common.sh`，不要另写一套下载/报错逻辑。
2. 解析上游版本与资产：
   - GitHub Release 用 `resolve_github_latest_release`；
   - 下载用 `http_fetch_to_file`，失败时用 `$LAST_HTTP_REASON` 输出明确原因；
   - 需要固定 tag 下的单个源码文件时用 `fetch_github_content_file`（GitHub Contents API），不要直接依赖 `raw.githubusercontent.com`。
3. 用 `apk adbdump --format json` 读取包元数据，必要时用 `get_canonical_apk_name` 获取规范文件名；不要凭 URL 猜包名版本。
4. 注入 `/home/build/immortalwrt/packages/` 后用 `update_local_pkg_index` 更新本地索引；带签名的 feed 同时把公钥写入 `files/etc/apk/keys/` 与构建期 `keys/`。
5. 把包加入 `shell/apk-custom-packages.sh` 的启用行，并在 `x86-64/build.sh` 中按需增加条件追加逻辑。
6. 若需要该模块出现在 Release note 与邮件通知的“已启用模块”表格，在 `shell/release-modules.tsv` 增加一行：`检测包名<TAB>模块名<TAB>说明`。检测包名选模块启用后必定写入 `bin/targets/x86/64/immortalwrt-x86-64-generic.manifest` 的核心包；不需要修改 `shell/generate-release.py` 或 workflow。
7. 用本地模拟测试验证：创建 `/home/build/immortalwrt/packages`、`keys`，准备 `apk` 可执行文件（可把本地 `apk.static` 软链为 `PATH` 中的 `apk`），运行模块脚本，检查下载包能被 `apk adbdump` 解析且文件名正确。测试后清理 `/home/build` 与临时目录。

### 2. 修复 LuCI 中文缺失或不全

1. 先判断是上游未发布语言包，还是安装路径/domain 不对。
   - 语言包安装路径固定为 `/usr/lib/lua/luci/i18n/<domain>.zh-cn.lmo`。
   - 包名格式为 `luci-i18n-<app>-zh-cn`，依赖对应 `luci-app-<app>`。
2. 上游有官方 i18n APK 时优先使用；没有时从对应仓库/tag 获取 `po/zh_Hans/<domain>.po`，调用 `build_luci_i18n_apk`：
   - 先确认 `.po` 是对应 tag 的版本，避免主程序与翻译版本错位；
   - 生成 `.apk` 后用 `apk adbdump --format json` 检查 `name`、`version`、`arch:noarch`、`depends`；
   - 解包检查 `.lmo` 确实落在 `/usr/lib/lua/luci/i18n/`；
   - 不要把 `.po` 或 `.lmo` 直接塞进仓库提交。
3. 修改 `po2lmo.py` 后必须做回归验证：对同一份 `.po`，与官方 `po2lmo` 产物字节比较；至少覆盖 `msgctxt`、转义、复数条目。
4. 构建时由 `build.sh` 检测生成的 `luci-i18n-*-zh-cn-*.apk` 并追加包名，避免包名已写但 APK 未生成导致 `make image` 失败。

### 3. 修复 LuCI 页面报错或混合内容

1. 先从公开站点抓取实际返回的 JS/CSS/静态资源，确认文件存在且内容是否与上游一致；不要直接假定是缺依赖。
2. 页面报 `SyntaxError: Unexpected token '<'` 时，优先检查 `fetch`/`request.get` 后直接 `res.json()` 的位置，以及所请求外部 URL 是否返回 HTML 错误页（如 503）。浏览器端错误不等于路由器不能访问外网。
3. 页面在 HTTPS 下 iframe/脚本被拦截时，检查是否硬编码 `http://`；固件内覆盖文件改 HTTPS 或相对协议。
4. 修复方式优先用 `files/` 下同名路径覆盖官方文件，并保持上游功能不变（只加最小容错或协议修复）。覆盖文件要注明来源/修改原因，并在 `README.md` 记录。
5. 验证：`node --check <file.js>` 检查语法；必要时用 `curl` 对比 live 站点文件确认是官方原版。

### 4. 排查 sysupgrade 保留配置问题

- `/etc/sysupgrade.conf` 只决定备份 tar 包含哪些路径，不是“永久保留”开关。
- 正常 `sysupgrade` 保留配置时，会先备份、写入新镜像，再在首次启动挂载新 rootfs 后解包备份；但以下情况会丢文件：
  - 直接写盘/整盘镜像写入或 `sysupgrade -n`；
  - 文件属于某个包，后续 `apk` 升级/重装或首启脚本/服务重新生成；
  - 条目写成相对路径、带引号/空格/Windows CRLF，或备份时文件不存在；
  - 文件位于 `/tmp`、`/var` 等 tmpfs。
- 对必须随固件固定的脚本、页面、配置，优先放 `files/` 或由 `files/etc/uci-defaults/99-custom.sh` 幂等生成，不依赖用户路由器的 `sysupgrade.conf`。
- 需要用户侧检查时给出命令检查是否进入备份列表（如 `sysupgrade --list-backup`/`sysupgrade -l`，以设备实际脚本参数为准）。

### 5. 定位是上游问题还是构建问题

- 上游本体的 bug：官方源码/Release/静态资源本身有问题，如外部请求无容错、上游 Release 缺语言包、feed 缺包。
- 构建问题：包未注入、索引未更新、签名公钥缺失、脚本因 HTTP 403/429/503 直接失败、缓存目录所有权报错。
- 先用 `git log`/`git show` 找引入提交，再复现；能用包元数据或 HTTP 响应证明的不要靠猜。
- 上游同步说明：`shell/apk-custom-packages.sh` 中上游包清单保持注释，只维护本项目自定义模块。

### 6. 修改 Release note 或邮件通知模板

- 模板位于 `shell/generate-release.py`，生成 `release.md` 与 `email.html`。
- workflow 使用 `body_path: release.md` 与 `html_body: file://email.html`；不要恢复旧 `release.txt` / `email_body.md` 逻辑或 `convert_markdown: true`。
- 邮件 Secrets 为 `MAIL_HOST`、`MAIL_PORT`、`MAIL_USERNAME`、`MAIL_PASSWORD`、`MAIL_TO`、`MAIL_FROM`；不要写死 `server_port` 或 `secure`，由 action 按端口自动判断（465 启用隐式 TLS，其他端口走 STARTTLS/明文），并保留 `require_tls: true`。
- “已启用模块”必须从 `immortalwrt-x86-64-generic.manifest` 动态读取，不在模板中写死模块列表；新增模块只在 `shell/release-modules.tsv` 增加元数据行。
- 上游 commit SHA 与首行 message 由 check job 输出并通过 step env 传入生成脚本；仓库地址从 `GITHUB_REPOSITORY` 获取，不要写死 `eallion/openwrt`。
- 上游 commit 状态保存在 `release.md` 末尾的隐藏注释 `<!-- build-state immortalwrt=... homeproxy=... -->`，check job 从最新 Release 的正文读取并比对；不要使用 `gh variable set` 写仓库变量，`GITHUB_TOKEN` 无 variables 权限会返回 HTTP 403。
- 修改后可用真实 Release 数据配合临时 manifest 运行 `python3 shell/generate-release.py`，将 `OUTPUT_DIR` 指向临时目录并检查生成的 Markdown 与 HTML。

### 7. 提交前验证清单

```bash
bash -n x86-64/build.sh shell/*.sh
node --check files/www/luci-static/resources/view/*.js 2>/dev/null || true
python3 -m py_compile shell/po2lmo.py shell/generate-release.py && trash-put shell/__pycache__ 2>/dev/null || rm -rf shell/__pycache__
git diff --check
git status --short
```

- 检查 workflow YAML 语法（如 `python3 -c 'import yaml; yaml.safe_load(open(...))'`，若环境无 PyYAML 则用可用的解析工具）。
- 测试脚本不要留下 `files/etc/apk/keys/`、临时 `files/` 文件、`/home/build` 模拟目录。
- 向用户汇报：说明根因、改了哪些文件、已验证内容、哪些问题必须重新构建刷机后才能在设备生效。

## 更多 Bug 修复案例

读取 `references/bug-playbook.md` 获取本项目已发生的真实故障模式与对应排查手法。
