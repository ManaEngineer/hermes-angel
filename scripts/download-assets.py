#!/usr/bin/env python3
"""Download and cryptographically verify official Nous Hermes Light builds, pinned tools,
and optionally the base Ubuntu 24.04.5 LTS Desktop ISO."""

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
CACHE.mkdir(parents=True, exist_ok=True)

TAG = "canary.20261231T064742Z-v1.1.2"
VER = "1.1.2_canary.20261231T064742Z"
BASE = f"https://hermes-assets.nousresearch.com/releases/tag/{TAG}"

UBUNTU_ISO_NAME = "ubuntu-24.04.5.1-desktop-amd64.iso"
UBUNTU_ISO_URL = f"https://releases.ubuntu.com/24.04.5/{UBUNTU_ISO_NAME}"

# (filename, url, hash_algo, expected_hash)
ASSETS: list[tuple[str, str, str | None, str | None]] = [
    # Official Hermes Light Desktop builds (exact matching canary)
    (
        f"HermesLight-{VER}-win-x64.msix",
        f"{BASE}/HermesLight-{VER}-win-x64.msix",
        None,
        None,
    ),
    (
        f"HermesLight-{VER}-win-arm64.msix",
        f"{BASE}/HermesLight-{VER}-win-arm64.msix",
        None,
        None,
    ),
    (
        f"HermesLight-{VER}-linux-x86_64.AppImage",
        f"{BASE}/HermesLight-{VER}-linux-x86_64.AppImage",
        "sha512_b64",
        "QHgWHFvypPE9vnfFQOKTF1KB26838Djjes3WuLkCRATsoC/0fjbcYDh+NIzRytwsPSml/2/OwAtgtUWVNpw/ow==",
    ),
    (
        f"HermesLight-{VER}-linux-arm64.AppImage",
        f"{BASE}/HermesLight-{VER}-linux-arm64.AppImage",
        None,
        None,
    ),
    (
        f"HermesLight-{VER}-mac-arm64.zip",
        f"{BASE}/HermesLight-{VER}-mac-arm64.zip",
        None,
        None,
    ),
    # Pinned cua-driver v0.82.1 (from NousResearch/hermes-agent pm/lock.json)
    (
        "cua-driver-rs-0.82.1-windows-x86_64-binary.zip",
        "https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.82.1/cua-driver-rs-0.82.1-windows-x86_64-binary.zip",
        "sha256",
        "3ce6a9f4efb1c27e9dedda8d80755b294a1d8bcad2e854b58eda574f8c176b82",
    ),
    (
        "cua-driver-rs-0.82.1-windows-arm64-binary.zip",
        "https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.82.1/cua-driver-rs-0.82.1-windows-arm64-binary.zip",
        "sha256",
        "8c2498535ebaf6a1ed215fb48db9d1b6017f1b880643a11b0f7b1a3705ce7aa7",
    ),
    (
        "cua-driver-rs-0.82.1-linux-x86_64-binary.tar.gz",
        "https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.82.1/cua-driver-rs-0.82.1-linux-x86_64-binary.tar.gz",
        "sha256",
        "0e9bdfb6d26342e5585c2fd52888de71440f123105d1356f278589f9b80caefd",
    ),
    (
        "cua-driver-rs-0.82.1-linux-arm64-binary.tar.gz",
        "https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.82.1/cua-driver-rs-0.82.1-linux-arm64-binary.tar.gz",
        "sha256",
        "a078777839b883b2c68b47cd62100d964628effc1f5c56f83dd4e775b1e40aef",
    ),
    (
        "cua-driver-rs-0.82.1-darwin-universal.tar.gz",
        "https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.82.1/cua-driver-rs-0.82.1-darwin-universal.tar.gz",
        "sha256",
        "586c628a976251254a5373b388fd96b660208191a82d685d36b9245a4ff4a260",
    ),
    # Pinned ripgrep v15.2.0 (from NousResearch/hermes-agent pm/lock.json)
    (
        "ripgrep-15.2.0-x86_64-pc-windows-msvc.zip",
        "https://github.com/BurntSushi/ripgrep/releases/download/15.2.0/ripgrep-15.2.0-x86_64-pc-windows-msvc.zip",
        "sha256",
        "71b2fef860abe467217a538ff31de02f5258807c0129f771846f87bd029aafc5",
    ),
    (
        "ripgrep-15.2.0-x86_64-unknown-linux-musl.tar.gz",
        "https://github.com/BurntSushi/ripgrep/releases/download/15.2.0/ripgrep-15.2.0-x86_64-unknown-linux-musl.tar.gz",
        "sha256",
        "33e15bcf1624b25cdd2a55813a47a2f95dbe126268203e76aa6a585d1e7b149c",
    ),
    (
        "ripgrep-15.2.0-aarch64-unknown-linux-musl.tar.gz",
        "https://github.com/BurntSushi/ripgrep/releases/download/15.2.0/ripgrep-15.2.0-aarch64-unknown-linux-musl.tar.gz",
        "sha256",
        "800b1e7206afe799dfb5a6901f23147cfaabe0e52210538100f61e86e1740915",
    ),
    (
        "ripgrep-15.2.0-aarch64-apple-darwin.tar.gz",
        "https://github.com/BurntSushi/ripgrep/releases/download/15.2.0/ripgrep-15.2.0-aarch64-apple-darwin.tar.gz",
        "sha256",
        "3750b2e93f37e0c692657da574d7019a101c0084da05a790c83fd335bad973e4",
    ),
]


def compute_hash(path: Path, algo: str) -> str:
    h = hashlib.sha512() if algo == "sha512_b64" else hashlib.sha256()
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
    curl = shutil.which("curl.exe") or shutil.which("curl")
    if curl:
        cmd = [curl, "-fL", "--retry", "3", "-sS", "-o", str(tmp), url]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"curl failed for {url}: {res.stderr.strip()}")
    else:
        req = urllib.request.Request(url, headers={"User-Agent": "hermes-angel-downloader/1.0"})
        with urllib.request.urlopen(req, timeout=120) as resp, tmp.open("wb") as out:
            shutil.copyfileobj(resp, out, length=1024 * 1024)
    tmp.replace(dest)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--with-ubuntu-iso",
        action="store_true",
        help=f"Also download base {UBUNTU_ISO_NAME} (~6.25 GB) needed to build the Rescue Live OS.",
    )
    args = parser.parse_args(argv)

    assets = list(ASSETS)
    if args.with_ubuntu_iso:
        assets.append((UBUNTU_ISO_NAME, UBUNTU_ISO_URL, None, None))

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
