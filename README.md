# OpenWrt(ImmortalWrt) ImageBuilder

Build ImmortalWrt quickly using `immortalwrt/imagebuilder` in GitHub Actions.

[![GitHub](https://img.shields.io/github/license/wukongdaily/AutoBuildImmortalWrt.svg?label=LICENSE&logo=github&logoColor=%20)](https://github.com/wukongdaily/AutoBuildImmortalWrt/blob/master/LICENSE) [![build-x86-64-immortalwrt-25.12](https://github.com/eallion/openwrt/actions/workflows/build-x86-64-25.12.yml/badge.svg?branch=wukongdaily%2FAutoBuildImmortalWrt)](https://github.com/eallion/openwrt/actions/workflows/build-x86-64-25.12.yml)

### 这是什么？

它是一个工作流，可快速构建带 Docker 且支持自定义固件大小的 ImmortalWrt。

> 1、支持自定义固件大小 默认 `4GB`  
> 2、支持预安装 `docker`（可选）  
> 3、默认 LAN 口 IP 为 `192.168.0.1`  
> 4、可以通过 `files/etc/uci-defaults/99-custom.sh` 配置和调整  
> 5、可以通过 `shell/apk-custom-packages.sh` 添加或删除第三方插件  
> 6、可以通过 `x86-64/build.sh` 添加删除插件  
> 7、`shell/cloudflared.sh` 独立模块按需重打包并安装 Cloudflared 最新版及 LuCI 中文 APK（默认保持注释）  
> 8、`shell/ddns-go.sh` 独立模块按需重打包并安装 DDNS-GO 最新版及 LuCI 中文 APK（默认保持注释）  
> 9、`shell/easytier.sh` 独立模块按需安装 EasyTier 核心及 APK 插件  
> 10、`shell/trafficctl.sh` 独立模块按需安装 TrafficCtl 套件全量 APK（trafficctl-full、trafficctl、trafficctl-telegram、luci-app-trafficctl 及中文语言包等）  
> 11、`shell/carbon.sh` 独立模块按需安装 Carbon 毛玻璃主题 APK 及验签公钥  
> 12、`shell/netify.sh` 独立模块按需安装 Netify Agent v5 套件 APK（含 `netify-proc-core`、`netify-sink-log`、`netify-sink-socket`），并检查复用或按需补齐验签公钥与自定义源  

### 独立模块配置与使用说明

所有独立模块均通过 [shell/apk-custom-packages.sh](shell/apk-custom-packages.sh) 的 `CUSTOM_PACKAGES` 开关控制，取消注释即启用、加 `#` 注释即禁用；[x86-64/build.sh](x86-64/build.sh) 会在构建时按包名关键字按需触发对应脚本，未启用时不会注入任何文件到固件中。各模块统一通过 [shell/module-common.sh](shell/module-common.sh) 处理 HTTP 下载与异常诊断，遇到 GitHub API 限流（HTTP 403/429）、镜像源回退、404/5xx 或网络超时等情况时，会在 GitHub Actions 中自动输出 `::warning` / `::error` 注解并标明原因。

#### 一、ImmortalWrt 25.12 官方源未收录（或仅旧版）的模块

##### 1. EasyTier（`shell/easytier.sh`）
- **上游仓库**：https://github.com/EasyTier/luci-app-easytier
- **触发关键字**：`luci-app-easytier`（当前默认启用）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES kmod-tun easytier luci-app-easytier luci-i18n-easytier-zh-cn"
  ```
- **模块机制**：自动从 GitHub Releases 拉取最新 `x86_64-SNAPSHOT.zip` APK 合辑，自动移除与完整版冲突的 `*noweb*` 包后注入 `/home/build/immortalwrt/packages/`。
- **配置与使用**：
  - 固件已预置核心程序 `easytier` 与中文界面，无需在 LuCI 中手动上传二进制。
  - 登录 LuCI 后进入 **VPN -> EasyTier**（对应 UCI 配置 `/etc/config/easytier`，核心原生配置目录 `/etc/easytier/`），配置网络名称、密钥与对等节点并保存应用即可；`init` 脚本会自动接管 `tun0` 及防火墙规则。

##### 2. TrafficCtl（`shell/trafficctl.sh`）
- **上游仓库**：https://github.com/YusDyr/luci-app-trafficctl
- **触发关键字**：`trafficctl`（当前默认注释）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES conntrack tc-full kmod-sched-core kmod-ifb iw hostapd-utils trafficctl-full trafficctl-telegram luci-app-trafficctl luci-i18n-trafficctl-zh-cn"
  ```
- **模块机制**：从 GitHub Releases `latest` 拉取全量 25.12 APK，并通过 `apk adbdump` 解析包内元数据按 `<name>-<version>.apk` 重命名注入构建目录；`v2.3.0+` 起 `luci-app-trafficctl` 依赖 `trafficctl-full`，若需限速整形与无线设备识别需保留 `tc-full`、`kmod-sched-core`、`kmod-ifb`、`iw`、`hostapd-utils` 等依赖。
- **配置与使用**：
  - 登录 LuCI 在界面中管理单设备流量统计、限速整形、封禁策略与 Telegram 通知（若启用 `trafficctl-telegram`）。
  - 可在路由器终端使用 `/usr/sbin/trafficctl` 查看统计：
    ```sh
    trafficctl summary          # 活跃设备总览
    trafficctl device           # 单设备连接与流量明细
    trafficctl totals           # 累计流量统计
    trafficctl bytes            # conntrack 字节计数
    trafficctl ifaces           # 接口计数与角色映射
    trafficctl ratelimit-stats  # nft 限速丢包统计
    trafficctl shape-stats      # 流量整形统计
    ```

##### 3. Carbon 主题（`shell/carbon.sh`）
- **上游仓库**：https://github.com/mrjoechen/luci-theme-carbon
- **触发关键字**：`luci-theme-carbon`（当前默认启用）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES luci-theme-carbon"
  ```
- **模块机制**：从 GitHub Releases `latest` 下载 `luci-theme-carbon` APK 与验签公钥 `carbon-apk.pem`，规范重命名 APK 并将公钥注入 `files/etc/apk/keys/carbon-apk.pem`。
- **配置与使用**：
  - 刷机后在 LuCI **系统 -> 系统 -> 语言和界面（Language and Style）** 中选择 **Carbon** 主题并保存应用。
  - 支持自定义仪表盘卡片、Simple/Pro 导航切换、侧边栏折叠（快捷键 `Ctrl` / `Cmd` + `\`）、深浅色模式及设备速率识别（默认配合 `nlbwmon` 或可选 `nftables` 采样）。

##### 4. Netify Agent v5（`shell/netify.sh`）
- **官方软件源**：https://download.netify.ai/5/openwrt/25.12/x86_64/ （ImmortalWrt 25.12 官方源仅包含旧版 `netifyd` 4.x，不含 v5 及插件体系）
- **触发关键字**：`netify`（当前默认启用）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES netifyd netify-proc-core netify-sink-log netify-sink-socket"
  ```
  脚本会下载仓库中的全量 `netify*.apk`（涵盖 `netify-plm`、`netify-proc-*`、`netify-sink-*`）供本地解析依赖；如需额外插件，直接在 `CUSTOM_PACKAGES` 追加包名即可。
- **模块机制**：
  - 构建阶段优先检查本地或构建容器内是否已存在 `netify-6a0f68af.rsa.pub` 公钥，有则复用，无则下载并注入 `files/etc/apk/keys/`。
  - 动态生成 `files/etc/uci-defaults/98-netify-feed.sh`，在固件首次启动（包括保留配置 `sysupgrade` 恢复之后）检查 `/etc/apk/keys/` 与 `/etc/apk/repositories`、`/etc/apk/repositories.d/*.list`：已有 key 或源则直接复用不重复写入；缺失时补齐并写入 `https://download.netify.ai/5/openwrt/25.12/x86_64/packages.adb` 到 `/etc/apk/repositories.d/customfeeds.list`。
- **配置与使用**（Netify v5 插件默认全部禁用，刷机后需按需启用）：
  ```sh
  # 1. 检查主程序与已加载插件 ABI 版本是否一致（不得出现 ?.?.?）
  netifyd -V

  # 2. 查看配置与插件目录
  ls -la /etc/config/netifyd /etc/netifyd/ /etc/netifyd/plugins.d/

  # 3. 启用核心处理器与日志接收插件（也可修改 /etc/netifyd/plugins.d/*.conf 中的 enable = yes）
  netifyd --enable-plugin netify-proc-core
  netifyd --enable-plugin netify-sink-log

  # 4. 配置流导出与持久化日志路径后启停服务：
  #    - /etc/netifyd/netify-proc-core.json: 在 sinks 中配置输出到 sink-log
  #    - /etc/netifyd/netify-sink-log.json: 将 log_path 设为持久化目录（如 /srv/logs/netify）
  /etc/init.d/netifyd enable
  /etc/init.d/netifyd restart
  netifyd -s
  ```
  - 刷机后如需在线增装或更新其它 Netify 5 插件，直接运行 `apk update && apk add <插件包名>` 即可。

#### 二、跟踪上游最新二进制重打包的模块

##### 5. Cloudflared（`shell/cloudflared.sh`）
- **上游仓库**：https://github.com/cloudflare/cloudflared （配合 ImmortalWrt 25.12 官方骨架与 `luci-app-cloudflared`）
- **触发关键字**：`cloudflared`（当前默认注释）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES ca-bundle cloudflared luci-app-cloudflared luci-i18n-cloudflared-zh-cn"
  ```
- **模块机制**：提取 ImmortalWrt 25.12 官方 `cloudflared` APK 骨架（保留 `init.d`、默认配置与安装脚本），替换为 GitHub Releases 最新 `cloudflared-linux-amd64` 静态二进制后重打包为 `cloudflared-<upstream_ver>-r99.apk`。
- **配置与使用**：在 LuCI **服务 -> Cloudflare Tunnel**（或 `/etc/config/cloudflared`、`/etc/cloudflared/config.yml`）中配置 Tunnel Token 或本地 Ingress 规则并启用服务。

##### 6. DDNS-GO（`shell/ddns-go.sh`）
- **上游仓库**：https://github.com/jeessy2/ddns-go （配合 ImmortalWrt 25.12 官方骨架与 `luci-app-ddns-go`）
- **触发关键字**：`ddns-go`（当前默认注释）
- **构建配置**（`shell/apk-custom-packages.sh`）：
  ```bash
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES ca-bundle ddns-go luci-app-ddns-go luci-i18n-ddns-go-zh-cn"
  ```
- **模块机制**：提取 ImmortalWrt 25.12 官方 `ddns-go` APK 骨架，替换为 GitHub Releases 最新 `linux_x86_64` 二进制后重打包为 `ddns-go-<upstream_ver>-r99.apk`。
- **配置与使用**：在 LuCI **服务** 中启用 DDNS-GO（UCI 配置 `/etc/config/ddns-go`，默认以 `ddns-go` 用户读取 `/etc/ddns-go/config.yaml` 并监听 `[::]:9876`）；启动后可通过 `http://路由IP:9876` 访问管理后台配置 DNS 服务商与域名解析。

### ImmortalWrt 软件仓库镜像

- https://help.mirrors.cernet.edu.cn/immortalwrt/

### 如何查询都有哪些插件？

- https://downloads.immortalwrt.org/releases/25.12.2/packages/x86_64/luci/
- https://mirrors.cernet.edu.cn/immortalwrt/releases/25.12.2/packages/x86_64/luci/
- https://mirrors.sjtug.sjtu.edu.cn/immortalwrt/releases/25.12.2/packages/x86_64/luci/
- https://mirror.nju.edu.cn/immortalwrt/releases/25.12.2/packages/x86_64/luci/

### Source

- https://github.com/openwrt/openwrt
- https://github.com/coolsnowwolf/lede
- https://github.com/immortalwrt/immortalwrt
- https://github.com/fw876/helloworld
- https://github.com/immortalwrt/homeproxy
- https://github.com/wukongdaily/AutoBuildImmortalWrt

### Download

- [Releases](https://github.com/eallion/openwrt/releases/latest/download/immortalwrt-x86-64-generic-ext4-combined-efi.img.gz)

This repo only keeps the latest 5 releases.

### Check sha256sums

Download the [`.sha256`](https://github.com/eallion/openwrt/releases/latest/download/immortalwrt-x86-64-generic-ext4-combined-efi.img.gz.sha256) file. Make sure the sha256sums file and img file in a same folder.

```bash
sha256sum -c immortalwrt-x86-64-generic-ext4-combined-efi.img.gz.sha256 --ignore-missing 
```

or find sha256sums on the release tag note, check it manual

```bash
echo "bf69a9ae42825a76c449699f393b8aa35216f3ffef428ae851d76ce4386bd3c3 *openwrt-x86-64-generic-ext4-combined-efi.img.gz" | shasum -a 256 --check
```

Make sure its `OK` before upload it.
