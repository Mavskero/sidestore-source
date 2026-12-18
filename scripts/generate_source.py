#!/usr/bin/env python3
"""Build source.json (AltStore / SideStore source, v2 format + legacy fields) from fork releases.

For every app in apps.json it lists the fork's GitHub releases, picks the IPA asset matching
assetPattern, and reads version / build / minimum iOS straight from the IPA's Info.plist with
HTTP range requests (central directory + one entry; falls back to a full download). SideStore
refuses an IPA whose version/build differ from the source, so the source never guesses them.

Results are cached per asset in cache/ipa-meta.json, so scheduled runs only touch new releases.

  generate_source.py [--out source.json] [--check]
"""
from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import struct
import subprocess
import sys
import urllib.error
import urllib.request
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "cache" / "ipa-meta.json"
UA = "sidestore-source-generator"
INFO_PLIST = re.compile(r"^Payload/[^/]+\.app/Info\.plist$")


# --------------------------------------------------------------------------- GitHub API

def github_token() -> str | None:
    for key in ("GITHUB_TOKEN", "GH_TOKEN"):
        if os.environ.get(key):
            return os.environ[key]
    try:
        return subprocess.check_output(["gh", "auth", "token"], text=True, stderr=subprocess.DEVNULL).strip() or None
    except (OSError, subprocess.CalledProcessError):
        return None


def api(path: str, token: str | None):
    req = urllib.request.Request(f"https://api.github.com/{path}", headers={
        "Accept": "application/vnd.github+json", "User-Agent": UA, "X-GitHub-Api-Version": "2022-11-28"})
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


RELEASES_QUERY = """
query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    releases(first: 30, orderBy: {field: CREATED_AT, direction: DESC}) {
      nodes {
        tagName name description isDraft isPrerelease publishedAt
        releaseAssets(first: 50) { nodes { id name size updatedAt downloadUrl } }
      }
    }
  }
}"""


def list_releases(repo: str, token: str | None) -> list[dict]:
    """Releases in REST shape. GraphQL first: the REST list endpoint has been seen returning []
    for a fork whose releases exist (and are visible via /releases/tags/<tag> and GraphQL)."""
    if token:
        owner, name = repo.split("/")
        body = json.dumps({"query": RELEASES_QUERY, "variables": {"owner": owner, "name": name}}).encode()
        req = urllib.request.Request("https://api.github.com/graphql", data=body, headers={
            "Authorization": f"Bearer {token}", "User-Agent": UA, "Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=30) as r:
            data = json.load(r)
        if "errors" in data:
            raise RuntimeError(f"GraphQL: {data['errors']}")
        return [{
            "tag_name": n["tagName"], "name": n["name"], "body": n["description"],
            "draft": n["isDraft"], "prerelease": n["isPrerelease"], "published_at": n["publishedAt"],
            "assets": [{"id": a["id"], "name": a["name"], "size": a["size"],
                        "updated_at": a["updatedAt"], "browser_download_url": a["downloadUrl"]}
                       for a in n["releaseAssets"]["nodes"]],
        } for n in data["data"]["repository"]["releases"]["nodes"]]
    return api(f"repos/{repo}/releases?per_page=30", token)


# --------------------------------------------------------------------------- remote zip reading

def fetch(url: str, start: int, end: int) -> tuple[bytes, int | None]:
    """GET bytes start..end inclusive (no auth header: release downloads redirect to signed storage
    URLs, which also reject suffix ranges like bytes=-N)."""
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Range": f"bytes={start}-{end}"})
    with urllib.request.urlopen(req, timeout=120) as r:
        data = r.read()
        total = None
        m = re.search(r"/(\d+)$", r.headers.get("Content-Range", ""))
        if m:
            total = int(m.group(1))
        elif r.status == 200:
            raise RangeUnsupported(data)
        return data, total


class RangeUnsupported(Exception):
    def __init__(self, body: bytes):
        self.body = body


def read_info_plist_remote(url: str, size: int) -> dict:
    tail_start = max(0, size - 66 * 1024)
    tail, _ = fetch(url, tail_start, size - 1)
    eocd = tail.rfind(b"PK\x05\x06")
    if eocd < 0:
        raise ValueError("end of central directory not found")
    _, _, _, _, entries, cd_size, cd_offset, _ = struct.unpack("<IHHHHIIH", tail[eocd:eocd + 22])
    if cd_offset == 0xFFFFFFFF or cd_size == 0xFFFFFFFF:
        loc = tail.rfind(b"PK\x06\x07", 0, eocd)
        z64_off = struct.unpack("<Q", tail[loc + 8:loc + 16])[0]
        z64, _ = fetch(url, z64_off, z64_off + 55)
        cd_size, cd_offset = struct.unpack("<QQ", z64[40:56])
    cd, _ = fetch(url, cd_offset, cd_offset + cd_size - 1)
    pos = 0
    while pos + 46 <= len(cd) and cd[pos:pos + 4] == b"PK\x01\x02":
        (method, comp_size, size, name_len, extra_len, comment_len, local_off) = (
            struct.unpack("<H", cd[pos + 10:pos + 12])[0],
            *struct.unpack("<II", cd[pos + 20:pos + 28]),
            *struct.unpack("<HHH", cd[pos + 28:pos + 34]),
            struct.unpack("<I", cd[pos + 42:pos + 46])[0])
        name = cd[pos + 46:pos + 46 + name_len].decode("utf-8", "replace")
        if INFO_PLIST.match(name):
            if 0xFFFFFFFF in (comp_size, local_off):
                raise ValueError("zip64 entry; use full download")
            header, _ = fetch(url, local_off, local_off + 30 + 1024 + comp_size)
            n, e = struct.unpack("<HH", header[26:30])
            raw = header[30 + n + e:30 + n + e + comp_size]
            return plistlib.loads(inflate(raw, method))
        pos += 46 + name_len + extra_len + comment_len
    raise ValueError("Payload/*.app/Info.plist not found in IPA")


def inflate(raw: bytes, method: int) -> bytes:
    if method == 0:
        return raw
    if method == 8:
        return zlib.decompressobj(-15).decompress(raw)
    raise ValueError(f"unsupported zip method {method}")


def read_info_plist_full(url: str) -> dict:
    import io
    import zipfile
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=600) as r:
        data = r.read()
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        name = next(n for n in z.namelist() if INFO_PLIST.match(n))
        return plistlib.loads(z.read(name))


def ipa_meta(asset: dict) -> dict:
    url = asset["browser_download_url"]
    try:
        info = read_info_plist_remote(url, asset["size"])
    except RangeUnsupported:
        info = read_info_plist_full(url)
    except (ValueError, struct.error) as err:
        print(f"  range read failed ({err}); downloading {asset['name']}", file=sys.stderr)
        info = read_info_plist_full(url)
    return {
        "updated_at": asset["updated_at"],
        "bundleIdentifier": info.get("CFBundleIdentifier"),
        "version": info.get("CFBundleShortVersionString"),
        "buildVersion": info.get("CFBundleVersion"),
        "minOSVersion": info.get("MinimumOSVersion"),
    }


# --------------------------------------------------------------------------- source assembly

def app_versions(app: dict, cfg: dict, token: str | None, cache: dict, used_keys: set[str] | None = None) -> list[dict]:
    pattern = re.compile(app["assetPattern"])
    # Only fork releases (v<base>-<suffix>.N) by default; apps.json may override with tagPattern.
    # Upstream repos (using "repo" instead of "fork") accept any non-draft/non-prerelease tag unless tagPattern is set.
    if "tagPattern" in app:
        tag_re = re.compile(app["tagPattern"])
    elif "fork" in app:
        tag_re = re.compile(r"-" + re.escape(cfg["versionSuffix"]) + r"\.\d+$")
    else:
        tag_re = None
    repo = app.get("repo") or app["fork"]
    releases = list_releases(repo, token)
    releases = [
        r for r in releases
        if not r["draft"] and not r["prerelease"] and (tag_re is None or tag_re.search(r["tag_name"]))
    ]
    releases.sort(key=lambda r: r["published_at"] or "", reverse=True)
    versions = []
    for rel in releases:
        asset = next((a for a in rel["assets"] if pattern.search(a["name"])), None)
        if not asset:
            continue
        key = str(asset["id"])
        meta = cache.get(key)
        if not meta or meta.get("updated_at") != asset["updated_at"]:
            print(f"  reading {repo} {rel['tag_name']} {asset['name']}", file=sys.stderr)
            meta = cache[key] = ipa_meta(asset)
        if used_keys is not None:
            used_keys.add(key)
        if meta["bundleIdentifier"] != app["bundleIdentifier"]:
            print(f"  ! {asset['name']}: bundle id {meta['bundleIdentifier']} != {app['bundleIdentifier']}, skipped",
                  file=sys.stderr)
            continue
        entry = {
            "version": meta["version"],
            "buildVersion": meta["buildVersion"],
            "date": rel["published_at"],
            "localizedDescription": (rel.get("body") or rel["name"] or rel["tag_name"]).strip(),
            "downloadURL": asset["browser_download_url"],
            "size": asset["size"],
        }
        if meta.get("minOSVersion"):
            entry["minOSVersion"] = meta["minOSVersion"]
        versions.append(entry)
        if len(versions) >= cfg.get("maxVersions", 5):
            break
    return versions


APP_KEYS = ("name", "bundleIdentifier", "developerName", "subtitle", "localizedDescription",
            "iconURL", "tintColor", "category", "appPermissions")


def build_source(cfg: dict, token: str | None, cache: dict, used_keys: set[str] | None = None) -> dict:
    src = cfg["source"]
    out = {k: src[k] for k in ("name", "identifier", "subtitle", "description", "iconURL", "website",
                               "tintColor", "sourceURL") if src.get(k)}
    apps = []
    for app in [*cfg["apps"], *cfg.get("upstreamApps", []), *cfg.get("pinnedApps", [])]:
        print(f"{app['id']}: {app.get('fork') or app.get('repo') or app['name']}", file=sys.stderr)
        versions = app["versions"] if "versions" in app else app_versions(app, cfg, token, cache, used_keys)
        if not versions:
            print(f"  no matching release with an IPA yet, app omitted", file=sys.stderr)
            continue
        entry = {k: app[k] for k in APP_KEYS if app.get(k)}
        entry["screenshots"] = app.get("screenshots", [])
        entry["versions"] = versions
        latest = versions[0]
        # Every release must carry a new CFBundleShortVersionString: SideStore ignores the build
        # number when both versions are plain x.y.z, so a repeat is never offered as an update.
        repeat = next((v for v in versions[1:] if v["version"] == latest["version"]), None)
        if repeat:
            print(f"::warning title={app['id']} version not bumped::{latest['version']} ({latest['buildVersion']}) "
                  f"has the same version as {repeat['version']} ({repeat['buildVersion']}); SideStore will not "
                  f"offer it as an update. Put the fork number in CFBundleShortVersionString (README: 版本号规则).",
                  flush=True)
        # Legacy (AltStore 1.x / older SideStore) fields mirror the latest version.
        entry.update({
            "version": latest["version"],
            "buildVersion": latest["buildVersion"],
            "versionDate": latest["date"],
            "versionDescription": latest["localizedDescription"],
            "downloadURL": latest["downloadURL"],
            "size": latest["size"],
        })
        apps.append(entry)
        print(f"  latest {latest['version']} ({latest['buildVersion']})", file=sys.stderr)
    out["apps"] = apps
    out["news"] = cfg.get("news", [])
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", default=str(ROOT / "source.json"))
    parser.add_argument("--check", action="store_true", help="exit 1 if the output would change, write nothing")
    args = parser.parse_args()

    cfg = json.loads((ROOT / "apps.json").read_text())
    cache = json.loads(CACHE.read_text()) if CACHE.exists() else {}
    used_keys: set[str] = set()
    source = build_source(cfg, github_token(), cache, used_keys)
    text = json.dumps(source, ensure_ascii=False, indent=2) + "\n"

    out = Path(args.out)
    old = out.read_text() if out.exists() else ""
    if args.check:
        return 0 if old == text else 1
    out.write_text(text)
    CACHE.parent.mkdir(exist_ok=True)
    pruned_cache = {k: cache[k] for k in used_keys if k in cache}
    CACHE.write_text(json.dumps(pruned_cache, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    print(("updated " if old != text else "unchanged ") + str(out), file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
