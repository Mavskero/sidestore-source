#!/usr/bin/env python3
"""Maintain fork versions as <upstream main version>-<suffix>.<N>.

  fork_version.py status              show upstream base / current / next for every fork
  fork_version.py get <app>           print the fork's current version
  fork_version.py bump <app> [--commit] [--force]
                                      write the next version into the fork's version files

Rules
  * base   = version on upstream/<upstreamBranch> (fetched first)
  * next   = base-<suffix>.(N+1) when the current version already sits on that base,
             otherwise base-<suffix>.1 (a fresh upstream merge resets the counter)
  * an unreleased current version (no GitHub release v<version> on the fork) is kept,
    so re-running bump before a release does not skip numbers; --force bumps anyway
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# kind -> list of (regex, replacement template) applied to every file of that kind.
# Group 1 is the prefix, group "v" the version.
PATTERNS = {
    "info-plist": [
        (re.compile(r'(<key>CFBundleShortVersionString</key>\s*<string>)(?P<v>[^<]+)(</string>)'),
         lambda m, v: f"{m.group(1)}{v}{m.group(3)}"),
    ],
    "xcodegen": [
        (re.compile(r'^(?P<p>[ \t]*MARKETING_VERSION:[ \t]*)"?(?P<v>[^"\s]+)"?[ \t]*$', re.M),
         lambda m, v: f'{m.group("p")}"{v}"'),
        (re.compile(r'(?P<p>MARKETING_VERSION = )"?(?P<v>[^";]+)"?;'),
         lambda m, v: f'{m.group("p")}"{v}";'),
    ],
    "debian-control": [
        (re.compile(r'^(?P<p>Version:[ \t]*)(?P<v>\S+)', re.M),
         lambda m, v: f'{m.group("p")}{v}'),
    ],
    "xcconfig": [
        (re.compile(r'^(?P<p>[ \t]*MARKETING_VERSION[ \t]*=[ \t]*)(?P<v>\S+)[ \t]*$', re.M),
         lambda m, v: f'{m.group("p")}{v}'),
    ],
    "expo-config": [
        (re.compile(r'(?P<p>T3CODE_MOBILE_VERSION\s*\?\?\s*")(?P<v>[^"]+)(?P<s>")'),
         lambda m, v: f'{m.group("p")}{v}{m.group("s")}'),
    ],
}


def load_config() -> dict:
    return json.loads((ROOT / "apps.json").read_text())


def find_app(cfg: dict, app_id: str) -> dict:
    for app in cfg["apps"]:
        if app["id"] == app_id.lower():
            return app
    sys.exit(f"unknown app {app_id!r}; known: {', '.join(a['id'] for a in cfg['apps'])}")


def git(app: dict, *args: str) -> str:
    return subprocess.check_output(["git", "-C", str(ROOT / app["dir"]), *args], text=True).strip()


def read_version(text: str, kind: str) -> str:
    for regex, _ in PATTERNS[kind]:
        m = regex.search(text)
        if m:
            return m.group("v")
    raise ValueError(f"no version found for kind {kind}")


def upstream_base(app: dict, fetch: bool = True) -> str:
    if not app.get("upstream") or not app.get("upstreamBranch"):
        if app.get("baseVersion"):
            return str(app["baseVersion"])
        return re.sub(r"-[A-Za-z0-9_]+\.\d+$", "", current_version(app))
    branch = app["upstreamBranch"]
    if app.get("versionBase") == "upstream-tag":
        if fetch:
            subprocess.run(["git", "-C", str(ROOT / app["dir"]), "fetch", "-q", "upstream", "--tags"], check=True)
        for tag in git(app, "tag", "--list", "v*", "--sort=-v:refname").splitlines():
            m = re.fullmatch(r"v(\d+(?:\.\d+)+)", tag.strip())
            if m:
                return m.group(1)
        raise ValueError(f"{app['id']}: no matching upstream version tag")
    if fetch:
        subprocess.run(["git", "-C", str(ROOT / app["dir"]), "fetch", "-q", "upstream", branch], check=True)
    text = git(app, "show", f"upstream/{branch}:{app['versionFiles'][0]}")
    return read_version(text, app["versionKind"])


def current_version(app: dict) -> str:
    path = ROOT / app["dir"] / app["versionFiles"][0]
    return read_version(path.read_text(), app["versionKind"])


def release_exists(app: dict, version: str) -> bool:
    r = subprocess.run(["gh", "release", "view", f"v{version}", "-R", app["fork"]],
                       capture_output=True, text=True)
    return r.returncode == 0


def next_version(base: str, current: str, suffix: str, released: bool, force: bool) -> str:
    m = re.fullmatch(re.escape(base) + r"-" + re.escape(suffix) + r"\.(\d+)", current)
    if not m:
        return f"{base}-{suffix}.1"
    if not released and not force:
        return current
    return f"{base}-{suffix}.{int(m.group(1)) + 1}"


def write_version(app: dict, version: str) -> list[str]:
    changed = []
    for rel in app["versionFiles"]:
        path = ROOT / app["dir"] / rel
        text = path.read_text()
        new = text
        for regex, repl in PATTERNS[app["versionKind"]]:
            new = regex.sub(lambda m: repl(m, version), new)
        if new != text:
            path.write_text(new)
            changed.append(rel)
        elif read_version(text, app["versionKind"]) != version:
            raise RuntimeError(f"{rel}: version pattern not found")
    return changed


def cmd_status(cfg: dict) -> None:
    suffix = cfg["versionSuffix"]
    rows = [("app", "upstream base", "fork current", "released", "next bump")]
    for app in cfg["apps"]:
        base = upstream_base(app)
        cur = current_version(app)
        rel = release_exists(app, cur)
        rows.append((app["id"], base, cur, "yes" if rel else "no", next_version(base, cur, suffix, rel, False)))
    widths = [max(len(r[i]) for r in rows) for i in range(len(rows[0]))]
    for r in rows:
        print("  ".join(c.ljust(w) for c, w in zip(r, widths)))


def cmd_bump(cfg: dict, app: dict, commit: bool, force: bool) -> None:
    suffix = cfg["versionSuffix"]
    base = upstream_base(app)
    cur = current_version(app)
    rel = release_exists(app, cur)
    new = next_version(base, cur, suffix, rel, force)
    if new == cur:
        print(f"{app['id']}: {cur} is not released yet, keeping it (use --force to bump anyway)")
        return
    changed = write_version(app, new)
    print(f"{app['id']}: {cur} -> {new}  ({', '.join(changed)})")
    if commit:
        git(app, "add", "--", *changed)
        git(app, "commit", "-m", f"chore(version): {new}", "--", *changed)
        print(f"{app['id']}: committed on {git(app, 'branch', '--show-current')}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status")
    g = sub.add_parser("get")
    g.add_argument("app")
    b = sub.add_parser("bump")
    b.add_argument("app")
    b.add_argument("--commit", action="store_true", help="commit the version files in the fork")
    b.add_argument("--force", action="store_true", help="bump even if the current version is unreleased")
    args = parser.parse_args()
    cfg = load_config()
    if args.cmd == "status":
        cmd_status(cfg)
    elif args.cmd == "get":
        print(current_version(find_app(cfg, args.app)))
    else:
        cmd_bump(cfg, find_app(cfg, args.app), args.commit, args.force)


if __name__ == "__main__":
    main()
