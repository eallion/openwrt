#!/usr/bin/env python3
"""根据实际构建产物生成 release note（Markdown）与邮件通知（HTML）。"""

import html
import json
import os
import re
from pathlib import Path
from string import Template
from urllib.parse import quote

ROOT = Path(__file__).resolve().parent.parent
IMAGE_NAME = "immortalwrt-x86-64-generic-ext4-combined-efi.img.gz"
DEFAULT_MANIFEST = ROOT / "bin/targets/x86/64/immortalwrt-x86-64-generic.manifest"
MODULES_FILE = Path(__file__).with_name("release-modules.tsv")


def env(name: str, default: str = "") -> str:
    return os.environ.get(name, default).strip()


def md_cell(value: str) -> str:
    return " ".join(value.split()).replace("|", "\\|")


def read_installed_packages(manifest_path: Path) -> set[str]:
    installed: set[str] = set()
    for line in manifest_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        installed.add(line.split(" - ", 1)[0].strip())
    return installed


def enabled_modules(manifest_path: Path) -> list[tuple[str, str]]:
    installed = read_installed_packages(manifest_path)
    modules: list[tuple[str, str]] = []
    for raw in MODULES_FILE.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) < 3:
            continue
        package, name, description = (part.strip() for part in parts[:3])
        if package in installed:
            modules.append((name, description))
    return modules


def detect_default_lan_ip() -> str:
    script = ROOT / "files/etc/uci-defaults/99-custom.sh"
    if script.exists():
        match = re.search(
            r"network\.lan\.ipaddr=['\"]([^'\"]+)['\"]",
            script.read_text(encoding="utf-8"),
        )
        if match:
            return match.group(1)
    return "192.168.0.1"


def detect_base_version(manifest_path: Path) -> str:
    image = env("IMAGEBUILDER_IMAGE")
    match = re.search(r"-openwrt-([0-9.]+)$", image)
    immortalwrt_version = match.group(1) if match else "25.12"
    linux_version = "6.12"
    profiles = manifest_path.with_name("profiles.json")
    if profiles.exists():
        try:
            kernel = json.loads(profiles.read_text(encoding="utf-8"))["linux_kernel"]["version"]
            linux_version = ".".join(kernel.split(".")[:2])
        except (KeyError, TypeError, ValueError, json.JSONDecodeError):
            pass
    return f"ImmortalWrt {immortalwrt_version} / Linux {linux_version}"


def trigger_label() -> str:
    event = env("EVENT_NAME")
    labels = {
        "schedule": "定时检查",
        "workflow_dispatch": "手动触发",
        "repository_dispatch": "Webhook 触发",
        "push": "推送触发",
    }
    label = labels.get(event, event or "未知")
    if event == "repository_dispatch":
        message = " ".join(env("WEBHOOK_MESSAGE").split())
        if message:
            label = f"{label}（{message}）"
    return label


def commit_info(sha: str, message: str, repository: str, fallback_url: str) -> dict[str, str]:
    sha = sha.strip()
    message = " ".join(message.split()) or "无提交信息"
    return {
        "sha": sha,
        "short": sha[:7] if sha else "未知",
        "url": f"https://github.com/{repository}/commit/{sha}" if sha else fallback_url,
        "message": message,
    }


def render_release_markdown(values: dict[str, str]) -> str:
    template = Template(
        """# ImmortalWrt 25.12 x86-64

本次为**$trigger_md**构建，建议使用最新版本。

## 下载

| 文件 | 大小 | 链接 |
| --- | --- | --- |
| 固件镜像 | $size_mb MB | [$image_name]($asset_url) |
| 校验文件 | $checksum_size B | [$image_name.sha256]($sha_url) |

- **平台**：x86-64 / ext4 / EFI
- **默认 LAN IP**：`$default_ip`
- **Release 页面**：[$release_tag]($release_url)

## 构建信息

| 项目 | 内容 |
| --- | --- |
| 版本 | `$release_tag` |
| 基础版本 | $base_version |
| 构建时间 | $build_date |
| 触发方式 | $trigger_md |
| SHA-256 | `$sha256` |

## 上游版本

| 仓库 | 分支 | 提交 | 提交信息 |
| --- | --- | --- | --- |
| immortalwrt/immortalwrt | `openwrt-25.12` | [$imm_short]($imm_url) | $imm_msg_md |
| immortalwrt/homeproxy | `master` | [$homeproxy_short]($homeproxy_url) | $homeproxy_msg_md |

## 已启用模块

$modules_md

## 校验

```bash
wget $asset_url
echo "$sha256 *$image_name" | sha256sum -c -
```

输出 `OK` 即校验通过。

更多固件见 [downloads.immortalwrt.org](https://downloads.immortalwrt.org/)。

<!-- build-state immortalwrt=$immortalwrt_state homeproxy=$homeproxy_state -->
"""
    )
    return template.substitute(values)


def render_email_html(values: dict[str, str]) -> str:
    template = Template(
        """<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>ImmortalWrt 25.12 x86-64 构建成功</title>
</head>
<body style="margin:0;padding:0;background-color:#f3f5f7;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI','PingFang SC','Microsoft YaHei',Arial,sans-serif;color:#1f2937;">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background-color:#f3f5f7;">
    <tr>
      <td align="center" style="padding:24px 12px;">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:680px;background-color:#ffffff;border:1px solid #e5e7eb;border-radius:10px;overflow:hidden;">
          <tr>
            <td style="padding:26px 28px 22px;background-color:#111827;color:#ffffff;">
              <div style="font-size:13px;letter-spacing:1px;color:#9ca3af;margin-bottom:8px;">IMMORTALWRT BUILD NOTIFICATION</div>
              <h1 style="margin:0;font-size:24px;line-height:1.35;font-weight:600;color:#ffffff;">ImmortalWrt 25.12 x86-64 构建成功</h1>
              <div style="margin-top:12px;font-size:14px;color:#d1d5db;">版本 <span style="font-family:Consolas,Monaco,monospace;color:#ffffff;">$release_tag_html</span> · $trigger_html</div>
            </td>
          </tr>

          <tr>
            <td style="padding:24px 28px 8px;">
              <p style="margin:0 0 18px;font-size:15px;line-height:1.7;color:#374151;">固件已完成构建，建议使用最新版本。刷机前请核对 SHA-256。</p>

              <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border:1px solid #e5e7eb;border-radius:8px;overflow:hidden;">
                <tr>
                  <td style="padding:14px 16px;background-color:#f9fafb;border-bottom:1px solid #e5e7eb;font-size:13px;color:#6b7280;width:34%;">下载镜像</td>
                  <td style="padding:14px 16px;border-bottom:1px solid #e5e7eb;font-size:14px;line-height:1.6;">
                    <a href="$asset_url_html" style="color:#2563eb;text-decoration:none;word-break:break-all;">$image_name_html</a>
                    <span style="color:#6b7280;">（$size_mb MB）</span>
                  </td>
                </tr>
                <tr>
                  <td style="padding:14px 16px;background-color:#f9fafb;border-bottom:1px solid #e5e7eb;font-size:13px;color:#6b7280;width:34%;">SHA-256</td>
                  <td style="padding:14px 16px;border-bottom:1px solid #e5e7eb;font-family:Consolas,Monaco,monospace;font-size:12px;line-height:1.6;word-break:break-all;color:#111827;">$sha256_html</td>
                </tr>
                <tr>
                  <td style="padding:14px 16px;background-color:#f9fafb;border-bottom:1px solid #e5e7eb;font-size:13px;color:#6b7280;">平台</td>
                  <td style="padding:14px 16px;border-bottom:1px solid #e5e7eb;font-size:14px;">x86-64 / ext4 / EFI</td>
                </tr>
                <tr>
                  <td style="padding:14px 16px;background-color:#f9fafb;border-bottom:1px solid #e5e7eb;font-size:13px;color:#6b7280;">基础版本</td>
                  <td style="padding:14px 16px;border-bottom:1px solid #e5e7eb;font-size:14px;">$base_version_html</td>
                </tr>
                <tr>
                  <td style="padding:14px 16px;background-color:#f9fafb;border-bottom:1px solid #e5e7eb;font-size:13px;color:#6b7280;">构建时间</td>
                  <td style="padding:14px 16px;border-bottom:1px solid #e5e7eb;font-size:14px;">$build_date_html</td>
                </tr>
                <tr>
                  <td style="padding:14px 16px;background-color:#f9fafb;font-size:13px;color:#6b7280;">默认 LAN IP</td>
                  <td style="padding:14px 16px;font-size:14px;"><span style="font-family:Consolas,Monaco,monospace;">$default_ip_html</span></td>
                </tr>
              </table>

              <table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:20px 0 6px;">
                <tr>
                  <td style="padding-right:10px;">
                    <a href="$asset_url_html" style="display:inline-block;padding:10px 18px;background-color:#2563eb;color:#ffffff;text-decoration:none;border-radius:6px;font-size:14px;font-weight:600;">下载固件</a>
                  </td>
                  <td>
                    <a href="$release_url_html" style="display:inline-block;padding:10px 18px;background-color:#ffffff;color:#2563eb;text-decoration:none;border:1px solid #bfdbfe;border-radius:6px;font-size:14px;font-weight:600;">查看 Release</a>
                  </td>
                </tr>
              </table>

              <h2 style="margin:24px 0 12px;font-size:16px;font-weight:600;color:#111827;">上游版本</h2>
              <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="font-size:14px;">
                <tr>
                  <td style="padding:8px 0;border-bottom:1px solid #f0f0f0;width:44%;color:#4b5563;">ImmortalWrt <span style="font-family:Consolas,Monaco,monospace;font-size:12px;">openwrt-25.12</span></td>
                  <td style="padding:8px 0;border-bottom:1px solid #f0f0f0;"><a href="$imm_url_html" style="font-family:Consolas,Monaco,monospace;color:#2563eb;text-decoration:none;">$imm_short_html</a> <span style="color:#6b7280;">$imm_msg_html</span></td>
                </tr>
                <tr>
                  <td style="padding:8px 0;border-bottom:1px solid #f0f0f0;color:#4b5563;">HomeProxy <span style="font-family:Consolas,Monaco,monospace;font-size:12px;">master</span></td>
                  <td style="padding:8px 0;border-bottom:1px solid #f0f0f0;"><a href="$homeproxy_url_html" style="font-family:Consolas,Monaco,monospace;color:#2563eb;text-decoration:none;">$homeproxy_short_html</a> <span style="color:#6b7280;">$homeproxy_msg_html</span></td>
                </tr>
              </table>

              <h2 style="margin:24px 0 12px;font-size:16px;font-weight:600;color:#111827;">已启用模块</h2>
              $modules_html

              <h2 style="margin:24px 0 12px;font-size:16px;font-weight:600;color:#111827;">校验</h2>
              <pre style="margin:0;padding:14px 16px;background-color:#111827;color:#e5e7eb;border-radius:8px;font-family:Consolas,Monaco,monospace;font-size:12px;line-height:1.65;white-space:pre-wrap;word-break:break-all;">wget $asset_url_html
echo "$sha256_html *$image_name_html" | sha256sum -c -</pre>
              <p style="margin:10px 0 0;font-size:13px;color:#6b7280;">输出 <code style="font-family:Consolas,Monaco,monospace;color:#111827;">OK</code> 即校验通过。</p>
            </td>
          </tr>

          <tr>
            <td style="padding:18px 28px 24px;">
              <div style="border-top:1px solid #e5e7eb;padding-top:14px;font-size:12px;line-height:1.7;color:#9ca3af;">
                更多固件见 <a href="https://downloads.immortalwrt.org/" style="color:#6b7280;text-decoration:underline;">downloads.immortalwrt.org</a>
              </div>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>
"""
    )
    return template.substitute(values)


def main() -> None:
    release_tag = env("RELEASE_TAG")
    sha256 = env("IMAGE_SHA256")
    size_mb = env("IMAGE_SIZE_MB")
    checksum_size = env("CHECKSUM_SIZE", "0")
    build_date = env("BUILD_DATE")
    repository = env("GITHUB_REPOSITORY")
    if not all([release_tag, sha256, size_mb, build_date, repository]):
        raise SystemExit("缺少生成发布信息所需的环境变量")

    manifest_path = Path(env("MANIFEST_PATH") or DEFAULT_MANIFEST)
    if not manifest_path.exists():
        raise SystemExit(f"找不到构建产物 manifest：{manifest_path}")
    output_dir = Path(env("OUTPUT_DIR", "."))
    output_dir.mkdir(parents=True, exist_ok=True)

    base_url = f"https://github.com/{repository}"
    release_url = f"{base_url}/releases/tag/{release_tag}"
    asset_url = f"{base_url}/releases/download/{release_tag}/{IMAGE_NAME}"
    sha_url = f"{asset_url}.sha256"

    immortalwrt_sha = env("IMMORTALWRT_SHA")
    homeproxy_sha = env("HOMEPROXY_SHA")
    immortalwrt = commit_info(
        immortalwrt_sha,
        env("IMMORTALWRT_MSG"),
        "immortalwrt/immortalwrt",
        f"{base_url}/releases/tag/{release_tag}",
    )
    homeproxy = commit_info(
        homeproxy_sha,
        env("HOMEPROXY_MSG"),
        "immortalwrt/homeproxy",
        f"{base_url}/releases/tag/{release_tag}",
    )
    modules = enabled_modules(manifest_path)
    trigger = trigger_label()
    default_ip = detect_default_lan_ip()
    base_version = detect_base_version(manifest_path)

    if modules:
        modules_md = "| 模块 | 说明 |\n| --- | --- |\n" + "\n".join(
            f"| {md_cell(name)} | {md_cell(description)} |" for name, description in modules
        )
        module_rows = []
        for index, (name, description) in enumerate(modules):
            border = "" if index == len(modules) - 1 else "border-bottom:1px solid #e5e7eb;"
            module_rows.append(
                "                <tr>\n"
                f'                  <td style="padding:11px 14px;background-color:#f9fafb;{border}width:38%;font-weight:600;">{html.escape(name)}</td>\n'
                f'                  <td style="padding:11px 14px;{border}color:#4b5563;">{html.escape(description)}</td>\n'
                "                </tr>"
            )
        modules_html = (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
            'style="border:1px solid #e5e7eb;border-radius:8px;overflow:hidden;font-size:14px;">\n'
            + "\n".join(module_rows)
            + "\n              </table>"
        )
    else:
        modules_md = "未启用附加模块。"
        modules_html = '<p style="margin:0;font-size:14px;color:#6b7280;">未启用附加模块。</p>'

    values = {
        "release_tag": md_cell(release_tag),
        "release_tag_html": html.escape(release_tag),
        "sha256": sha256,
        "sha256_html": html.escape(sha256),
        "size_mb": size_mb,
        "checksum_size": checksum_size,
        "build_date": md_cell(build_date),
        "build_date_html": html.escape(build_date),
        "base_version": md_cell(base_version),
        "base_version_html": html.escape(base_version),
        "trigger_md": md_cell(trigger),
        "trigger_html": html.escape(trigger),
        "default_ip": md_cell(default_ip),
        "default_ip_html": html.escape(default_ip),
        "image_name": IMAGE_NAME,
        "image_name_html": html.escape(IMAGE_NAME),
        "asset_url": quote(asset_url, safe=":/"),
        "asset_url_html": html.escape(quote(asset_url, safe=":/"), quote=True),
        "sha_url": quote(sha_url, safe=":/"),
        "release_url": quote(release_url, safe=":/"),
        "release_url_html": html.escape(quote(release_url, safe=":/"), quote=True),
        "immortalwrt_state": immortalwrt["sha"],
        "homeproxy_state": homeproxy["sha"],
        "imm_short": immortalwrt["short"],
        "imm_short_html": html.escape(immortalwrt["short"]),
        "imm_url": quote(immortalwrt["url"], safe=":/"),
        "imm_url_html": html.escape(quote(immortalwrt["url"], safe=":/"), quote=True),
        "imm_msg_md": md_cell(immortalwrt["message"]),
        "imm_msg_html": html.escape(immortalwrt["message"]),
        "homeproxy_short": homeproxy["short"],
        "homeproxy_short_html": html.escape(homeproxy["short"]),
        "homeproxy_url": quote(homeproxy["url"], safe=":/"),
        "homeproxy_url_html": html.escape(quote(homeproxy["url"], safe=":/"), quote=True),
        "homeproxy_msg_md": md_cell(homeproxy["message"]),
        "homeproxy_msg_html": html.escape(homeproxy["message"]),
        "modules_md": modules_md,
        "modules_html": modules_html,
    }

    (output_dir / "release.md").write_text(render_release_markdown(values), encoding="utf-8")
    (output_dir / "email.html").write_text(render_email_html(values), encoding="utf-8")
    print(f"已生成 {output_dir / 'release.md'} 与 {output_dir / 'email.html'}")
    print("已启用模块: " + ("、".join(name for name, _ in modules) if modules else "无"))


if __name__ == "__main__":
    main()
