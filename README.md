# OpenWrt (ImmortalWrt) ImageBuilder

基于 GitHub Actions 与 `immortalwrt/imagebuilder` 容器自动化构建 ImmortalWrt 25.12（`x86-64`、`ext4`、EFI）固件镜像的工作流仓库，支持自定义根分区大小、可选 Docker 及按需启用第三方 APK 独立模块。

[![GitHub](https://img.shields.io/github/license/wukongdaily/AutoBuildImmortalWrt.svg?label=LICENSE&logo=github&logoColor=%20)](https://github.com/wukongdaily/AutoBuildImmortalWrt/blob/master/LICENSE) [![build-x86-64-immortalwrt-25.12](https://github.com/eallion/openwrt/actions/workflows/build-x86-64-25.12.yml/badge.svg?branch=wukongdaily%2FAutoBuildImmortalWrt)](https://github.com/eallion/openwrt/actions/workflows/build-x86-64-25.12.yml)

---

## 目录

- [项目特性](#项目特性)
- [仓库结构](#仓库结构)
- [构建与自定义配置](#构建与自定义配置)
  - [1. GitHub Actions 构建参数](#1-github-actions-构建参数)
  - [2. 软件包管理与第三方源](#2-软件包管理与第三方源)
  - [3. 首次启动初始化脚本](#3-首次启动初始化脚本)
- [独立模块配置与使用说明](#独立模块配置与使用说明)
  - [模块总览](#模块总览)
  - [一、官方源未收录（或仅旧版）的模块](#一官方源未收录或仅旧版的模块)
  - [二、跟踪上游最新二进制重打包的模块](#二跟踪上游最新二进制重打包的模块)
- [固件下载与完整性校验](#固件下载与完整性校验)
- [软件源镜像与上游参考](#软件源镜像与上游参考)

---

## 项目特性

- **基于官方 ImageBuilder 容器构建**：工作流固定基于 `immortalwrt/imagebuilder:x86-64-openwrt-25.12.2`，采用 OpenWrt 25.12 新版 `apk-tools` 包管理体系与 Linux 6.12 内核。
- **自定义固件容量与网络默认配置**：默认根分区大小 `4096 MB`（`4GB`，可按需调整），默认 LAN 口 IP 为 `192.168.0.1`。
- **可选组件按需集成**：通过 GitHub Actions 参数控制是否预装 `luci-i18n-dockerman-zh-cn`（Docker 管理），通过 `shell/apk-custom-packages.sh` 开关第三方插件与独立模块。
- **模块化上游包注入**：针对官方源未收录或版本滞后的工具，提供 `shell/*.sh` 独立模块在构建期自动获取、规范重打包（`<name>-<version>.apk`）并按需注入本地索引与验签公钥。
- **GitHub Actions 异常诊断注解**：统一由 [shell/module-common.sh](shell/module-common.sh) 处理网络请求，遇到 GitHub API 限流（HTTP 403/429）、镜像源回退、404/5xx 或网络超时等情况时自动输出 `::warning` / `::error` 注解。

---

## 仓库结构

| 路径 | 作用说明 |
| --- | --- |
| [.github/workflows/build-x86-64-25.12.yml](.github/workflows/build-x86-64-25.12.yml) | GitHub Actions 主构建工作流（支持手动触发与 `repository_dispatch`，生成镜像、SHA-256 并发布 Release） |
| [x86-64/build.sh](x86-64/build.sh) | 容器内构建主脚本，负责合并官方包与第三方包、同步第三方仓库、触发独立模块并调用 `make image` |
| [x86-64/immortalwrt.config](x86-64/immortalwrt.config) | ImageBuilder 目标配置（`x86_64`、`ext4`、EFI、默认系统组件如 `default-settings-chn`、`dnsmasq-full` 等） |
| [shell/apk-custom-packages.sh](shell/apk-custom-packages.sh) | 25.12 APK 第三方插件及独立模块启用开关文件（取消注释即启用） |
| [shell/apk-prepare-packages.sh](shell/apk-prepare-packages.sh) | 解压整理来自第三方仓库（`wukongdaily/apk.git`）的 `.run` 与 `.apk` 软件包 |
| [shell/module-common.sh](shell/module-common.sh) | 独立模块公共库：GitHub API/网页双通道回退、HTTP 错误与限流诊断、`apk adbdump` 重命名与索引更新 |
| [shell/generate-release.py](shell/generate-release.py) | 根据实际构建 manifest 生成 Release note（Markdown）与邮件通知（HTML） |
| [shell/release-modules.tsv](shell/release-modules.tsv) | 发布说明模块展示元数据（按构建 manifest 实际安装包动态判定是否启用） |
| [shell/easytier.sh](shell/easytier.sh) | EasyTier 独立模块安装脚本 |
| [shell/carbon.sh](shell/carbon.sh) | Carbon 主题 APK 与公钥独立模块安装脚本 |
| [shell/maofan.sh](shell/maofan.sh) | MaoFan 主题套件 APK、验签公钥与 STUN 二进制独立模块安装脚本 |
| [shell/netify.sh](shell/netify.sh) | Netify Agent v5 套件、验签公钥及首启检查脚本注入模块 |
| [shell/appflow.sh](shell/appflow.sh) | AppFlow 每应用流量统计 APK（含图标包与可选中文语言包）独立模块安装脚本 |
| [shell/qosmate.sh](shell/qosmate.sh) | QoSmate 服务质量与按设备限速 APK（签名 feed）独立模块安装脚本 |
| [shell/cloudflared.sh](shell/cloudflared.sh) | Cloudflared 最新版静态二进制重打包独立模块 |
| [shell/ddns-go.sh](shell/ddns-go.sh) | DDNS-GO 最新版静态二进制重打包独立模块 |
| [shell/tailscale.sh](shell/tailscale.sh) | Tailscale 最新版静态二进制重打包独立模块（替代 feed 旧版） |
| [files/etc/uci-defaults/99-custom.sh](files/etc/uci-defaults/99-custom.sh) | 固件首次启动默认网络、防火墙、SSH 与 Docker 区域初始化脚本 |
| [files/etc/uci-defaults/99-zz-dnsmasq.sh](files/etc/uci-defaults/99-zz-dnsmasq.sh) | 在 `99-default-settings` 之后执行，仅当 UCI 配置了 `logfacility` 时移除冲突的 `log-facility=/dev/null` |
| [files/usr/bin/dnsmasq-log-rotate.sh](files/usr/bin/dnsmasq-log-rotate.sh) | 预置到 `/usr/bin/`：`dnsmasq` 日志轮转与清理脚本（30 天 / 1GB 双上限先到为准，参数可调） |
| [files/usr/bin/netify-log-rotate.sh](files/usr/bin/netify-log-rotate.sh) | 预置到 `/usr/bin/`：Netify v5 流日志合并、压缩与清理脚本（30 天 / 1GB 双上限先到为准，参数可调） |

---

## 构建与自定义配置

### 1. GitHub Actions 构建参数

工作流支持以下触发方式：

- **每日定时检查（`schedule`）**：每天 UTC 12:00（北京时间 20:00，美东 07:00-08:00，美西 04:00-05:00）自动检查上游 `immortalwrt/immortalwrt` 的 `openwrt-25.12` 分支与 `immortalwrt/homeproxy` 的 `master` 分支最新 commit；任一与上次成功构建记录的 commit 不同才构建，无更新则跳过（仅记录 workflow log，不产生提交与邮件）。
- **手动触发（`workflow_dispatch`）**：在仓库 **Actions -> build-x86-64-immortalwrt-25.12 -> Run workflow** 中配置参数后启动；默认仍先检查上游更新，选择 `force=yes` 可跳过检查强制构建。
- **Webhook 触发（`repository_dispatch`）**：事件类型为 `immortalwrt-update-2512`（默认使用工作流预设值构建，同样执行上游更新检查）。

| 参数名 | 默认值 | 说明 |
| --- | --- | --- |
| `profile` | `4096` | 固件根分区大小（单位 MB），支持英文逗号分隔多个值以连续构建（如 `4096`） |
| `include_docker` | `no` | 是否预安装 Docker 管理插件（`yes` 时追加 `luci-i18n-dockerman-zh-cn`） |
| `force` | `no` | `yes` 时跳过上游更新检查并强制构建 |

上游 commit 记录以隐藏注释 `<!-- build-state immortalwrt=... homeproxy=... -->` 保存在最新 Release 的说明正文中，每次构建成功发布 Release 时自动更新，检查任务从最新 Release 读取并比对；检查与构建共用 `immortalwrt-daily-build` 并发组，新的检查会取消正在进行的旧构建。

工作流启动容器时会自动透传 `GITHUB_ACTIONS` 与 `${{ github.token }}`，用于启用 Actions 日志注解并缓解 `api.github.com` 限流。

### 2. 软件包管理与第三方源

固件内置的软件包由两部分合并而成：

1. **官方软件源内置包（[x86-64/build.sh](x86-64/build.sh)）**
   默认包含：`bind-dig`、`curl`、`irqbalance`、`luci-app-autoreboot`、`luci-app-homeproxy`、`luci-app-uhttpd`、`luci-app-vlmcsd`、`luci-app-wol` 及中文语言包、`openssh-sftp-server`、`git`、`git-http`、`kmod-tcp-bbr`、`luci-i18n-firewall-zh-cn`、`luci-i18n-package-manager-zh-cn`、`fdisk`、`cfdisk`、`script-utils`。如需增删官方仓库插件，直接修改 `x86-64/build.sh` 中的 `PACKAGES` 变量。
2. **第三方软件源与按需模块（[shell/apk-custom-packages.sh](shell/apk-custom-packages.sh)）**
   - 当 `CUSTOM_PACKAGES` 非空时，`x86-64/build.sh` 会自动拉取 `https://github.com/wukongdaily/apk.git` 并运行 `shell/apk-prepare-packages.sh` 解压其中第三方 `.run`/`.apk` 包供安装。
   - 若启用 `luci-app-ssr-plus`，`x86-64/build.sh` 会自动下载 `mihomo` 内核至 `files/usr/bin/mihomo`。
   - **独立模块联动**：启用下述独立模块中的包名后，无需手动运行对应脚本，`x86-64/build.sh` 会在 `make image` 前按关键字自动触发对应 `shell/*.sh`。

### 3. 首次启动初始化脚本

`files/etc/uci-defaults/` 下的脚本会在刷机首次启动的 `S10boot` 阶段（`sysupgrade` 恢复旧配置备份之后）自动按字典序执行一次：

- **[files/etc/uci-defaults/99-custom.sh](files/etc/uci-defaults/99-custom.sh)**
  - 将默认防火墙 `@zone[1]`（WAN 区域）入站设为 `ACCEPT` 方便首次访问 WebUI；
  - 幂等添加 `time.android.com` → `203.107.6.88` 的 DHCP 域名映射，已存在时跳过，避免保留配置刷机后重复累积；
  - 固定 LAN 口为静态 IP `192.168.0.1`（掩码 `255.255.255.0`）；
  - 将 dropbear SSH 限制在 `lan` 接口；SFTP 由 `openssh-sftp-server` 提供 `/usr/libexec/sftp-server`；
  - 若固件包含 Docker（检测到 `dockerd`），自动创建 `docker` 防火墙区域（`172.16.0.0/12`）与 `docker <-> lan / wan` 转发规则；
  - 更新 `/etc/openwrt_release` 中的 `DISTRIB_DESCRIPTION`。
- **[files/etc/uci-defaults/99-zz-dnsmasq.sh](files/etc/uci-defaults/99-zz-dnsmasq.sh)**
  - **解决痛点**：ImmortalWrt `default-settings-chn` 自带的 `99-default-settings`（按字典序 `99-d`）每次刷机都会向 `/etc/dnsmasq.conf` 无条件追加 `log-facility=/dev/null`。若用户同时在 `/etc/config/dhcp` 中设置了 `option logfacility`（例如用于对接 `syslog-ng` 或写日志文件），会导致 `dnsmasq` 报 `illegal repeated keyword` 启动失败并影响全网 DNS/DHCP。
  - **处理机制**：该脚本排在 `99-default-settings` 之后（`99-z`）运行，且遵循非破坏原则：**仅当检测到 UCI `/etc/config/dhcp` 已配置非空 `logfacility` 时**，才精准删除 `/etc/dnsmasq.conf` 中的 `log-facility=/dev/null` 行，未配置日志时保留系统原有静音行为。
  - **配套日志轮转**：若将 `option logfacility` 指向 `/srv/logs/dnsmasq/dnsmasq.log`，可配合固件预置的 [files/usr/bin/dnsmasq-log-rotate.sh](files/usr/bin/dnsmasq-log-rotate.sh) 加入 `cron`（如 `*/15 * * * * /usr/bin/dnsmasq-log-rotate.sh`），实现“最多保留 `KEEP_DAYS=30` 天、且目录总容量不超过 `MAX_SIZE_MB=1024`（1GB），先到先清理”（超过 `ROTATE_SIZE_MB=100` 自动切分并压缩，参数可在脚本顶部修改）。

> **SSH 端口与刷机保留配置**：构建中默认使用 `22` 端口，不写死端口。如需改端口，在设备上编辑 `/etc/config/dropbear`，修改或添加 `option Port '2222'` 后执行 `/etc/init.d/dropbear restart`。`dropbear` 自带 `/lib/upgrade/keep.d/dropbear`，已把 `/etc/dropbear/authorized_keys` 与 host key 纳入 sysupgrade 备份，`/etc/config/dropbear` 为 conffile，因此保留数据刷机时端口修改与公钥都会保留。

---

## 独立模块配置与使用说明

所有独立模块均通过 [shell/apk-custom-packages.sh](shell/apk-custom-packages.sh) 中的 `CUSTOM_PACKAGES` 控制启用（取消注释）与禁用（加 `#` 注释），并通过 [shell/module-common.sh](shell/module-common.sh) 实现 GitHub API 限流检测回退、HTTP 诊断与包名规范化。**未启用时不会向固件注入任何对应文件或配置。**

> 例外：Tailscale 是官方源已收录但版本滞后的组件，直接在 [x86-64/build.sh](x86-64/build.sh) 的 `PACKAGES` 中默认启用，由 [shell/tailscale.sh](shell/tailscale.sh) 在构建期自动重打包上游最新版，不需要在 `shell/apk-custom-packages.sh` 中重复添加。

### 模块总览

| 模块 | 脚本路径 | 来源类型 | 触发关键字 | 当前默认 |
| --- | --- | --- | --- | --- |
| EasyTier | [shell/easytier.sh](shell/easytier.sh) | 官方源未收录 | `luci-app-easytier` | 启用 |
| Carbon 主题 | [shell/carbon.sh](shell/carbon.sh) | 官方源未收录 | `luci-theme-carbon` | 注释 |
| MaoFan 主题 | [shell/maofan.sh](shell/maofan.sh) | 官方源未收录（第三方签名 APK） | `luci-theme-maofan` | 启用 |
| Netify Agent v5 | [shell/netify.sh](shell/netify.sh) | 官方源仅含旧版 4.x | `netify` | 启用 |
| AppFlow | [shell/appflow.sh](shell/appflow.sh) | 官方源未收录（GitHub Release APK） | `luci-app-appflow` | 启用 |
| QoSmate | [shell/qosmate.sh](shell/qosmate.sh) | 官方源未收录（第三方签名 APK feed） | `qosmate` | 启用 |
| Cloudflared | [shell/cloudflared.sh](shell/cloudflared.sh) | 官方骨架 + 上游最新二进制重打包 | `cloudflared` | 注释 |
| DDNS-GO | [shell/ddns-go.sh](shell/ddns-go.sh) | 官方骨架 + 上游最新二进制重打包 | `ddns-go` | 注释 |
| Tailscale | [shell/tailscale.sh](shell/tailscale.sh) | 官方骨架 + 上游最新静态二进制重打包 | `tailscale` | 启用（内置） |

---

### 一、官方源未收录（或仅旧版）的模块

#### 1. EasyTier（`shell/easytier.sh`）

- **上游仓库**：https://github.com/EasyTier/luci-app-easytier
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES kmod-tun easytier luci-app-easytier luci-i18n-easytier-zh-cn"
  ```
- **模块机制**：
  - 优先通过 GitHub Releases `latest` API 解析 `EasyTier-<tag>-x86_64-SNAPSHOT.zip`；API 限流或异常时自动回退到 Releases 重定向 + `expanded_assets` + 直链 `HEAD` 探测。
  - 解压并自动删除与完整版冲突的 `*noweb*` 包后，通过 `apk adbdump` 按 `<name>-<version>.apk` 重命名注入 `/home/build/immortalwrt/packages/`。
- **配置与使用**：
  - 固件已预装核心程序 `easytier` 与中文界面，无需在 LuCI 手动上传二进制文件。
  - 登录 LuCI 后进入 **VPN -> EasyTier**（对应 UCI `/etc/config/easytier` 与核心目录 `/etc/easytier/`），配置网络名称、密钥与对等节点并保存应用即可，init 脚本会自动管理 `tun0` 与防火墙规则。

#### 2. Carbon 主题（`shell/carbon.sh`）

- **上游仓库**：https://github.com/mrjoechen/luci-theme-carbon
- **构建配置**（`shell/apk-custom-packages.sh`，默认注释）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES luci-theme-carbon"
  ```
- **模块机制**：
  - 从 GitHub Releases `latest` 下载 `luci-theme-carbon` APK（规范重命名后注入构建目录）与验签公钥 `carbon-apk.pem`（写入 `files/etc/apk/keys/carbon-apk.pem`）。
- **配置与使用**：
  - 刷机后在 LuCI **系统 -> 系统 -> 语言和界面（Language and Style）** 将主题切换为 **Carbon** 并保存应用。
  - 支持实时仪表盘卡片、Simple / Pro 导航切换、侧边栏折叠快捷键（`Ctrl` / `Cmd` + `\`）、深浅色模式及设备速度识别。

#### 3. MaoFan 主题（`shell/maofan.sh`）

- **上游仓库**：https://github.com/eallion/luci-theme-maofan （同步自 https://github.com/huladabang/luci-theme-maofan）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES maofan-data luci-app-maofan luci-theme-maofan"
  ```
- **模块机制**：
  - 从 GitHub Releases `latest` 解析并下载 `SHA256SUMS.txt`、三个已签名 APK（`maofan-data`、`luci-app-maofan`、`luci-theme-maofan`）、`maofan-apk.pub` 与 `maofan-stun-linux-amd64`，并对 APK 与 STUN 二进制执行 SHA-256 校验；通过 `apk adbdump` 按 `<name>-<version>.apk` 规范重命名后注入 `/home/build/immortalwrt/packages/`；
  - 下载 `maofan-apk.pub` 写入 `files/etc/apk/keys/maofan-apk.pub` 与构建期 `/home/build/immortalwrt/keys/maofan-apk.pub`；
  - 下载 x86_64 静态二进制 `maofan-stun-linux-amd64`，校验 SHA-256 与 ELF 头后注入 `files/usr/libexec/maofan-stun`（即固件 `/usr/libexec/maofan-stun`），用于 RFC 5780 STUN NAT 探测。
- **配置与使用**：
  - 依赖 `ucode`、`ucode-mod-fs`、`ucode-mod-ubus`、`ucode-mod-uci`、`rpcd` 与 `luci-base`，本项目已具备；本项目不包含 `nlbwmon`，MaoFan 会自动回退到 conntrack 统计。
  - 新版 Release 默认关闭自动 STUN/DoH（`auto_nat='0'`）、关闭 Bing 壁纸（`wallpaper_mode='local'`）与自动更新检查（`update_check='0'`），并保留既有 `/etc/config/maofan` 配置；
  - 刷机后在 LuCI **系统 -> 系统 -> 语言和界面（Language and Style）** 选择 **MaoFan**，或执行以下命令后刷新页面：
    ```sh
    uci set luci.themes.Maofan='/luci-static/maofan'
    uci set luci.main.mediaurlbase='/luci-static/maofan'
    uci commit luci
    ```

#### 4. Netify Agent v5（`shell/netify.sh`）

- **官方安装文档**：https://www.netify.ai/documentation/agent/v5/install/agent/openwrt
- **官方软件源**：https://download.netify.ai/5/openwrt/25.12/x86/ （包架构 `x86_64`；ImmortalWrt 25.12 官方源仅提供旧版 `netifyd` 4.x，不包含 5.x 核心及插件体系）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES netifyd netify-proc-core netify-sink-log netify-sink-socket"
  ```
  脚本会自动下载官方仓库全量 5.x APK 到构建目录供依赖解析，需要其它插件直接在 `CUSTOM_PACKAGES` 追加包名即可：
  - **社区软件（GPLv3 / 商业双许可）**：`netify-proc-core`（核心流数据编码/分发处理器）、`netify-sink-log`（本地文件日志导出）、`netify-sink-socket`（UNIX / TCP Socket 导出）、`netify-sink-http`（HTTP 上传）。
  - **专有插件（通常需 `netify-plm` 商业或整合商授权）**：`netify-proc-aggregator`、`netify-proc-dev-discovery`、`netify-proc-flow-actions`、`netify-proc-intel`、`netify-proc-lua`、`netify-sink-mqtt`、`netify-sink-sqlite`、`netify-sink-ubus`。
- **模块机制**：
  - **构建期公钥复用**：依次检查 `files/etc/apk/keys/`、`/home/build/immortalwrt/keys/`、`/etc/apk/keys/` 是否已有 `netify-6a0f68af.rsa.pub`（或 `*netify*` 公钥），存在则直接复用跳过下载，缺失时才从 Netify 官方下载并写入 `files/etc/apk/keys/`。
  - **首启不覆盖检查（`files/etc/uci-defaults/98-netify-feed.sh`）**：在刷机首次启动（`sysupgrade` 配置还原之后）执行——检查路由器 `/etc/apk/keys/` 是否已有 Netify 公钥，有则复用；扫描 `/etc/apk/repositories` 与 `/etc/apk/repositories.d/*.list` 是否已存在 Netify v5 源，有则复用不重复写入，缺失时才安全追加 `https://download.netify.ai/5/openwrt/25.12/x86/packages.adb` 到 `/etc/apk/repositories.d/customfeeds.list`。

- **完整配置教程**（依据 [Netify Agent v5 官方文档](https://www.netify.ai/documentation/agent/v5/) 与官方 JSON Schema 整理；v5 默认禁用全部插件且安装后不会自动运行，刷机后按以下步骤配置）：

  1. **核对主程序、插件 ABI 与运行状态**
     ```sh
     netifyd -V
     netifyd -s
     ```
     - `netifyd -V`：确认所有已加载插件都有明确版本号，不得出现 `?.?.?`（否则说明插件与 `netifyd` 主程序 ABI 不匹配）。
     - `netifyd -s`：检查守护进程运行状态、`persistent state path`（`/etc/netifyd`）、`volatile state path`（`/var/run/netifyd`）以及监听网卡与规则统计。

  2. **配置抓包网卡（`/etc/netifyd/interfaces.d/`）**
     配置文件必须以两位数字前缀（`00`–`99`）+ `-` 开头、`.conf` 结尾（如 `10-lan.conf`、`20-wan.conf`），数字越小优先级越高。节名格式为 `[capture-interface-<网卡名>]`，驱动支持 `pcap`、`tpv3`（Linux 下高吞吐官方首选零拷贝环形缓冲）与 `nfqueue`：
     ```ini
     # /etc/netifyd/interfaces.d/10-lan.conf（推荐 tpv3 或调试/低负载用 pcap）
     [capture-interface-br-lan]
     capture_type = pcap
     role = lan

     # 可选：若需同时监控 WAN，可在 20-wan.conf 中设置 role = wan（按实际口名调整）
     # 官方说明：网关模式下若同时监听 lan 与 wan，Linux 会结合 conntrack 在 WAN NAT 流上标记 ip_nat = true
     [capture-interface-eth1]
     capture_type = pcap
     role = wan
     ```
     修改 `interfaces.d/*.conf` 后支持热加载（`/etc/init.d/netifyd reload`）；若内网使用非 RFC 1918 网段，可附加 `address[0] = <CIDR>` 标识本地网段。

  3. **启用所需插件加载器（`/etc/netifyd/plugins.d/`）**
     官方文档说明全部插件默认禁用（`enable = no`），可使用命令行切换（也可直接修改对应 `.conf` 文件中的 `enable = yes` 并保留原路径变量 `${path_plugin_libdir}` 与 `${path_state_persistent}`）：
     ```sh
     netifyd --enable-plugin proc-core
     netifyd --enable-plugin sink-log
     # 仅当确实配置了 netify-sink-socket.json 时再启用：
     # netifyd --enable-plugin sink-socket
     ```
     启用后示例（`/etc/netifyd/plugins.d/10-netify-sink-log.conf`）：
     ```ini
     [sink-log]
     enable = yes
     plugin_library = ${path_plugin_libdir}/libnetify-sink-log.so.0.0.0
     conf_filename = ${path_state_persistent}/netify-sink-log.json
     ```

  4. **配置核心处理器流分发（`/etc/netifyd/netify-proc-core.json`）**
     依据官方 Schema `netify-config-proc-core.json`：`"sinks"` 下一级键名（如 `sink-log`）必须与 `/etc/netifyd/plugins.d/` 中对应的 `[段名]` 完全一致，二级键名（如 `flows` 或 `default`）必须与目标 Sink 配置的 `"channels"` 键名完全一致（否则 `netifyd` 会拒绝启动）；`types` 允许值为 `stream-flows`、`stream-stats`、`legacy-http`、`legacy-socket`。
     OpenWrt 25.12 安装包自带的默认文件已预置处于禁用状态的 `sink-http`、`sink-socket`、`sink-mqtt`，需在 `"sinks"` 下补充 `"sink-log"`：
     ```json
     {
         "format": "json",
         "compressor": "none",
         "sinks": {
             "sink-log": {
                 "flows": {
                     "enable": true,
                     "types": [ "stream-flows" ],
                     "format": "json",
                     "compressor": "none"
                 }
             },
             "sink-http": {
                 "legacy": {
                     "enable": false,
                     "types": [ "legacy-http" ],
                     "format": "json",
                     "compressor": "gz"
                 }
             },
             "sink-socket": {
                 "default": {
                     "enable": false,
                     "types": [ "legacy-socket" ]
                 },
                 "websocket": {
                     "enable": false,
                     "types": [ "stream-flows", "stream-stats" ]
                 }
             },
             "sink-mqtt": {
                 "flows": {
                     "enable": false,
                     "types": [ "stream-flows" ]
                 },
                 "stats": {
                     "enable": false,
                     "types": [ "stream-stats" ]
                 }
             }
         }
     }
     ```

  5. **配置日志导出（`/etc/netifyd/netify-sink-log.json`）与可选 Socket（`/etc/netifyd/netify-sink-socket.json`）**
     依据官方 Schema `netify-config-sink-log.json`：`overwrite` 默认 `false`、`log_path` 默认 `/tmp`；`"channels"` 下每个通道均要求设置 `log_name`（输出文件名前缀），通道名必须与 `netify-proc-core.json` 中 `"sink-log"` 下的一致。为避免写入 `/tmp` 占用内存，请先创建持久化目录 `/srv/logs/netify`，并配置通道 `"flows"`（`log_name` 设为 `"netify-flows-"` 以配合下文日志轮转脚本）：
     ```json
     {
         "overwrite": false,
         "log_path": "/srv/logs/netify",
         "channels": {
             "flows": {
                 "enable": true,
                 "overwrite": false,
                 "log_path": "/srv/logs/netify",
                 "log_name": "netify-flows-"
             }
         }
     }
     ```
     若需同时启用 `netify-sink-socket`，依据官方 Schema `netify-config-sink-socket.json` 必须为每个启用通道指定 `bind_address`（支持 `unix://`、`tcp://`、`udp://`、`ws://`、`wss://`，且 Unix Socket 勿与 Agent API 默认路径 `/var/run/netifyd/netifyd.sock` 冲突）。OpenWrt 25.12 默认 `netify-sink-socket.json` 已预置 `"default"`（`"unix://${path_state_volatile}/netify-sink.sock"`）及禁用的 `"example-tcp"` / `"example-ws"` / `"example-wss"`；若要在 `netify-proc-core.json` 中启用 `"sink-socket"` 的通道（如 `"default"` 或 `"websocket"`），务必保证通道名在两个文件中一一对应。

  6. **启动服务、排查与配置 30 天 / 1GB 双上限自动清理**
     ```sh
     mkdir -p /srv/logs/netify
     /etc/init.d/netifyd enable
     /etc/init.d/netifyd restart
     /etc/init.d/netifyd status
     netifyd -s
     ```
     若未见日志输出或进程反复重启，按官方 OpenWrt 排障步骤检查系统日志或前台调试（注意 `Ctrl+C` 退出前台模式后再用 init 脚本启动）：
     ```sh
     logread | grep netifyd
     /etc/init.d/netifyd stop && netifyd -d -vvv
     ```
     `netify-sink-log` 本身不限制总磁盘体积。固件已预置 [files/usr/bin/netify-log-rotate.sh](files/usr/bin/netify-log-rotate.sh)（与 [files/usr/bin/dnsmasq-log-rotate.sh](files/usr/bin/dnsmasq-log-rotate.sh)），均以脚本顶部可调参数 `KEEP_DAYS=30` 与 `MAX_SIZE_MB=1024`（1GB）**两者先到为准**；`stream-flows` 遥测 JSON 官方格式包含顶层 `"internal"` 布尔字段，但若设备实际生成的分片文件名或 JSON 缩进与默认规则不同，请按实际情况微调脚本顶部的 `SRC_REGEX` 与 `FILTER_REGEX`。在 `/etc/crontabs/root` 添加定时任务并启用 `cron`：
     ```sh
     */15 * * * * /usr/bin/netify-log-rotate.sh
     */15 * * * * /usr/bin/dnsmasq-log-rotate.sh
     ```
     ```sh
     /etc/init.d/cron enable && /etc/init.d/cron restart
     ```
     刷机后如需在线增装或升级其它 Netify 5 插件，直接执行 `apk update && apk add <插件包名>` 或 `apk upgrade` 即可。

#### 5. AppFlow（`shell/appflow.sh`）

- **上游仓库**：https://github.com/VolanticSystems/luci-app-appflow
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES luci-app-appflow luci-app-appflow-icons ucode-mod-socket"
  ```
- **模块机制**：
  - 从 GitHub Releases `latest` 解析并下载 `luci-app-appflow` 主程序与 `luci-app-appflow-icons` 图标包，通过 `apk adbdump` 校验包名并按 `<name>-<version>.apk` 规范注入 `/home/build/immortalwrt/packages/`；
  - 自动探测可选中文语言包 `luci-i18n-appflow-zh-cn-*.apk`：上游 Release 未提供时，使用源仓库 `po/zh_Hans/appflow.po` 本地编译 `.lmo` 并打包为 `luci-i18n-appflow-zh-cn`，再由 `x86-64/build.sh` 追加到 `PACKAGES`；
  - 依赖包 `ucode-mod-socket` 由 `CUSTOM_PACKAGES` 随包安装；`netifyd` 与插件来自本项目的 Netify Agent v5 模块。
- **配置与使用**：
  - 依赖 `luci-base`、`netifyd`、`ucode-mod-fs`、`ucode-mod-socket`、`ucode-mod-ubus`、`ucode-mod-uci`、`ucode-mod-uloop`；
  - 本项目使用 Netify v5 时默认未启用插件，需按上文 Netify Agent v5 章节启用 `proc-core` 与 `sink-socket`，并在 `/etc/netifyd/netify-proc-core.json` 中开启 `sinks.sink-socket.default.enable`；
  - 刷机后在 LuCI 菜单 **AppFlow** 中查看实时应用与设备流量；`/etc/init.d/appflowd` 会随镜像构建自动启用。

#### 6. QoSmate（`shell/qosmate.sh`）

- **上游仓库**：https://github.com/hudra0/qosmate
- **官方签名 feed**：https://hudra0.github.io/qosmate/25.12/
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES qosmate luci-app-qosmate luci-i18n-qosmate-zh-cn"
  ```
- **模块机制**：
  - 下载官方 feed 的签名索引 `25.12/packages.adb` 与验签公钥 `qosmate.pem`；
  - 从签名索引解析 `qosmate`、`luci-app-qosmate` 的实际版本，下载对应 APK 并通过 `apk adbdump` 校验包名与版本后注入 `/home/build/immortalwrt/packages/`；
  - 从 `hudra0/luci-app-qosmate` 对应版本标签下载 `po/zh_Hans/qosmate.po`，本地编译 `qosmate.zh-cn.lmo` 并打包为 `luci-i18n-qosmate-zh-cn`；
  - 将 `qosmate.pem` 写入 `files/etc/apk/keys/qosmate.pem` 与构建期 `/home/build/immortalwrt/keys/qosmate.pem`。
- **依赖与使用**：
  - 依赖 `firewall4`、`kmod-sched`、`ip-full`、`kmod-veth`、`tc-full`、`kmod-netem`、`kmod-sched-ctinfo`、`kmod-ifb`、`kmod-sched-cake`、`kmod-sched-red`、`coreutils-sleep`、`luci-lib-jsonc`、`lua`、`jq`，由包依赖从 ImmortalWrt 官方源自动补齐；
  - 默认安装后限速未开启，刷机后在 LuCI **Network -> QoSmate** 设置 WAN 接口、上下行速率并启动，或通过 UCI 配置后执行 `/etc/init.d/qosmate activate`；
  - 不要同时启用 SQM、Qosify 等其他 QoS 方案，避免 `tc` 根队列互相覆盖。

---

### 二、跟踪上游最新二进制重打包的模块

#### 7. Cloudflared（`shell/cloudflared.sh`）

- **上游仓库**：https://github.com/cloudflare/cloudflared （配合 ImmortalWrt 25.12 官方骨架与 `luci-app-cloudflared`）
- **构建配置**（`shell/apk-custom-packages.sh`，默认注释）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES ca-bundle cloudflared luci-app-cloudflared luci-i18n-cloudflared-zh-cn"
  ```
- **模块机制**：从 ImmortalWrt 25.12 源提取官方 `cloudflared` APK 骨架（保留 `init.d` 服务、默认配置与安装脚本），替换为 GitHub Releases 最新 `cloudflared-linux-amd64` 静态二进制并校验 ELF 头后，使用 `apk mkpkg` 重打包为 `cloudflared-<upstream_ver>-r99.apk`。
- **配置与使用**：在 LuCI **服务 -> Cloudflare Tunnel**（或 `/etc/config/cloudflared`、`/etc/cloudflared/config.yml`）中配置 Tunnel Token 或本地 Ingress 规则并启用服务。

#### 8. DDNS-GO（`shell/ddns-go.sh`）

- **上游仓库**：https://github.com/jeessy2/ddns-go （配合 ImmortalWrt 25.12 官方骨架与 `luci-app-ddns-go`）
- **构建配置**（`shell/apk-custom-packages.sh`，默认注释）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES ca-bundle ddns-go luci-app-ddns-go luci-i18n-ddns-go-zh-cn"
  ```
- **模块机制**：从 ImmortalWrt 25.12 源提取官方 `ddns-go` APK 骨架，替换为 GitHub Releases 最新 `linux_x86_64` 二进制并校验 ELF 头后，使用 `apk mkpkg` 重打包为 `ddns-go-<upstream_ver>-r99.apk`。
- **配置与使用**：在 LuCI **服务** 中启用 DDNS-GO（UCI 配置位于 `/etc/config/ddns-go`，默认以 `ddns-go` 用户读取 `/etc/ddns-go/config.yaml` 并监听 `[::]:9876`）；启用后在浏览器访问 `http://路由IP:9876` 配置 DNS 服务商与域名同步规则。

#### 9. Tailscale（`shell/tailscale.sh`）

- **上游来源**：https://pkgs.tailscale.com/stable/ （纯静态 `tailscale_<ver>_amd64.tgz`），配套 ImmortalWrt 25.12 官方 `tailscale` APK 骨架与 https://github.com/Tokisaki-Galaxy/luci-app-tailscale-community 最新 Releases 的 LuCI 应用及中文语言包
- **构建配置**（`x86-64/build.sh`，默认启用，不需要在 `shell/apk-custom-packages.sh` 中重复添加）：
  ```bash
  PACKAGES="$PACKAGES luci-app-tailscale-community luci-i18n-tailscale-community-zh-cn tailscale"
  ```
- **模块机制**：
  - 从当前 ImmortalWrt 25.12 源提取官方 `tailscale` APK 骨架（保留 `init.d` 服务、`/etc/config/tailscale`、`/etc/tailscale/` conffiles、官方自带的 `/lib/upgrade/keep.d/tailscale` 与安装脚本），用 `pkgs.tailscale.com/stable` 最新静态包替换 `/usr/sbin/tailscaled` 与 `/usr/sbin/tailscale`；上游静态包的 `tailscaled` 不带 CLI，因此两个二进制都要安装。构建期 `strip` 后使用 `apk mkpkg` 重打包为 `tailscale-<upstream_ver>-r99.apk`；
  - 从 `Tokisaki-Galaxy/luci-app-tailscale-community` 最新 Release 下载 `luci-app-tailscale-community` 与 `luci-i18n-tailscale-community-zh-cn` APK，通过 `apk adbdump` 校验包名后按 `<name>-<version>.apk` 规范注入本地包目录。
- **为什么不用 feed 自带版本**：ImmortalWrt 25.12.2 的 `tailscale` 为 `1.104.1-r1`，OpenWrt 25.12.2 为 `1.104.6-r1`，而该模块始终跟随上游 stable（如 `1.106.6`）；LuCI 应用与中文语言包同样固定跟随上游 `luci-app-tailscale-community` 最新 Release。
- **配置与使用**：在 LuCI **服务 -> Tailscale**（或 `/etc/config/tailscale`）中登录并启用；建议把 Hostname 固定为 `immortalwrt`。
- **刷机保留**：官方 `tailscale` 包自带 `/lib/upgrade/keep.d/tailscale`（内容为 `/etc/tailscale/`），重打包时会原样保留，仓库不再额外维护同名 keep.d 文件；保留配置刷机即可让节点身份与 prefs（含 `--hostname`）不丢失，不要执行 `sysupgrade -n`。
- **体积说明**：上游静态二进制未裁剪，安装后约 76MB；模块会在构建期用 `strip -s` 压到约 54MB（生成的 `.apk` 约 20MB）。若宿主机无 `strip` 会自动回退为原始二进制。

---

## 固件下载与完整性校验

- **最新固件镜像**：[immortalwrt-x86-64-generic-ext4-combined-efi.img.gz](https://github.com/eallion/openwrt/releases/latest/download/immortalwrt-x86-64-generic-ext4-combined-efi.img.gz)
- **SHA-256 校验文件**：[immortalwrt-x86-64-generic-ext4-combined-efi.img.gz.sha256](https://github.com/eallion/openwrt/releases/latest/download/immortalwrt-x86-64-generic-ext4-combined-efi.img.gz.sha256)

将镜像与 `.sha256` 文件放在同一目录下执行校验（输出 `OK` 后再刷机）：

```bash
sha256sum -c immortalwrt-x86-64-generic-ext4-combined-efi.img.gz.sha256 --ignore-missing
```

或根据 Release 页面发布的 SHA-256 摘要手动校验：

```bash
echo "<Release页提供的SHA256值> *immortalwrt-x86-64-generic-ext4-combined-efi.img.gz" | shasum -a 256 --check
```

---

## 软件源镜像与上游参考

### ImmortalWrt 25.12.2 软件包查询（x86_64）

- 官方源：https://downloads.immortalwrt.org/releases/25.12.2/packages/x86_64/luci/
- 教育网镜像：https://mirrors.cernet.edu.cn/immortalwrt/releases/25.12.2/packages/x86_64/luci/
- 上海交大镜像：https://mirrors.sjtug.sjtu.edu.cn/immortalwrt/releases/25.12.2/packages/x86_64/luci/
- 南京大学镜像：https://mirror.nju.edu.cn/immortalwrt/releases/25.12.2/packages/x86_64/luci/
- CERNET 镜像帮助：https://help.mirrors.cernet.edu.cn/immortalwrt/

### 上游项目

- https://github.com/openwrt/openwrt
- https://github.com/coolsnowwolf/lede
- https://github.com/immortalwrt/immortalwrt
- https://github.com/fw876/helloworld
- https://github.com/immortalwrt/homeproxy
- https://github.com/wukongdaily/AutoBuildImmortalWrt
