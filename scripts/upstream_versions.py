#!/usr/bin/env python3
"""Load and resolve pinned/latest upstream Nous Hermes Light + tool versions.

Single source of truth for Hermes Angel builds:
  - Default mode reads <repo>/versions.json for reproducible builds.
  - --check / --write queries Nous's official release channel manifest
    (https://hermes-assets.nousresearch.com/releases/channels/<channel>.json)
    plus the exact matching commit's pm/lock.json in NousResearch/hermes-agent,
    verifies all 5 platform Hermes Light artifacts + tools exist, and updates versions.json.
  - Supports both canary and stable channels (including archiveRef / rc tags).
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import sys
from typing import Any
import urllib.error
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
VERSIONS_FILE = ROOT / "versions.json"
ASSETS_BASE = "https://hermes-assets.nousresearch.com"
USER_AGENT = "Hermes-Angel-Updater/1.0"

SAFE_TAG_RE = re.compile(r"^[A-Za-z0-9._+-]{1,128}$")
SAFE_COMMIT_RE = re.compile(r"^[0-9a-f]{40}$")
SAFE_BASENAME_RE = re.compile(r"^[A-Za-z0-9._+-]+$")


def _http_get_bytes(url: str, timeout: int = 20) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def _http_head_ok(url: str, timeout: int = 15) -> bool:
    req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return 200 <= resp.status < 400
    except urllib.error.HTTPError:
        return False


def _parse_electron_yml_appimage(yml_text: str) -> tuple[str | None, str | None]:
    """Extract paired (AppImage basename, sha512) from an electron-builder YAML manifest without PyYAML."""
    entries: list[dict[str, str]] = []
    cur: dict[str, str] | None = None
    for raw in yml_text.splitlines():
        m_url = re.match(r"^\s*-\s+url:\s*(\S+)\s*$", raw)
        if m_url:
            cur = {"url": m_url.group(1).strip("'\"")}
            entries.append(cur)
            continue
        if cur is not None:
            m_sha = re.match(r"^\s+sha512:\s*(\S+)\s*$", raw)
            if m_sha:
                cur["sha512"] = m_sha.group(1).strip("'\"")
                continue
            if raw and not raw[0].isspace():
                cur = None

    for entry in entries:
        fname = entry.get("url", "")
        sha = entry.get("sha512", "")
        if (
            fname
            and sha
            and Path(fname).name == fname
            and SAFE_BASENAME_RE.match(fname)
            and fname.endswith(".AppImage")
        ):
            return fname, sha
    return None, None


def derive_light_versions(tag: str, explicit_version: str | None = None) -> tuple[str, str]:
    """Derive (artifact_filename_version, display_version) from request.version or releaseTag.

    Examples:
      version="1.1.2+canary.20261231T064742Z" -> ("1.1.2_canary.20261231T064742Z", "1.1.2+canary.20261231T064742Z")
      version="1.1.3"                         -> ("1.1.3", "1.1.3")
      tag="canary.20261231T064742Z-v1.1.2"    -> ("1.1.2_canary.20261231T064742Z", "1.1.2+canary.20261231T064742Z")
      tag="v1.2.0"                            -> ("1.2.0", "1.2.0")
    """
    if explicit_version:
        disp = explicit_version.strip()
        return disp.replace("+", "_"), disp
    m = re.match(r"^([A-Za-z0-9.]+)-v([0-9]+\.[0-9]+\.[0-9]+.*)$", tag)
    if m:
        prefix, semver = m.group(1), m.group(2)
        return f"{semver}_{prefix}", f"{semver}+{prefix}"
    if tag.startswith("v"):
        semver = tag[1:]
        return semver, semver
    return tag, tag


def _url_basename(url: str) -> str:
    path = urllib.parse.urlparse(url).path
    name = Path(path).name
    if not name or not SAFE_BASENAME_RE.match(name):
        raise RuntimeError(f"Unsafe or malformed artifact URL filename: {url}")
    return name


def load_versions(path: Path = VERSIONS_FILE) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def save_versions(data: dict[str, Any], path: Path = VERSIONS_FILE) -> None:
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8", newline="\n")


def resolve_latest(channel: str = "canary", base_manifest: dict[str, Any] | None = None) -> dict[str, Any]:
    """Resolve the newest verified Hermes Light release + lockfile tools from Nous."""
    current = base_manifest if base_manifest is not None else load_versions()

    ch_url = f"{ASSETS_BASE}/releases/channels/{channel}.json"
    ch_data = json.loads(_http_get_bytes(ch_url).decode("utf-8"))
    head = ch_data.get("head") or {}
    manifest_key = (head.get("manifestKey") or "").lstrip("/")
    expected_sha = (head.get("sha256") or "").lower()
    if not manifest_key:
        raise RuntimeError(f"Channel '{channel}' manifest has no head.manifestKey: {ch_url}")

    build_bytes = _http_get_bytes(f"{ASSETS_BASE}/{manifest_key}")
    if expected_sha:
        actual_sha = hashlib.sha256(build_bytes).hexdigest().lower()
        if actual_sha != expected_sha:
            raise RuntimeError(
                f"Channel build.json SHA256 mismatch ({actual_sha} != {expected_sha})"
            )
    build_data = json.loads(build_bytes.decode("utf-8"))
    req_info = build_data.get("request") or {}
    tag = (req_info.get("releaseTag") or "").strip()
    archive_ref = (req_info.get("archiveRef") or tag).strip()
    commit = (req_info.get("commit") or "").strip().lower()
    explicit_ver = (req_info.get("version") or "").strip() or None

    if not SAFE_TAG_RE.match(tag) or not SAFE_TAG_RE.match(archive_ref) or not SAFE_COMMIT_RE.match(commit):
        raise RuntimeError(f"Invalid releaseTag/archiveRef/commit in {manifest_key}: tag={tag!r} ref={archive_ref!r} commit={commit!r}")

    file_ver, display_ver = derive_light_versions(tag, explicit_version=explicit_ver)

    # Probe archiveRef first (e.g. stable v1.1.3 artifacts live under releases/tag/rc.1-v1.1.3),
    # then fall back to releaseTag if different.
    candidate_refs = [archive_ref] if archive_ref == tag else [archive_ref, tag]
    base_url = f"{ASSETS_BASE}/releases/tag/{candidate_refs[0]}"
    for ref in candidate_refs:
        probe_base = f"{ASSETS_BASE}/releases/tag/{ref}"
        if _http_head_ok(f"{probe_base}/HermesLight-{file_ver}-win-x64.msix"):
            base_url = probe_base
            break

    # Pull official sha512 hashes from Light electron-builder YAML feeds when published
    yml_hashes: dict[str, tuple[str | None, str | None]] = {}
    for plat, candidates in [
        ("linux-x64", [f"light-{channel}-linux.yml", "light-linux.yml", "light-stable-linux.yml"]),
        ("linux-arm64", [f"light-{channel}-linux-arm64.yml", "light-linux-arm64.yml", "light-stable-linux-arm64.yml"]),
    ]:
        for yml_name in candidates:
            try:
                yml_txt = _http_get_bytes(f"{base_url}/{yml_name}", timeout=15).decode("utf-8")
                yml_file, yml_sha = _parse_electron_yml_appimage(yml_txt)
                if yml_file and yml_sha:
                    yml_hashes[plat] = (yml_file, yml_sha)
                    break
            except Exception:
                continue

    expected_suffixes = {
        "win-x64": f"HermesLight-{file_ver}-win-x64.msix",
        "win-arm64": f"HermesLight-{file_ver}-win-arm64.msix",
        "linux-x64": yml_hashes.get("linux-x64", (None, None))[0] or f"HermesLight-{file_ver}-linux-x86_64.AppImage",
        "linux-arm64": yml_hashes.get("linux-arm64", (None, None))[0] or f"HermesLight-{file_ver}-linux-arm64.AppImage",
        "mac-arm64": f"HermesLight-{file_ver}-mac-arm64.zip",
    }

    assets: dict[str, dict[str, Any]] = {}
    missing_assets: list[str] = []
    for plat, fname in expected_suffixes.items():
        url = f"{base_url}/{fname}"
        if not _http_head_ok(url):
            missing_assets.append(f"{plat}: {url}")
        sha512_val = yml_hashes.get(plat, (None, None))[1]
        assets[plat] = {
            "filename": fname,
            "url": url,
            "hash_algo": "sha512_b64" if sha512_val else None,
            "hash": sha512_val,
        }

    if missing_assets:
        raise RuntimeError(
            f"Release '{tag}' on channel '{channel}' is missing Hermes Light artifact(s):\n  "
            + "\n  ".join(missing_assets)
        )

    # Fetch exact matching pm/lock.json at the release commit for git, cua-driver, ripgrep
    lock_url = f"https://raw.githubusercontent.com/NousResearch/hermes-agent/{commit}/pm/lock.json"
    lock = json.loads(_http_get_bytes(lock_url).decode("utf-8"))
    pkgs = lock.get("packages")
    if not isinstance(pkgs, dict):
        raise RuntimeError(f"Unexpected pm/lock.json structure at {lock_url}")

    def _tool_entry(
        pkg_name: str,
        plat_map: dict[str, tuple[str, str]],
        include_url: bool = True,
    ) -> dict[str, Any]:
        if pkg_name not in pkgs or "artifacts" not in pkgs[pkg_name]:
            raise RuntimeError(f"Missing package '{pkg_name}' in pm/lock.json")
        pkg = pkgs[pkg_name]
        ver = str(pkg.get("version") or "").strip()
        if not ver or not SAFE_BASENAME_RE.match(ver):
            raise RuntimeError(f"Invalid version for '{pkg_name}' in pm/lock.json: {ver!r}")
        out_arts: dict[str, dict[str, Any]] = {}
        for our_plat, (lock_plat, req_ext) in plat_map.items():
            if lock_plat not in pkg["artifacts"]:
                raise RuntimeError(f"Missing '{pkg_name}' artifact '{lock_plat}' in pm/lock.json")
            art = pkg["artifacts"][lock_plat]
            sha = str(art.get("sha256") or "").lower()
            if not re.match(r"^[0-9a-f]{64}$", sha):
                raise RuntimeError(f"Invalid sha256 for {pkg_name}/{lock_plat}: {sha!r}")
            if include_url:
                url = str(art.get("url") or "")
                fname = _url_basename(url)
                if req_ext and not fname.endswith(req_ext):
                    raise RuntimeError(f"Unexpected extension for {pkg_name}/{our_plat}: {fname} (expected {req_ext})")
                if not _http_head_ok(url):
                    raise RuntimeError(f"Tool URL unreachable ({pkg_name}/{our_plat}): {url}")
                out_arts[our_plat] = {"filename": fname, "url": url, "sha256": sha}
            else:
                out_arts[our_plat] = {"sha256": sha}
        return {"version": ver, "artifacts": out_arts}

    tools = {
        "git": _tool_entry(
            "git",
            {"win-x64": ("win32-x64", ""), "win-arm64": ("win32-arm64", "")},
            include_url=False,
        ),
        "cua_driver": _tool_entry(
            "cua-driver",
            {
                "win-x64": ("win32-x64", ".zip"),
                "win-arm64": ("win32-arm64", ".zip"),
                "linux-x64": ("linux-x64", ".tar.gz"),
                "linux-arm64": ("linux-arm64", ".tar.gz"),
                "mac-arm64": ("darwin-arm64", ".tar.gz"),
            },
        ),
        "ripgrep": _tool_entry(
            "ripgrep",
            {
                "win-x64": ("win32-x64", ".zip"),
                "linux-x64": ("linux-x64-musl", ".tar.gz"),
                "linux-arm64": ("linux-arm64-musl", ".tar.gz"),
                "mac-arm64": ("darwin-arm64", ".tar.gz"),
            },
        ),
    }

    return {
        "schema_version": 1,
        "channel": channel,
        "hermes_light": {
            "tag": tag,
            "version": file_ver,
            "display_version": display_ver,
            "commit": commit,
            "base_url": base_url,
            "assets": assets,
        },
        "tools": tools,
        "ubuntu_iso": current["ubuntu_iso"],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Inspect or update Hermes Angel upstream versions.json")
    parser.add_argument("--channel", choices=["canary", "stable"], default=None, help="Release channel (default: from versions.json)")
    parser.add_argument("--check", action="store_true", help="Query Nous release feed and compare against versions.json")
    parser.add_argument("--write", action="store_true", help="Update versions.json when a newer upstream release is verified")
    parser.add_argument("--github-output", type=Path, default=None, help="Optional GitHub Actions GITHUB_OUTPUT file")
    args = parser.parse_args()

    current = load_versions()
    channel = args.channel or current.get("channel", "canary")

    if not args.check and not args.write:
        print(json.dumps(current, indent=2))
        return 0

    resolved = resolve_latest(channel=channel, base_manifest=current)
    changed = resolved != current
    old_tag = current["hermes_light"]["tag"]
    new_tag = resolved["hermes_light"]["tag"]
    new_commit = resolved["hermes_light"]["commit"]

    if changed:
        print(f"[UPDATE AVAILABLE] {old_tag} -> {new_tag} (commit {new_commit[:12]}, channel={channel})")
        if args.write:
            save_versions(resolved)
            print(f"[WRITTEN] Updated {VERSIONS_FILE}")
    else:
        print(f"[UP TO DATE] {old_tag} (channel={channel})")

    if args.github_output:
        for val in (old_tag, new_tag, new_commit, channel):
            if "\n" in val or "\r" in val:
                raise RuntimeError("Refusing to write newline into GITHUB_OUTPUT")
        with args.github_output.open("a", encoding="utf-8") as fh:
            fh.write(f"changed={'true' if changed else 'false'}\n")
            fh.write(f"old_tag={old_tag}\n")
            fh.write(f"new_tag={new_tag}\n")
            fh.write(f"new_commit={new_commit}\n")
            fh.write(f"channel={channel}\n")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
