#!/usr/bin/env python3
"""Build the complete cross-platform portable Hermes Angel staging tree.

Reads exact versions and artifact filenames from <repo>/versions.json (or --manifest).
Stages into <repo>/build/portable-stage/:
  - Clean 4-item USB root (Hermes-Angel-Windows.bat, Hermes-Angel-macOS.command, Hermes-Angel-Linux.sh, HermesAngel/)
  - HermesAngel/Advanced/ (Launch-Admin.bat, Launch-SafeGPU.bat, Run-Quick-Triage.bat)
  - HermesAngel/bin/{win-x64,win-arm64,linux-x64,linux-arm64,mac-arm64}
  - HermesAngel/data/hermes-home/ (shared across all platforms)
  - HermesAngel/data/user-data/<platform>/ (isolated Electron state + pre-staged light-tools + light-ripgrep)
  - HermesAngel/tools/{linux-x64,linux-arm64,mac-arm64}/ (exFAT-safe staged tool archives/binaries)
  - HermesAngel/diagnostics/ (Windows, Linux, macOS triage + Live Rescue helper)
  - HermesAngel/skills/hermes-angel-troubleshooter/SKILL.md
"""

from __future__ import annotations

import argparse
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

sys.path.insert(0, str(Path(__file__).resolve().parent))
from upstream_versions import VERSIONS_FILE, load_versions  # noqa: E402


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


def find_windows_light_exe(app_dir: Path) -> Path | None:
    """Find Hermes Light Windows executable regardless of canary vs stable naming."""
    if not app_dir.is_dir():
        return None
    for pat in ("hermes-light*.exe", "Hermes Light*.exe", "HermesLight*.exe"):
        matches = sorted(app_dir.glob(pat))
        if matches:
            return matches[0]
    return None


def prune_stale_dirs(parent: Path, prefix: str, keep_name: str) -> None:
    if not parent.is_dir():
        return
    for entry in parent.iterdir():
        if entry.is_dir() and entry.name.startswith(prefix) and entry.name != keep_name:
            shutil.rmtree(entry)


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
    docker_cmd = ["docker", "run", "--rm"]
    if sys.platform.startswith("linux") and hasattr(os, "getuid"):
        docker_cmd += ["-u", f"{os.getuid()}:{os.getgid()}"]
    docker_cmd += [
        "-v",
        f"{ROOT.as_posix()}:/work",
        "hermes-angel-builder",
        "7z",
        "x",
        "-y",
        f"-o/work/{rel_dst}",
        f"/work/{rel_sfx}",
    ]
    subprocess.run(docker_cmd, check=True, stdout=subprocess.DEVNULL)
    assert (dest / "bin" / "bash.exe").is_file() and (dest / "cmd" / "git.exe").is_file()


def stage_windows(arch: str, manifest: dict) -> None:
    print(f"\n=== Staging Windows ({arch}) ===")
    hl = manifest["hermes_light"]
    tag = hl["tag"]
    msix = CACHE / hl["assets"][arch]["filename"]
    git_ver = manifest["tools"]["git"]["version"]
    git_sha = manifest["tools"]["git"]["artifacts"][arch]["sha256"]
    cua_ver = manifest["tools"]["cua_driver"]["version"]
    cua_zip = CACHE / manifest["tools"]["cua_driver"]["artifacts"][arch]["filename"]
    rg_ver = manifest["tools"]["ripgrep"]["version"]

    bin_dir = ANGEL / "bin" / arch
    stamp_file = bin_dir / "app" / "resources" / "install-stamp.json"
    current_tag = None
    if stamp_file.is_file():
        try:
            current_tag = json.loads(stamp_file.read_text(encoding="utf-8")).get("tag")
        except Exception:
            current_tag = None
    if find_windows_light_exe(bin_dir / "app") is None or current_tag != tag:
        if bin_dir.exists():
            shutil.rmtree(bin_dir)
        print(f"  [extract] {msix.name} -> {bin_dir}")
        extract_zip(msix, bin_dir)
        assert find_windows_light_exe(bin_dir / "app") is not None, f"Missing Hermes Light exe in {bin_dir}"
    else:
        print(f"  [ok] {arch} app ({tag}) already extracted")

    # Verify bundled portable-git.sfx hash
    sfx = bin_dir / "app" / "resources" / "portable-git.sfx"
    actual_sha = sha256_file(sfx)
    if actual_sha != git_sha:
        raise ValueError(f"{arch} portable-git.sfx SHA256 mismatch: {actual_sha} != {git_sha}")
    print(f"  [ok] Verified portable-git.sfx SHA256 ({actual_sha[:16]}...)")

    # Prepare isolated userData with plain-text token policy (portable across PCs)
    ud = ANGEL / "data" / "user-data" / arch
    ud.mkdir(parents=True, exist_ok=True)
    policy = ud / "secure-token-storage.json"
    if not policy.exists():
        policy.write_text(json.dumps({"on": False, "migrated": True}), encoding="utf-8")

    # Pre-unpack PortableGit into <userData>/light-tools/git-<GIT_VER>/
    lt_root = ud / "light-tools"
    git_dest = lt_root / f"git-{git_ver}"
    prune_stale_dirs(lt_root, "git-", git_dest.name)
    if arch == "win-x64" and sys.platform == "win32":
        extract_portable_git_win_x64(sfx, git_dest)
    else:
        extract_portable_git_win_arm64(sfx, git_dest)

    # Pre-stage cua-driver into <userData>/light-tools/cua-driver-<CUA_VER>/
    cua_dest = lt_root / f"cua-driver-{cua_ver}"
    prune_stale_dirs(lt_root, "cua-driver-", cua_dest.name)
    if not (cua_dest / "cua-driver.exe").is_file():
        print(f"  [stage] cua-driver {cua_ver} ({arch}) -> {cua_dest}")
        extract_zip(cua_zip, cua_dest)
        assert (cua_dest / "cua-driver.exe").is_file()
    else:
        print(f"  [ok] cua-driver {cua_ver} ({arch}) already staged")

    # Pre-stage verified light-ripgrep for win-x64 (Light skips win-arm64 ripgrep by design)
    if arch == "win-x64":
        rg_zip = CACHE / manifest["tools"]["ripgrep"]["artifacts"]["win-x64"]["filename"]
        rg_dest = ud / "light-ripgrep"
        rg_dest.mkdir(parents=True, exist_ok=True)
        shutil.copy2(rg_zip, rg_dest / "archive")
        extract_zip_single_bin(rg_zip, "rg.exe", rg_dest / "rg.exe")
        print(f"  [ok] Verified light-ripgrep {rg_ver} staged for {arch}")


def stage_linux(arch: str, manifest: dict) -> None:
    print(f"\n=== Staging Linux ({arch}) ===")
    hl = manifest["hermes_light"]
    src_app = CACHE / hl["assets"][arch]["filename"]
    dst_name = "HermesLight-x86_64.AppImage" if arch == "linux-x64" else "HermesLight-arm64.AppImage"
    cua_ver = manifest["tools"]["cua_driver"]["version"]
    rg_ver = manifest["tools"]["ripgrep"]["version"]
    cua_tar = CACHE / manifest["tools"]["cua_driver"]["artifacts"][arch]["filename"]
    rg_tar = CACHE / manifest["tools"]["ripgrep"]["artifacts"][arch]["filename"]

    bin_dir = ANGEL / "bin" / arch
    bin_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src_app, bin_dir / dst_name)
    print(f"  [ok] Copied {dst_name}")

    # Stage exFAT-safe tools under HermesAngel/tools/<arch>/ (for Hermes-Angel-Linux.sh to chmod +x in /tmp)
    tools_arch = ANGEL / "tools" / arch
    cua_dir = tools_arch / f"cua-driver-{cua_ver}"
    rg_dir = tools_arch / f"ripgrep-{rg_ver}"
    prune_stale_dirs(tools_arch, "cua-driver-", cua_dir.name)
    prune_stale_dirs(tools_arch, "ripgrep-", rg_dir.name)
    cua_tool = cua_dir / "cua-driver"
    extract_targz_single_bin(cua_tar, "cua-driver", cua_tool)
    rg_tool = rg_dir / "rg"
    extract_targz_single_bin(rg_tar, "rg", rg_tool)

    # Also pre-populate isolated userData policy + light-tools + light-ripgrep archive
    ud = ANGEL / "data" / "user-data" / arch
    ud.mkdir(parents=True, exist_ok=True)
    policy = ud / "secure-token-storage.json"
    if not policy.exists():
        policy.write_text(json.dumps({"on": False, "migrated": True}), encoding="utf-8")
    cua_ud_dir = ud / "light-tools" / f"cua-driver-{cua_ver}"
    prune_stale_dirs(ud / "light-tools", "cua-driver-", cua_ud_dir.name)
    cua_ud_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(cua_tool, cua_ud_dir / "cua-driver")
    rg_ud = ud / "light-ripgrep"
    rg_ud.mkdir(parents=True, exist_ok=True)
    shutil.copy2(rg_tar, rg_ud / "archive")
    shutil.copy2(rg_tool, rg_ud / "rg")
    print(f"  [ok] Staged cua-driver {cua_ver} and ripgrep {rg_ver} for {arch}")


def stage_macos(manifest: dict) -> None:
    print("\n=== Staging macOS (mac-arm64) ===")
    hl = manifest["hermes_light"]
    bin_dir = ANGEL / "bin" / "mac-arm64"
    bin_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(CACHE / hl["assets"]["mac-arm64"]["filename"], bin_dir / "HermesLight-mac-arm64.zip")

    cua_name = manifest["tools"]["cua_driver"]["artifacts"]["mac-arm64"]["filename"]
    rg_name = manifest["tools"]["ripgrep"]["artifacts"]["mac-arm64"]["filename"]
    tools_dir = ANGEL / "tools" / "mac-arm64"
    if tools_dir.exists():
        shutil.rmtree(tools_dir)
    tools_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(CACHE / cua_name, tools_dir / cua_name)
    shutil.copy2(CACHE / rg_name, tools_dir / rg_name)

    ud = ANGEL / "data" / "user-data" / "mac-arm64"
    ud.mkdir(parents=True, exist_ok=True)
    policy = ud / "secure-token-storage.json"
    if not policy.exists():
        policy.write_text(json.dumps({"on": False, "migrated": True}), encoding="utf-8")
    print("  [ok] Staged macOS ARM64 bundle zip + cua-driver + ripgrep archives")


def stage_common(manifest: dict) -> None:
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
    copy_crlf(SRC / "launchers" / "advanced" / "Launch-Ephemeral.bat", adv_dir / "Launch-Ephemeral.bat")
    copy_crlf(SRC / "launchers" / "advanced" / "Manage-Vault.bat", adv_dir / "Manage-Vault.bat")
    copy_crlf(SRC / "launchers" / "advanced" / "Run-Quick-Triage.bat", adv_dir / "Run-Quick-Triage.bat")
    shutil.copy2(SRC / "README-USB.md", ANGEL / "README.md")

    # Cross-platform Credential Vault scripts & native Windows GUI/watcher
    vault_dir = ANGEL / "vault"
    vault_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(SRC / "vault" / "vault.ps1", vault_dir / "vault.ps1")
    shutil.copy2(SRC / "vault" / "vault-ui.ps1", vault_dir / "vault-ui.ps1")
    shutil.copy2(SRC / "vault" / "relock-watcher.ps1", vault_dir / "relock-watcher.ps1")
    if (SRC / "vault" / "hermes-angel.ico").is_file():
        shutil.copy2(SRC / "vault" / "hermes-angel.ico", vault_dir / "hermes-angel.ico")
    copy_lf(SRC / "vault" / "vault.sh", vault_dir / "vault.sh")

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
    hl = manifest["hermes_light"]
    out_manifest = {
        "product": "Hermes Angel",
        "upstream": "NousResearch/hermes-agent (Hermes Light)",
        "channel": manifest.get("channel", "canary"),
        "tag": hl["tag"],
        "version": hl["version"],
        "display_version": hl.get("display_version", hl["version"]),
        "commit": hl.get("commit"),
        "tools": {
            "git": manifest["tools"]["git"]["version"],
            "cua_driver": manifest["tools"]["cua_driver"]["version"],
            "ripgrep": manifest["tools"]["ripgrep"]["version"],
        },
        "platforms": ["win-x64", "win-arm64", "linux-x64", "linux-arm64", "mac-arm64", "live-rescue-x86_64"],
    }
    (ANGEL / "manifest.json").write_text(json.dumps(out_manifest, indent=2) + "\n", encoding="utf-8")
    print(f"  [ok] Staged launchers, diagnostics, skill, and manifest.json ({hl['tag']})")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--manifest",
        type=Path,
        default=VERSIONS_FILE,
        help="Path to versions manifest (default: versions.json; use build/resolved-versions.json after --latest).",
    )
    args = parser.parse_args(argv)
    manifest = load_versions(args.manifest)

    stage_common(manifest)
    stage_windows("win-x64", manifest)
    stage_windows("win-arm64", manifest)
    stage_linux("linux-x64", manifest)
    stage_linux("linux-arm64", manifest)
    stage_macos(manifest)
    print("\nPortable Hermes Angel stage built cleanly at:", STAGE)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
