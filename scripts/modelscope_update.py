"""RUSTDESK2.0 魔塔更新发布：先发布并回下载资产，最后发布 latest。"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import time
import urllib.error
import urllib.request

REPO = "jiangjiang419/rustdesk2-updates"
BASE = f"https://modelscope.cn/models/{REPO}/resolve/master"


def sha256(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def manifest(dist, version, notes):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("版本必须为 major.minor.patch")
    assets = {}
    for key, suffix in [("asset", ".msi"), ("portable", "-portable.zip")]:
        name = f"RUSTDESK2.0-{version}-windows-x64{suffix}"
        path = dist / name
        assets[key] = dict(name=name, url=f"{BASE}/updates/releases/{version}/{name}",
                           size=path.stat().st_size, sha256=sha256(path))
    return dict(version=version, notes=notes, **assets)


def verify_public(asset):
    digest = hashlib.sha256()
    size = 0
    request = urllib.request.Request(asset["url"] + f"?check={time.time_ns()}", headers={"Cache-Control": "no-cache"})
    with urllib.request.urlopen(request, timeout=120) as response:
        while block := response.read(1024 * 1024):
            digest.update(block)
            size += len(block)
    if size != asset["size"] or digest.hexdigest() != asset["sha256"]:
        raise ValueError(f"公开资产校验失败：{asset['name']}")
    return dict(name=asset["name"], size=size, sha256=digest.hexdigest(), verified=True)


def publish(dist, create_repo=False):
    from modelscope.hub.api import HubApi, ModelScopeConfig
    update = json.loads((dist / "latest.json").read_text(encoding="utf-8"))
    expected = manifest(dist, update["version"], update["notes"])
    if update != expected:
        raise ValueError("更新清单与本地安装包不一致，请重新构建")
    api = HubApi(endpoint="https://modelscope.cn")
    if ModelScopeConfig.get_user_info()[0] != REPO.split("/")[0]:
        raise ValueError("请登录更新仓库所属的魔塔账号")
    if create_repo:
        request = urllib.request.Request(f"https://modelscope.cn/api/v1/models/{REPO}")
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                response.read()
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise
            print(api.create_model(REPO, visibility=5, license="agpl-3.0", chinese_name="RUSTDESK2.0 更新源"))
    verification = []
    for key in ["asset", "portable"]:
        asset = update[key]
        # 固定版本资产已公开时只验证；禁止覆盖已发布版本的不同内容。
        try:
            result = verify_public(asset)
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise
            api.upload_file(path_or_fileobj=str(dist / asset["name"]),
                path_in_repo=f"updates/releases/{update['version']}/{asset['name']}",
                repo_id=REPO, commit_message=f"release: RUSTDESK2.0 {update['version']}", disable_tqdm=True)
            result = verify_public(asset)
        verification.append(result)
        print(f"公开回下载通过：{asset['name']}")
    # 版本清单与 latest 内容相同，便于固定版本查阅和复验。
    for remote in [f"updates/releases/{update['version']}/manifest.json", "updates/latest.json"]:
        api.upload_file(path_or_fileobj=str(dist / "latest.json"), path_in_repo=remote,
            repo_id=REPO, commit_message=f"release: update channel to {update['version']}", disable_tqdm=True)
    url = f"{BASE}/updates/latest.json?check={time.time_ns()}"
    with urllib.request.urlopen(url, timeout=30) as response:
        public = json.load(response)
    if public != update:
        raise ValueError("公开 latest 与本地清单不一致")
    receipt = dict(repo=REPO, version=update["version"], source=f"{BASE}/updates/latest.json",
                   assets=verification, latest_verified=True)
    (dist / "publication-verification.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps(receipt, ensure_ascii=False, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["manifest", "publish"])
    parser.add_argument("--dist", type=Path, default=Path("dist"))
    parser.add_argument("--version")
    parser.add_argument("--notes", type=Path, default=Path("res/installer/windows/release-notes.md"))
    parser.add_argument("--create-repo", action="store_true")
    args = parser.parse_args()
    if args.action == "manifest":
        update = manifest(args.dist, args.version, args.notes.read_text(encoding="utf-8"))
        (args.dist / "latest.json").write_text(json.dumps(update, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"已生成 {args.dist / 'latest.json'}")
    else:
        publish(args.dist, args.create_repo)


if __name__ == "__main__":
    main()
