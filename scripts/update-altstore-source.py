#!/usr/bin/env python3
"""Generate the AltStore/SideStore source from a published release's unsigned IPA."""

import argparse
import hashlib
import json
import plistlib
import re
import struct
import zipfile
from datetime import datetime
from pathlib import Path
from urllib.parse import quote


def png_dimensions(path: Path, default: tuple[int, int] = (1206, 2622)) -> tuple[int, int]:
    try:
        header = path.read_bytes()[:24]
    except OSError:
        return default
    if len(header) == 24 and header[:8] == b"\x89PNG\r\n\x1a\n" and header[12:16] == b"IHDR":
        width, height = struct.unpack(">II", header[16:24])
        if width > 0 and height > 0:
            return width, height
    return default


def make_source(
    ipa: Path,
    release: dict,
    repository: str,
    branch: str,
    expected_bundle_id: str = "vip.huancaixi.legado",
) -> dict:
    if release.get("draft") or release.get("prerelease"):
        raise ValueError("Only published stable releases belong in this source")
    date = release["published_at"]
    if datetime.fromisoformat(date.replace("Z", "+00:00")).tzinfo is None:
        raise ValueError("Release publication date must include a timezone")
    assets = [asset for asset in release["assets"] if asset["name"] == ipa.name]
    if len(assets) != 1 or assets[0].get("state") != "uploaded":
        raise ValueError("IPA must match exactly one uploaded release asset")
    asset = assets[0]
    if ipa.stat().st_size != asset["size"]:
        raise ValueError("IPA size differs from the published release asset")
    digest = asset.get("digest")
    if digest and digest != "sha256:" + hashlib.sha256(ipa.read_bytes()).hexdigest():
        raise ValueError("IPA checksum differs from the published release asset")

    with zipfile.ZipFile(ipa) as archive:
        names = archive.namelist()
        info_paths = [name for name in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        if len(info_paths) != 1:
            raise ValueError("Expected exactly one app in Payload")
        if any("/_CodeSignature/" in name or name.endswith("/embedded.mobileprovision")
               or ".appex/" in name for name in names):
            raise ValueError("Use an unsigned IPA without extensions; signed apps need an entitlement audit")
        info = plistlib.loads(archive.read(info_paths[0]))
    for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"):
        if not isinstance(info.get(key), str) or not info[key] or "$(" in info[key]:
            raise ValueError(f"IPA has an invalid or unresolved {key}")
    if info["CFBundleIdentifier"] != expected_bundle_id:
        raise ValueError("IPA bundle identifier does not belong to this app")
    if release["tag_name"] != "v" + info["CFBundleShortVersionString"]:
        raise ValueError("Release tag does not match the IPA version")

    app_name = info.get("CFBundleDisplayName") or info["CFBundleName"]
    website = f"https://github.com/{repository}"
    download_url = f"{website}/releases/download/{quote(release['tag_name'], safe='')}/{quote(ipa.name, safe='')}"
    if asset["browser_download_url"] != download_url:
        raise ValueError("Release asset URL does not match the repository, tag and IPA name")
    raw_url = f"https://raw.githubusercontent.com/{repository}/{quote(branch, safe='')}"
    icon_url = f"{raw_url}/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
    version = {
        "version": info["CFBundleShortVersionString"],
        "buildVersion": info["CFBundleVersion"],
        "date": date,
        "localizedDescription": release.get("body") or release.get("name") or release["tag_name"],
        "downloadURL": download_url,
        "size": asset["size"],
        "minOSVersion": info["MinimumOSVersion"],
    }
    repo_root = Path(__file__).resolve().parents[1]
    screenshots = []
    for name in ("bookshelf", "search", "reader"):
        width, height = png_dimensions(repo_root / "docs" / "images" / f"{name}.png")
        screenshots.append({
            "imageURL": f"{raw_url}/docs/images/{name}.png",
            "width": width,
            "height": height,
        })
    return {
        "name": app_name,
        "identifier": f"{info['CFBundleIdentifier']}.source",
        "subtitle": f"{app_name}应用源",
        "description": f"{app_name}的最新正式版，供 AltStore Classic、SideStore 和 LiveContainer 添加。",
        "sourceURL": f"{raw_url}/docs/altstore.json",
        "website": website,
        "iconURL": icon_url,
        "tintColor": "#315C50",
        "apps": [{
            "name": app_name,
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": repository.split("/")[0],
            "subtitle": "搜书快一点，读书舒服一点。",
            "localizedDescription": "一款优先兼容阅读书源的开源 iOS 阅读器，支持书架、搜索、阅读排版、本地 TXT、语音朗读和 RSS。应用不提供书源或在线书库，书源需自行导入。",
            "iconURL": icon_url,
            "tintColor": "#315C50",
            "category": "utilities",
            "screenshots": screenshots,
            "versions": [version],
            "version": version["version"],
            "versionDate": date,
            "versionDescription": version["localizedDescription"],
            "downloadURL": download_url,
            "size": asset["size"],
            "appPermissions": {
                "entitlements": [],
                "privacy": {key: value for key, value in info.items()
                            if key.startswith("NS") and "UsageDescription" in key},
            },
        }],
        "news": [],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", required=True, type=Path)
    parser.add_argument("--release", required=True, type=Path, help="GitHub REST release JSON")
    parser.add_argument("--repository", default="hcx1002/legado-ios")
    parser.add_argument("--branch", default="main", help="Branch hosting the source and images")
    parser.add_argument("--bundle-id", default="vip.huancaixi.legado")
    parser.add_argument("--output", type=Path, default=Path("docs/altstore.json"))
    args = parser.parse_args()
    try:
        source = make_source(args.ipa, json.loads(args.release.read_text(encoding="utf-8")),
                             args.repository, args.branch, args.bundle_id)
    except (ValueError, KeyError, OSError, zipfile.BadZipFile) as error:
        parser.error(str(error))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(source, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Generated {args.output} from {args.ipa.name}")


if __name__ == "__main__":
    main()
