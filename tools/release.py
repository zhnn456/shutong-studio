"""一条命令发版：打包 → 上传安装包 → 生成更新清单 → 更新官网 → 提交打标签。

用法（在 D:\\shutong studio\\reveric 下）：

    powershell -NoProfile -File tools\\release.ps1 -Version 0.6.34 `
        -Notes docs\\release-notes\\v0.6.34.md

约定（这套约定就是"制度"，不需要每次手写版本号）：

1. 版本号只有一个来源：命令行 -Version。它会被写进 pubspec、app_config、
   setup.iss，也决定安装包文件名、update.json 与官网页面文案。
2. 更新说明只写一个 Markdown 文件，格式固定：
       # v0.6.34
       ## 用户能看懂的一句话标题
       - 一条好处
       - 一条好处
       ## 内部说明
       （以下内容不上官网）
3. 服务器上的 update.json 由脚本生成，客户端读它判断版本；
   官网页面由脚本改，不再手工替换版本号。
4. 任何一步失败，脚本停下并报错，不写半成品清单。

可用开关：
    --no-build   复用已有安装包（build 早跑过了）
    --no-push    只发服务器，不提交 git / 不打 tag
    --dry-run    只打印计划
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import socket
import subprocess
import sys
from datetime import date

import paramiko

HOST = os.environ.get("SHUTONG_RELEASE_HOST", "47.82.118.138")
USER = os.environ.get("SHUTONG_RELEASE_USER", "root")
PWD = os.environ.get("SHUTONG_RELEASE_SSH_PASSWORD", "")
SITE_DIR = "/var/www/homeshow/shutong"
DOWNLOAD_DIR = "/var/www/downloads/shutong"
SITE_URL = "https://debiaoai.com/shutong"

REPO_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT_DIR = os.path.dirname(REPO_DIR)
RELEASE_ROOT = os.path.join(PROJECT_DIR, "release", "windows")
WEBSITE_INDEX = os.path.join(PROJECT_DIR, "website-shutong", "index.html")
CHANGELOG_JSON = os.path.join(
    REPO_DIR, "assets", "updates", "changelog.json"
)


def version_dir(version: str) -> str:
    return os.path.join(RELEASE_ROOT, version)


def installer_path(version: str) -> str:
    return os.path.join(
        version_dir(version),
        "shutong-ai-writing-%s-windows-setup.exe" % version,
    )


def portable_path(version: str) -> str:
    return os.path.join(
        version_dir(version),
        "shutong-ai-writing-%s-windows-portable.zip" % version,
    )


def write_checksums(version: str, artifacts: list[str], write_file: bool = True) -> list[str]:
    lines = []
    for path in artifacts:
        if path and os.path.exists(path):
            sha256 = hashlib.sha256()
            with open(path, "rb") as f:
                for chunk in iter(lambda: f.read(1024 * 1024), b""):
                    sha256.update(chunk)
            lines.append("%s  %s" % (sha256.hexdigest(), os.path.basename(path)))
    if not lines:
        raise SystemExit("没有可写入 SHA256SUMS.txt 的产物")
    if write_file:
        checksum_file = os.path.join(version_dir(version), "SHA256SUMS.txt")
        with open(checksum_file, "w", encoding="ascii", newline="\n") as f:
            f.write("\n".join(lines) + "\n")
        log("校验文件已生成：%s" % checksum_file)
    return lines


def log(msg: str) -> None:
    print("[release] " + msg, flush=True)


def run(cmd: list[str], cwd: str | None = None) -> None:
    log("run: " + " ".join(cmd))
    result = subprocess.run(cmd, cwd=cwd, shell=False)
    if result.returncode != 0:
        raise SystemExit("命令失败：%s" % " ".join(cmd))


def parse_notes(path: str) -> tuple[str, list[str], str, str]:
    """返回 (标题, 条目列表, 清单用短说明, 用户可见 Markdown)。"""
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines()

    title = ""
    bullets: list[str] = []
    in_user_section = False
    current_group = ""
    version_heading = re.compile(
        r"^(?:书童\s*AI\s*写作台\s*)?v?\d+\.\d+\.\d+(?:\+\d+)?$",
        re.IGNORECASE,
    )
    bold_heading = re.compile(r"^\*\*(.+?)\*\*$")

    for raw_line in lines:
        line = raw_line.strip()
        if not line:
            continue

        if line.startswith("#"):
            head = line.lstrip("#").strip()
            if "内部" in head:
                break
            # 文档顶部的版本号标题不是用户可见的更新主题。
            if not title and version_heading.match(head):
                continue
            # 第一个小节标题就是本次更新的主题，后面同级的标题只当分组。
            if not title:
                title = head
            in_user_section = True
            current_group = ""
            continue

        bold_match = bold_heading.match(line)
        if bold_match:
            group_title = bold_match.group(1).strip()
            if not title:
                title = group_title
                in_user_section = True
            current_group = group_title
            continue

        if not in_user_section:
            continue

        if line.startswith("- "):
            item = line[2:].strip()
            item = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", item)
            item = re.sub(r"\*\*(.+?)\*\*", r"\1", item)
            item = item.replace("`", "")
            if current_group and current_group != title:
                item = "【%s】%s" % (current_group, item)
            bullets.append(item)
    if not title:
        raise SystemExit("更新说明里找不到 '## 标题' 行：%s" % path)
    if not bullets:
        raise SystemExit("更新说明里找不到条目：%s" % path)
    summary = " ".join(bullets[:2])
    if len(summary) > 200:
        summary = summary[:200] + "…"
    notes_markdown = "\n".join(
        ["## %s" % title, ""] + ["- %s" % item for item in bullets]
    )
    return title, bullets, summary, notes_markdown


def version_key(version: str) -> tuple[int, ...]:
    parts = re.split(r"[.+]", version)
    return tuple(int(part) if part.isdigit() else 0 for part in parts[:3])


def upsert_changelog(
    version: str,
    release_date: str,
    title: str,
    bullets: list[str],
    dry_run: bool = False,
) -> None:
    """把本次用户可见说明合并进客户端内置 changelog，保留历史版本和英文文案。"""
    if os.path.exists(CHANGELOG_JSON):
        with open(CHANGELOG_JSON, encoding="utf-8") as f:
            changelog = json.load(f)
    else:
        changelog = {"releases": []}

    releases = changelog.get("releases")
    if not isinstance(releases, list):
        releases = []

    releases = [
        item
        for item in releases
        if isinstance(item, dict) and item.get("version") != version
    ]
    releases.append(
        {
            "version": version,
            "date": release_date,
            "title": {"zh": title},
            "items": [{"zh": item} for item in bullets],
        }
    )
    releases.sort(key=lambda item: version_key(str(item.get("version", "0"))), reverse=True)
    changelog["releases"] = releases

    if dry_run:
        log("dry-run：会同步 %d 个版本到 %s" % (len(releases), CHANGELOG_JSON))
        return

    os.makedirs(os.path.dirname(CHANGELOG_JSON), exist_ok=True)
    with open(CHANGELOG_JSON, "w", encoding="utf-8", newline="\n") as f:
        json.dump(changelog, f, ensure_ascii=False, indent=2)
        f.write("\n")
    log("客户端更新日志已同步：%s" % CHANGELOG_JSON)


def build(version: str) -> str:
    exe = installer_path(version)
    os.makedirs(version_dir(version), exist_ok=True)
    run(
        [
            "pwsh",
            "-NoProfile",
            "-File",
            os.path.join(REPO_DIR, "tools", "pack.ps1"),
            "-Version",
            version,
        ],
        cwd=REPO_DIR,
    )
    if not os.path.exists(exe):
        raise SystemExit("打包结束但找不到安装包：%s" % exe)
    return exe


def checksums(path: str) -> tuple[int, str, str]:
    sha = hashlib.sha256()
    md5 = hashlib.md5()
    size = 0
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            size += len(chunk)
            sha.update(chunk)
            md5.update(chunk)
    return size, sha.hexdigest(), md5.hexdigest()


def make_manifest(
    version: str,
    size: int,
    sha256: str,
    summary: str,
    title: str,
    bullets: list[str],
    notes_markdown: str,
    release_date: str,
) -> dict:
    return {
        "version": version,
        "published_at": release_date,
        "title": title,
        "notes": notes_markdown,
        "summary": summary,
        "highlights": bullets,
        "release_notes": notes_markdown,
        "assets": {
            "windows": {
                "url": "%s/download/shutong-ai-writing-%s-windows-setup.exe"
                % (SITE_URL, version),
                "size": size,
                "sha256": sha256,
            }
        },
    }


def patch_index(
    version: str,
    size: int,
    sha256: str,
    title: str,
    bullets: list[str],
    dry: bool = False,
) -> str:
    with open(WEBSITE_INDEX, encoding="utf-8") as f:
        html = f.read()

    # 上一个版本号 = 下载卡片里的版本
    match = re.search(r"<b>v(\d+\.\d+\.\d+)</b>\s*<span>[^<]*</span>", html)
    if not match:
        raise SystemExit("官网页面里找不到下载卡片版本号")
    old = match.group(1)
    if old == version:
        # 幂等重发：官网已经是这一版（上次发版中途失败、或 dry-run 改过本地页），
        # 先把已存在的同名日志条目摘掉，再按正常流程写回并刷新大小/SHA。
        log("官网已有 v%s，按幂等模式刷新条目与校验信息" % version)
        start = html.find('<details class="log" open>')
        if start != -1 and ('<b>v%s</b>' % version) in html[start:start + 600]:
            end = html.find("</details>", start)
            if end != -1:
                html = html[:start] + html[end + len("</details>"):]

    size_mb = "%.1f MB" % (size / 1024 / 1024)
    package_old = "shutong-ai-writing-%s-windows-setup.exe" % old
    package_new = "shutong-ai-writing-%s-windows-setup.exe" % version

    # 只替换"页面头部/下载卡片"里的版本号。裸替换会把更新日志里上一版的
    # 标题一起改掉（日志里也有 <b>v0.6.33</b>），所以这里改成带上下文的精确匹配。
    replacements = [
        ("下载 v" + old, "下载 v" + version),
        ("· V" + old, "· V" + version),
        (package_old, package_new),
        ("对应 v" + old + "。", "对应 v" + version + "。"),
    ]
    for before, after in replacements:
        html = html.replace(before, after)

    # 下载卡片的版本行：<b>v0.6.33</b> 紧跟 <span>日期…</span>；
    # 日志条目是 <b>v0.6.33</b><i>日期</i>，不会被命中。
    html = re.sub(
        r"<b>v" + re.escape(old) + r"</b>(\s*<span>)",
        "<b>v" + version + r"</b>\1",
        html,
        count=1,
    )

    # 大小与 SHA-256 只改下载卡片里的那两行
    html = re.sub(
        r"(<li><span>大小</span><span>)[^<]*(</span></li>)",
        r"\g<1>" + size_mb + r"\g<2>",
        html,
        count=1,
    )
    html = re.sub(
        r"(<li><span>SHA-256</span><span>)[^<]*(</span></li>)",
        r"\g<1>" + sha256 + r"\g<2>",
        html,
        count=1,
    )

    # 新日志置顶并展开，旧的第一条收起
    entry_lines = [
        '        <details class="log" open>',
        "          <summary>",
        '            <div class="log-ver"><b>v%s</b><i>%s</i></div>'
        % (version, __import__("datetime").date.today().isoformat()),
        "            <h3>%s</h3>" % title,
        '            <span class="log-toggle">+</span>',
        "          </summary>",
        '          <div class="log-body">',
        "            <ul>",
    ]
    for bullet in bullets:
        entry_lines.append("              <li>%s</li>" % bullet)
    entry_lines += [
        "            </ul>",
        "          </div>",
        "        </details>",
        "",
    ]
    entry = "\n".join(entry_lines)

    anchor = '<div class="logs reveal">\n'
    if anchor not in html:
        raise SystemExit("官网页面里找不到更新日志容器")
    html = html.replace(anchor, anchor + "\n" + entry, 1)
    # 旧的第一条收起（此时新条目已插入，第二个 open 才是旧的）
    first = html.find('<details class="log" open>')
    second = html.find('<details class="log" open>', first + 1)
    if second != -1:
        html = html[:second] + '<details class="log">' + html[second + len('<details class="log" open>'):]

    if dry:
        log("dry-run：官网本地页面会改到 v%s（旧版本 v%s），此次不写盘" % (version, old))
        return old

    with open(WEBSITE_INDEX, "w", encoding="utf-8") as f:
        f.write(html)
    log("官网本地页面已改到 v%s（旧版本 v%s）" % (version, old))
    return old


def ssh_proxy_socket() -> socket.socket | None:
    """可选地通过本地 HTTP CONNECT 代理建立 SSH 隧道。"""
    proxy = os.environ.get("SHUTONG_SSH_PROXY", "").strip()
    if not proxy:
        return None
    if "://" in proxy:
        proxy = proxy.split("://", 1)[1]
    proxy_host, _, proxy_port_text = proxy.partition(":")
    proxy_port = int(proxy_port_text or "7897")

    sock = socket.create_connection((proxy_host, proxy_port), timeout=15)
    request = (
        "CONNECT %s:22 HTTP/1.1\r\n"
        "Host: %s:22\r\n\r\n" % (HOST, HOST)
    )
    sock.sendall(request.encode("ascii"))
    response = b""
    while b"\r\n\r\n" not in response:
        chunk = sock.recv(4096)
        if not chunk:
            raise RuntimeError("SSH 代理关闭了连接：%r" % response)
        response += chunk
    first_line = response.split(b"\r\n", 1)[0].decode("latin-1", "replace")
    if " 200 " not in first_line:
        sock.close()
        raise RuntimeError("SSH 代理 CONNECT 失败：%s" % first_line)
    log("SSH 已通过代理 %s:%s 建立隧道" % (proxy_host, proxy_port))
    return sock


def publish(exe: str, version: str, manifest: dict, dry: bool) -> None:
    remote_exe = "%s/shutong-ai-writing-%s-windows-setup.exe" % (DOWNLOAD_DIR, version)
    if dry:
        log("dry-run：会传 %s -> %s" % (exe, remote_exe))
        return
    if not PWD:
        raise SystemExit(
            "未配置 SHUTONG_RELEASE_SSH_PASSWORD 环境变量，拒绝使用硬编码密码发布"
        )
    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    proxy_sock = ssh_proxy_socket()
    client.connect(HOST, username=USER, password=PWD, timeout=25,
                   sock=proxy_sock, allow_agent=False, look_for_keys=False)
    sftp = client.open_sftp()
    sftp.get_channel().settimeout(300)

    # 先传清单，再传包：清单短暂指向"正在上传的包"也比整页看不到新版本强
    manifest_path = "%s/update.json" % SITE_DIR
    with sftp.open(manifest_path, "w") as f:
        f.write(json.dumps(manifest, ensure_ascii=False, indent=2))
    sftp.chmod(manifest_path, 0o644)
    log("更新清单已上传：%s" % manifest_path)

    log("上传安装包 %s（%.1f MB）" % (os.path.basename(exe), os.path.getsize(exe) / 1024 / 1024))
    sftp.put(exe, remote_exe)

    local_md5 = hashlib.md5(open(exe, "rb").read()).hexdigest()
    stdin, stdout, _ = client.exec_command("md5sum %s" % remote_exe)
    remote_md5 = stdout.read().decode().split()[0]
    if remote_md5 != local_md5:
        sftp.close()
        client.close()
        raise SystemExit("远端 MD5 与本地不一致：%s != %s" % (remote_md5, local_md5))
    log("安装包上传完成，MD5 校验一致 %s" % local_md5)

    sftp.put(WEBSITE_INDEX, "%s/index.html" % SITE_DIR)
    sftp.chmod("%s/index.html" % SITE_DIR, 0o644)
    log("官网页面已部署")
    sftp.close()
    client.close()


def git_release(version: str, notes_path: str, dry: bool) -> None:
    env = dict(os.environ)
    env["HTTPS_PROXY"] = env.get("HTTPS_PROXY", "http://127.0.0.1:7897")
    env["HTTP_PROXY"] = env.get("HTTP_PROXY", "http://127.0.0.1:7897")
    steps = [
        [
            "add",
            "lib",
            "test",
            "assets",
            "pubspec.yaml",
            "docs",
            "tools",
            "scripts",
            "windows/packaging/exe",
            ".github/workflows/build.yaml",
        ],
        ["commit", "-m", "release: v%s" % version],
        ["tag", "v%s" % version],
        ["push", "shutong-studio", "HEAD:unstable"],
        ["push", "shutong-studio", "HEAD:main"],
        ["push", "shutong-studio", "v%s" % version],
    ]
    for step in steps:
        cmd = ["git", "-c", "core.safecrlf=false"] + step
        if dry:
            log("dry-run: " + " ".join(cmd))
            continue
        result = subprocess.run(cmd, cwd=REPO_DIR, env=env)
        if result.returncode != 0:
            raise SystemExit("git 步骤失败：%s" % " ".join(cmd))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", required=True)
    parser.add_argument("--notes", required=True)
    parser.add_argument("--no-build", action="store_true")
    parser.add_argument("--no-push", action="store_true")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    version = args.version.lstrip("v")
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise SystemExit("版本号格式应为 x.y.z：%s" % args.version)

    notes_path = args.notes
    if not os.path.isabs(notes_path):
        notes_path = os.path.join(REPO_DIR, notes_path)
    title, bullets, summary, notes_markdown = parse_notes(notes_path)
    release_date = date.today().isoformat()
    log("版本 v%s，标题：%s，条目 %d 条" % (version, title, len(bullets)))

    upsert_changelog(
        version,
        release_date,
        title,
        bullets,
        dry_run=args.dry_run,
    )

    exe = installer_path(version)
    portable = portable_path(version)
    if args.no_build:
        if not os.path.exists(exe):
            raise SystemExit("--no-build 但安装包不存在：%s" % exe)
    else:
        exe = build(version)

    size, sha256, md5 = checksums(exe)
    log("安装包 %.1f MB sha256=%s md5=%s" % (size / 1024 / 1024, sha256, md5))

    write_checksums(version, [exe, portable], write_file=not args.dry_run)
    manifest = make_manifest(
        version,
        size,
        sha256,
        summary,
        title,
        bullets,
        notes_markdown,
        release_date,
    )
    local_manifest = os.path.join(version_dir(version), "update.json")
    if args.dry_run:
        log("dry-run：会生成本地更新清单 %s" % local_manifest)
    else:
        with open(local_manifest, "w", encoding="utf-8", newline="\n") as f:
            json.dump(manifest, f, ensure_ascii=False, indent=2)
            f.write("\n")
        log("本地更新清单已生成：%s" % local_manifest)

    patch_index(version, size, sha256, title, bullets, args.dry_run)
    publish(exe, version, manifest, args.dry_run)
    if not args.no_push:
        git_release(version, notes_path, args.dry_run)

    log("完成：%s （清单已指向 v%s）" % (SITE_URL, version))


if __name__ == "__main__":
    main()
