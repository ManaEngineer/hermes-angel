#!/usr/bin/env python3
"""Build the complete cross-platform portable Hermes Angel staging tree.

Stages into <repo>/build/portable-stage/:
  - Root launchers (Launch-Hermes-Angel.bat, -Admin.bat, -SafeGPU.bat, Run-Quick-Triage.bat, .sh, .command)
  - README-HERMES-ANGEL.md
  - HermesAngel/bin/{win-x64,win-arm64,linux-x64,linux-arm64,mac-arm64}
  - HermesAngel/data/hermes-home/ (shared across all platforms)
  - HermesAngel/data/user-data/<platform>/ (isolated Electron state + pre-staged light-tools + light-ripgrep)
  - HermesAngel/tools/{linux-x64,linux-arm64,mac-arm64}/ (exFAT-safe staged tool archives/binaries)
  - HermesAngel/diagnostics/ (Windows, Linux, macOS triage + Live Rescue helper)
  - HermesAngel/skills/hermes-angel-troubleshooter/SKILL.md
"""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import zipfile

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "cache"
SRC = ROOT / "src"
STAGE = ROOT / "build" / "portable-stage"
ANGEL = STAGE / "HermesAngel"

VER = "1.1.2_canary.20261231T064742Z"
TAG = "canary.20261231T064742Z-v1.1.2"
GIT_VER = "2.56.1+1"
CUA_VER = "0.82.1"
RG_VER = "15.2.0"

GIT_SHA256 = {
    "win-x64": "9dd04a608ceb5f6ab32a73709e0ecb159d211da71b697c45ff81f6dd0c6b49c7",
    "win-arm64": "0dca0d9f760924a7e6752235d7dd6eb1a9b508ee714b6ed15d89252e5a58c5c9",
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
    return h.hexdigest()


def copy_lf(src: Path, dst: Path) -> None:
    """Copy a text script forcing LF line endings (critical for Linux/macOS/Git Bash)."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    text = src.read_text(encoding="utf-8").replace("\r\n", "\n")
    dst.write_bytes(text.encode("utf-8"))


def copy_crlf(src: Path, dst: Path) -> None:
    """Copy a Windows batch file forcing CRLF line endings."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    text = src.read_text(encoding="utf-8").replace("\r\n", "\n").replace("\n", "\r\n")
    dst.write_bytes(text.encode("utf-8"))


def extract_zip(archive: Path, dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive, "r") as z:
        z.extractall(dest)


def extract_targz_single_bin(archive: Path, target_name: str, dst_file: Path) -> None:
    dst_file.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive, "r:gz") as tf:
        for member in tf.getmembers():
            if member.isfile() and Path(member.name).name == target_name:
                f = tf.extractfile(member)
                assert f is not None
                dst_file.write_bytes(f.read())
                return
    raise FileNotFoundError(f"{target_name} not found in {archive}")


def extract_zip_single_bin(archive: Path, target_name: str, dst_file: Path) -> None:
    dst_file.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive, "r") as z:
        for name in z.namelist():
            if not name.endswith("/") and Path(name).name == target_name:
                dst_file.write_bytes(z.read(name))
                return
    raise FileNotFoundError(f"{target_name} not found in {archive}")


def extract_portable_git_win_x64(sfx: Path, dest: Path) -> None:
    if (dest / "bin" / "bash.exe").is_file() and (dest / "cmd" / "git.exe").is_file():
        print(f"  [ok] PortableGit x64 already unpacked at {dest}")
        return
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    # Copy to .exe in temp because Windows refuses to execute .sfx extension directly
    tmp_exe = ROOT / "build" / "tmp-portable-git-x64.exe"
    shutil.copy2(sfx, tmp_exe)
    try:
        print(f"  [unpack] Running PortableGit x64 SFX -> {dest} ...")
        res = subprocess.run([str(tmp_exe), f"-o{dest}", "-y"], check=True)
        assert res.returncode == 0
    finally:
        tmp_exe.unlink(missing_ok=True)
    assert (dest / "bin" / "bash.exe").is_file() and (dest / "cmd" / "git.exe").is_file()


def extract_portable_git_win_arm64(sfx: Path, dest: Path) -> None:
    if (dest / "bin" / "bash.exe").is_file() and (dest / "cmd" / "git.exe").is_file():
        print(f"  [ok] PortableGit arm64 already unpacked at {dest}")
        return
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    # Extract 7z SFX archive cleanly inside Docker hermes-angel-builder (works cross-arch!)
    rel_sfx = sfx.relative_to(ROOT).as_posix()
    rel_dst = dest.relative_to(ROOT).as_posix()
    print(f"  [unpack] Extracting PortableGit arm64 via Docker 7z -> {dest} ...")
    subprocess.run(
        [
            "docker",
            "run",
            "--rm",
            "-v",
            f"{ROOT.as_posix()}:/work",
            "hermes-angel-builder",
            "7z",
            "x",
            "-y",
            f"-o/work/{rel_dst}",
            f"/work/{rel_sfx}",
        ],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    assert (dest / "bin" / "bash.exe").is_file() and (dest / "cmd" / "git.exe").is_file()


def stage_windows(arch: str) -> None:
    print(f"\n=== Staging Windows ({arch}) ===")
    msix = CACHE / f"HermesLight-{VER}-{arch}.msix"
    bin_dir = ANGEL / "bin" / arch
    stamp_file = bin_dir / "app" / "resources" / "install-stamp.json"
    current_tag = None
    if stamp_file.is_file():
        try:
            current_tag = json.loads(stamp_file.read_text(encoding="utf-8")).get("tag")
        except Exception:
            current_tag = None
    if not (bin_dir / "app" / "hermes-light-canary.exe").is_file() or current_tag != TAG:
        if bin_dir.exists():
            shutil.rmtree(bin_dir)
        print(f"  [extract] {msix.name} -> {bin_dir}")
        extract_zip(msix, bin_dir)
    else:
        print(f"  [ok] {arch} app ({TAG}) already extracted")

    # Verify bundled portable-git.sfx hash
    sfx = bin_dir / "app" / "resources" / "portable-git.sfx"
    actual_sha = sha256_file(sfx)
    expected_sha = GIT_SHA256[arch]
    if actual_sha != expected_sha:
        raise ValueError(f"{arch} portable-git.sfx SHA256 mismatch: {actual_sha} != {expected_sha}")
    print(f"  [ok] Verified portable-git.sfx SHA256 ({actual_sha[:16]}...)")

    # Prepare isolated userData with plain-text token policy (portable across PCs)
    ud = ANGEL / "data" / "user-data" / arch
    ud.mkdir(parents=True, exist_ok=True)
    policy = ud / "secure-token-storage.json"
    if not policy.exists():
        policy.write_text(json.dumps({"on": False, "migrated": True}), encoding="utf-8")

    # Pre-unpack PortableGit into <userData>/light-tools/git-2.56.1+1/
    git_dest = ud / "light-tools" / f"git-{GIT_VER}"
    if arch == "win-x64" and sys.platform == "win32":
        extract_portable_git_win_x64(sfx, git_dest)
    else:
        extract_portable_git_win_arm64(sfx, git_dest)

    # Pre-stage cua-driver into <userData>/light-tools/cua-driver-0.82.1/
    cua_arch = "x86_64" if arch == "win-x64" else "arm64"
    cua_zip = CACHE / f"cua-driver-rs-{CUA_VER}-windows-{cua_arch}-binary.zip"
    cua_dest = ud / "light-tools" / f"cua-driver-{CUA_VER}"
    if not (cua_dest / "cua-driver.exe").is_file():
        print(f"  [stage] cua-driver {CUA_VER} ({arch}) -> {cua_dest}")
        extract_zip(cua_zip, cua_dest)
        assert (cua_dest / "cua-driver.exe").is_file()
    else:
        print(f"  [ok] cua-driver {arch} already staged")

    # Pre-stage verified light-ripgrep for win-x64 (Light skips win-arm64 ripgrep by design)
    if arch == "win-x64":
        rg_zip = CACHE / f"ripgrep-{RG_VER}-x86_64-pc-windows-msvc.zip"
        rg_dest = ud / "light-ripgrep"
        rg_dest.mkdir(parents=True, exist_ok=True)
        shutil.copy2(rg_zip, rg_dest / "archive")
        extract_zip_single_bin(rg_zip, "rg.exe", rg_dest / "rg.exe")
        print(f"  [ok] Verified light-ripgrep {RG_VER} staged for {arch}")


def stage_linux(arch: str) -> None:
    print(f"\n=== Staging Linux ({arch}) ===")
    if arch == "linux-x64":
        src_app = CACHE / f"HermesLight-{VER}-linux-x86_64.AppImage"
        dst_name = "HermesLight-x86_64.AppImage"
        cua_tar = CACHE / f"cua-driver-rs-{CUA_VER}-linux-x86_64-binary.tar.gz"
        rg_tar = CACHE / f"ripgrep-{RG_VER}-x86_64-unknown-linux-musl.tar.gz"
    else:
        src_app = CACHE / f"HermesLight-{VER}-linux-arm64.AppImage"
        dst_name = "HermesLight-arm64.AppImage"
        cua_tar = CACHE / f"cua-driver-rs-{CUA_VER}-linux-arm64-binary.tar.gz"
        rg_tar = CACHE / f"ripgrep-{RG_VER}-aarch64-unknown-linux-musl.tar.gz"

    bin_dir = ANGEL / "bin" / arch
    bin_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src_app, bin_dir / dst_name)
    print(f"  [ok] Copied {dst_name}")

    # Stage exFAT-safe tools under HermesAngel/tools/<arch>/ (for launch-linux.sh to chmod +x in /tmp)
    cua_tool = ANGEL / "tools" / arch / f"cua-driver-{CUA_VER}" / "cua-driver"
    extract_targz_single_bin(cua_tar, "cua-driver", cua_tool)
    rg_tool = ANGEL / "tools" / arch / f"ripgrep-{RG_VER}" / "rg"
    extract_targz_single_bin(rg_tar, "rg", rg_tool)

    # Also pre-populate isolated userData policy + light-ripgrep archive
    ud = ANGEL / "data" / "user-data" / arch
    ud.mkdir(parents=True, exist_ok=True)
    policy = ud / "secure-token-storage.json"
    if not policy.exists():
        policy.write_text(json.dumps({"on": False, "migrated": True}), encoding="utf-8")
    # Also stage light-tools & light-ripgrep in userData so Linux on exec-capable FS detects natively
    cua_ud_dir = ud / "light-tools" / f"cua-driver-{CUA_VER}"
    cua_ud_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(cua_tool, cua_ud_dir / "cua-driver")
    rg_ud = ud / "light-ripgrep"
    rg_ud.mkdir(parents=True, exist_ok=True)
    shutil.copy2(rg_tar, rg_ud / "archive")
    shutil.copy2(rg_tool, rg_ud / "rg")
    print(f"  [ok] Staged cua-driver {CUA_VER} and ripgrep {RG_VER} for {arch}")


def stage_macos() -> None:
    print("\n=== Staging macOS (mac-arm64) ===")
    bin_dir = ANGEL / "bin" / "mac-arm64"
    bin_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(CACHE / f"HermesLight-{VER}-mac-arm64.zip", bin_dir / "HermesLight-mac-arm64.zip")

    tools_dir = ANGEL / "tools" / "mac-arm64"
    tools_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(CACHE / f"cua-driver-rs-{CUA_VER}-darwin-universal.tar.gz", tools_dir / f"cua-driver-rs-{CUA_VER}-darwin-universal.tar.gz")
    shutil.copy2(CACHE / f"ripgrep-{RG_VER}-aarch64-apple-darwin.tar.gz", tools_dir / f"ripgrep-{RG_VER}-aarch64-apple-darwin.tar.gz")

    ud = ANGEL / "data" / "user-data" / "mac-arm64"
    ud.mkdir(parents=True, exist_ok=True)
    policy = ud / "secure-token-storage.json"
    if not policy.exists():
        policy.write_text(json.dumps({"on": False, "migrated": True}), encoding="utf-8")
    print("  [ok] Staged macOS ARM64 bundle zip + cua-driver + ripgrep archives")


def stage_common() -> None:
    print("\n=== Staging Launchers, Diagnostics, Shared HERMES_HOME & Skills ===")
    STAGE.mkdir(parents=True, exist_ok=True)
    (ANGEL / "data" / "hermes-home").mkdir(parents=True, exist_ok=True)
    (ANGEL / "data" / "tmp").mkdir(parents=True, exist_ok=True)
    (ANGEL / "reports").mkdir(parents=True, exist_ok=True)

    # Clean, unmistakable USB root: one launcher per OS (Windows, macOS, Linux) + HermesAngel/
    copy_crlf(SRC / "launchers" / "Hermes-Angel-Windows.bat", STAGE / "Hermes-Angel-Windows.bat")
    copy_lf(SRC / "launchers" / "Hermes-Angel-Linux.sh", STAGE / "Hermes-Angel-Linux.sh")
    copy_lf(SRC / "launchers" / "Hermes-Angel-macOS.command", STAGE / "Hermes-Angel-macOS.command")

    # Advanced launchers & docs tucked cleanly inside HermesAngel/Advanced/
    adv_dir = ANGEL / "Advanced"
    adv_dir.mkdir(parents=True, exist_ok=True)
    copy_crlf(SRC / "launchers" / "advanced" / "Launch-Admin.bat", adv_dir / "Launch-Admin.bat")
    copy_crlf(SRC / "launchers" / "advanced" / "Launch-SafeGPU.bat", adv_dir / "Launch-SafeGPU.bat")
    copy_crlf(SRC / "launchers" / "advanced" / "Run-Quick-Triage.bat", adv_dir / "Run-Quick-Triage.bat")
    shutil.copy2(SRC / "README-USB.md", ANGEL / "README.md")

    # Internal launchers
    shutil.copy2(SRC / "launchers" / "launch-win.ps1", ANGEL / "launch-win.ps1")

    # Diagnostics
    diag_dir = ANGEL / "diagnostics"
    diag_bin_win = diag_dir / "bin-win"
    diag_dir.mkdir(parents=True, exist_ok=True)
    diag_bin_win.mkdir(parents=True, exist_ok=True)
    shutil.copy2(SRC / "diagnostics" / "angel-diag.ps1", diag_dir / "angel-diag.ps1")
    copy_lf(SRC / "diagnostics" / "angel-diag.sh", diag_dir / "angel-diag.sh")
    copy_lf(SRC / "diagnostics" / "angel-rescue.sh", diag_dir / "angel-rescue.sh")
    copy_crlf(SRC / "launchers" / "angel-diag.cmd", diag_bin_win / "angel-diag.cmd")
    copy_lf(SRC / "launchers" / "angel-diag-win.sh", diag_bin_win / "angel-diag")

    # Agent troubleshooting skill
    skill_dst = ANGEL / "skills" / "hermes-angel-troubleshooter" / "SKILL.md"
    skill_dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(SRC / "skills" / "hermes-angel-troubleshooter" / "SKILL.md", skill_dst)

    # Manifest / version metadata
    manifest = {
        "product": "Hermes Angel",
        "upstream": "NousResearch/hermes-agent (Hermes Light)",
        "tag": TAG,
        "version": VER,
        "tools": {
            "git": GIT_VER,
            "cua_driver": CUA_VER,
            "ripgrep": RG_VER,
        },
        "platforms": ["win-x64", "win-arm64", "linux-x64", "linux-arm64", "mac-arm64", "live-rescue-x86_64"],
    }
    (ANGEL / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print("  [ok] Staged launchers, diagnostics, skill, and manifest.json")


def main() -> int:
    stage_common()
    stage_windows("win-x64")
    stage_windows("win-arm64")
    stage_linux("linux-x64")
    stage_linux("linux-arm64")
    stage_macos()
    print("\nPortable Hermes Angel stage built cleanly at:", STAGE)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
