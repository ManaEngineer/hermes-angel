#!/usr/bin/env python3
"""Download and cryptographically verify official Nous Hermes Light builds, pinned tools,
and optionally the base Ubuntu 24.04.5 LTS Desktop ISO.

By default, downloads exact pinned versions from <repo>/versions.json for reproducible builds.
Pass --latest to resolve the newest verified Hermes Light build + lockfile tools live from Nous.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "cache"
BUILD = ROOT / "build"
CACHE.mkdir(parents=True, exist_ok=True)

sys.path.insert(0, str(Path(__file__).resolve().parent))
from upstream_versions import VERSIONS_FILE, load_versions, resolve_latest, save_versions  # noqa: E402


def compute_hash(path: Path, algo: str) -> str:
    if algo == "sha512_b64":
        h = hashlib.sha512()
    elif algo == "sha256":
        h = hashlib.sha256()
    else:
        raise ValueError(f"Unsupported hash algorithm: {algo!r}")
    with path.open("rb") as f:
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
    if algo == "sha512_b64":
        return base64.b64encode(h.digest()).decode("ascii")
    return h.hexdigest()


def download_file(url: str, dest: Path) -> None:
    tmp = dest.with_suffix(dest.suffix + ".part")
    if tmp.exists():
        tmp.unlink()
    try:
        curl = shutil.which("curl.exe") or shutil.which("curl")
        if curl:
            cmd = [
                curl, "-fL",
                "--retry", "3",
                "--connect-timeout", "30",
                "--speed-time", "60",
                "--speed-limit", "1024",
                "-sS",
                "-o", str(tmp),
                url,
            ]
            res = subprocess.run(cmd, capture_output=True, text=True)
            if res.returncode != 0:
                raise RuntimeError(f"curl failed for {url}: {res.stderr.strip()}")
        else:
            req = urllib.request.Request(url, headers={"User-Agent": "hermes-angel-downloader/1.0"})
            with urllib.request.urlopen(req, timeout=120) as resp, tmp.open("wb") as out:
                shutil.copyfileobj(resp, out, length=1024 * 1024)
        if not tmp.is_file() or tmp.stat().st_size == 0:
            raise RuntimeError(f"Downloaded empty 0-byte file from {url}")
        tmp.replace(dest)
    except Exception:
        tmp.unlink(missing_ok=True)
        raise


def collect_assets(manifest: dict, with_ubuntu_iso: bool) -> list[tuple[str, str, str | None, str | None]]:
    assets: list[tuple[str, str, str | None, str | None]] = []

    for plat in ("win-x64", "win-arm64", "linux-x64", "linux-arm64", "mac-arm64"):
        info = manifest["hermes_light"]["assets"][plat]
        assets.append((info["filename"], info["url"], info.get("hash_algo"), info.get("hash")))

    for tool_key in ("cua_driver", "ripgrep"):
        for info in manifest["tools"][tool_key]["artifacts"].values():
            assets.append((info["filename"], info["url"], "sha256", info["sha256"]))

    if with_ubuntu_iso:
        iso = manifest["ubuntu_iso"]
        iso_sha = iso.get("sha256")
        assets.append((iso["filename"], iso["url"], "sha256" if iso_sha else None, iso_sha))

    return assets


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--with-ubuntu-iso",
        action="store_true",
        help="Also download the base Ubuntu Desktop ISO (~6.25 GB) needed to build the Rescue Live OS.",
    )
    parser.add_argument(
        "--latest",
        action="store_true",
        help="Resolve the newest verified Hermes Light release + lockfile tools live from Nous.",
    )
    parser.add_argument(
        "--channel",
        choices=["canary", "stable"],
        default=None,
        help="Release channel for --latest (requires --latest).",
    )
    parser.add_argument(
        "--update-versions",
        action="store_true",
        help="With --latest, also save the newly resolved release into versions.json.",
    )
    parser.add_argument(
        "--manifest",
        type=Path,
        default=VERSIONS_FILE,
        help="Path to versions manifest (default: versions.json).",
    )
    args = parser.parse_args(argv)

    if (args.channel or args.update_versions) and not args.latest:
        parser.error("--channel and --update-versions require --latest")

    manifest = load_versions(args.manifest)
    if args.latest:
        channel = args.channel or manifest.get("channel", "canary")
        print(f"[resolve] Querying Nous '{channel}' channel for newest verified Hermes Light build...")
        manifest = resolve_latest(channel=channel, base_manifest=manifest)
        BUILD.mkdir(parents=True, exist_ok=True)
        resolved_out = BUILD / "resolved-versions.json"
        save_versions(manifest, resolved_out)
        print(
            f"[resolve] Using {manifest['hermes_light']['tag']} "
            f"(commit {manifest['hermes_light']['commit'][:12]}, saved snapshot to {resolved_out})"
        )
        if args.update_versions:
            save_versions(manifest, args.manifest)
            print(f"[resolve] Updated {args.manifest}")
    else:
        print(f"[manifest] Using pinned {manifest['hermes_light']['tag']} from {args.manifest.name}")

    assets = collect_assets(manifest, with_ubuntu_iso=args.with_ubuntu_iso)

    failures = 0
    for name, url, algo, expected in assets:
        dest = CACHE / name
        if dest.is_file() and dest.stat().st_size > 0:
            if algo and expected:
                actual = compute_hash(dest, algo)
                if actual == expected:
                    print(f"[ok]   {name} (cached, {algo} verified)")
                    continue
                print(f"[warn] {name} hash mismatch in cache; re-downloading...")
                dest.unlink()
            else:
                print(f"[ok]   {name} (cached, {dest.stat().st_size:,} bytes)")
                continue

        print(f"[get]  {name} ...")
        try:
            download_file(url, dest)
            if algo and expected:
                actual = compute_hash(dest, algo)
                if actual != expected:
                    dest.unlink(missing_ok=True)
                    raise ValueError(f"Hash mismatch! expected={expected} actual={actual}")
                print(f"[ok]   {name} ({dest.stat().st_size:,} bytes, {algo} verified)")
            else:
                sha = compute_hash(dest, "sha256")
                print(f"[ok]   {name} ({dest.stat().st_size:,} bytes, sha256={sha[:16]}...)")
        except Exception as exc:
            print(f"[FAIL] {name}: {exc}", file=sys.stderr)
            failures += 1

    if failures:
        print(f"\nCompleted with {failures} failure(s).", file=sys.stderr)
        return 1
    print("\nAll assets downloaded and verified successfully!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
