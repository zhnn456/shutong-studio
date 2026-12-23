"""只重刷 0.6.47 的清单与官网页面（已传过安装包，不再重传 127MB）。

用法：python tools\\refresh_manifest_only.py 0.6.47 docs\\release-notes\\v0.6.47.md
"""

from __future__ import annotations

import json
import os
import sys
from datetime import date

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import paramiko

import tools.release as r


def main() -> None:
    version = sys.argv[1].lstrip("v")
    notes = sys.argv[2]
    if not os.path.isabs(notes):
        notes = os.path.join(r.REPO_DIR, notes)

    title, bullets, summary, notes_markdown = r.parse_notes(notes)
    r.log("标题：%s，条目 %d 条" % (title, len(bullets)))

    exe = r.installer_path(version)
    if not os.path.exists(exe):
        raise SystemExit("安装包不存在：%s" % exe)

    size, sha256, md5 = r.checksums(exe)
    manifest = r.make_manifest(
        version,
        size,
        sha256,
        summary,
        title,
        bullets,
        notes_markdown,
        date.today().isoformat(),
    )
    local_manifest = os.path.join(r.version_dir(version), "update.json")
    with open(local_manifest, "w", encoding="utf-8", newline="\n") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")
    r.log("本地更新清单已重写：%s" % local_manifest)

    r.patch_index(version, size, sha256, title, bullets)

    if not r.PWD:
        raise SystemExit("未配置 SHUTONG_RELEASE_SSH_PASSWORD")
    import time

    client = None
    for attempt in range(1, 7):
        try:
            candidate = paramiko.SSHClient()
            candidate.set_missing_host_key_policy(paramiko.AutoAddPolicy())
            candidate.connect(
                r.HOST,
                username=r.USER,
                password=r.PWD,
                timeout=60,
                banner_timeout=60,
                auth_timeout=60,
                sock=r.ssh_proxy_socket(),
                allow_agent=False,
                look_for_keys=False,
            )
            client = candidate
            break
        except Exception as error:  # noqa: BLE001 - 每次都换个退避再试
            r.log("第 %d 次连接失败：%s" % (attempt, error))
            time.sleep(15 * attempt)
    if client is None:
        raise SystemExit("连不上服务器，放弃本次清单重刷")
    sftp = client.open_sftp()
    sftp.get_channel().settimeout(300)
    remote_manifest = "%s/update.json" % r.SITE_DIR
    with sftp.open(remote_manifest, "w") as f:
        f.write(json.dumps(manifest, ensure_ascii=False, indent=2))
    sftp.chmod(remote_manifest, 0o644)
    r.log("更新清单已重传：%s" % remote_manifest)

    sftp.put(r.WEBSITE_INDEX, "%s/index.html" % r.SITE_DIR)
    sftp.chmod("%s/index.html" % r.SITE_DIR, 0o644)
    r.log("官网页面已重部署")
    sftp.close()
    client.close()
    r.log("完成，未重传安装包")


if __name__ == "__main__":
    main()