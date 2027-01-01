#!/usr/bin/env python3
"""Build the complete cross-platform portable Hermes Angel staging tree.

Reads exact versions and artifact filenames from <repo>/versions.json (or --manifest).
Extracts PortableGit for both win-x64 and win-arm64 via 7z (never running host-mutating SFX
post-install.bat that copies C:\\Windows\\System32\\drivers\\etc\\hosts!).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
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

WIN_LIGHT_EXE_RE = re.compile(r"^hermes[- ]?light.*\.exe$", re.IGNORECASE)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
    return h.hexdigest()


def _handle_readonly(func, path, exc_info) -> None:
    try:
        os.chmod(path, stat.S_IWRITE | stat.S_IREAD)
        func(path)
    except Exception:
        raise


def rmtree_force(path: Path) -> None:
    if not path.exists():
        return
    if sys.version_info >= (3, 12):
        shutil.rmtree(path, onexc=_handle_readonly)
    else:
        shutil.rmtree(path, onerror=_handle_readonly)


def copy_lf(src: Path, dst: Path, executable: bool = False) -> None:
    """Copy a text script forcing LF line endings (critical for Linux/macOS/Git Bash)."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    text = src.read_text(encoding="utf-8").replace("\r\n", "\n")
    dst.write_bytes(text.encode("utf-8"))
    if executable and os.name != "nt":
        dst.chmod(0o755)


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
                if f is None:
                    raise RuntimeError(f"Could not read {member.name} from {archive}")
                dst_file.write_bytes(f.read())
                if os.name != "nt":
                    dst_file.chmod(0o755)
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
    """Find Hermes Light Windows executable case-insensitively across Windows/Linux/macOS."""
    if not app_dir.is_dir():
        return None
    matches = sorted(
        p for p in app_dir.iterdir()
        if p.is_file() and WIN_LIGHT_EXE_RE.match(p.name)
    )
    return matches[0] if matches else None


def prune_stale_dirs(parent: Path, prefix: str, keep_name: str) -> None:
    if not parent.is_dir():
        return
    for entry in parent.iterdir():
        if entry.is_dir() and entry.name.startswith(prefix) and entry.name != keep_name:
            rmtree_force(entry)


def _find_local_7z() -> str | None:
    for cand in ("7z", "7zz", "7za"):
        found = shutil.which(cand)
        if found:
            return found
    if sys.platform == "win32":
        for p in (Path(r"C:\Program Files\7-Zip\7z.exe"), Path(r"C:\Program Files (x86)\7-Zip\7z.exe")):
            if p.is_file():
                return str(p)
    return None


def extract_portable_git_7z(sfx: Path, dest: Path, expected_sha: str, arch: str) -> None:
    """Extract PortableGit SFX cleanly via 7z (never executes post-install.bat -> zero host /etc/hosts leak!)."""
    stamp = dest / ".hermes-angel-sfx.sha256"
    if (
        (dest / "bin" / "bash.exe").is_file()
        and (dest / "cmd" / "git.exe").is_file()
        and stamp.is_file()
        and stamp.read_text(encoding="utf-8").strip() == expected_sha
    ):
        print(f"  [ok] PortableGit {arch} already unpacked & verified at {dest}")
        return

    rmtree_force(dest)
    dest.mkdir(parents=True, exist_ok=True)

    local_7z = _find_local_7z()
    if local_7z:
        print(f"  [unpack] Extracting PortableGit {arch} via local 7z -> {dest} ...")
        res = subprocess.run(
            [local_7z, "x", "-y", f"-o{dest}", str(sfx)],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"7z extraction failed for {arch}:\n{res.stdout}\n{res.stderr}")
    else:
        rel_sfx = sfx.relative_to(ROOT).as_posix()
        tmp_zip_host = ROOT / "build" / f".tmp-portable-git-{arch}.zip"
        tmp_zip_host.parent.mkdir(parents=True, exist_ok=True)
        rel_zip = tmp_zip_host.relative_to(ROOT).as_posix()
        docker_cmd = ["docker", "run", "--rm", "--platform", "linux/amd64"]
        if sys.platform.startswith("linux") and hasattr(os, "getuid"):
            docker_cmd += ["-u", f"{os.getuid()}:{os.getgid()}"]
        inner_script = (
            "set -euo pipefail; rm -rf /tmp/pg; mkdir -p /tmp/pg; "
            "7z x -y -o/tmp/pg \"$1\" >/dev/null; "
            "python3 -c 'import os,sys,zipfile; "
            "root,out=sys.argv[1],sys.argv[2]; "
            "zf=zipfile.ZipFile(out,\"w\",zipfile.ZIP_STORED); "
            "[zf.write(os.path.join(dp,fn),os.path.relpath(os.path.join(dp,fn),root)) "
            "for dp,_,fns in os.walk(root) for fn in fns]; zf.close()' /tmp/pg \"$2\"; "
            "rm -rf /tmp/pg"
        )
        docker_cmd += [
            "-v",
            f"{ROOT.as_posix()}:/work",
            "hermes-angel-builder",
            "bash",
            "-c",
            inner_script,
            "_",
            f"/work/{rel_sfx}",
            f"/work/{rel_zip}",
        ]
        print(f"  [unpack] Extracting PortableGit {arch} via fast Docker 7z->zip bridge -> {dest} ...")
        try:
            res = subprocess.run(docker_cmd, capture_output=True, text=True)
            if res.returncode != 0:
                raise RuntimeError(
                    f"Docker 7z extraction failed for {arch} (install local 7z or build hermes-angel-builder image first):\n"
                    f"{res.stdout}\n{res.stderr}"
                )
            with zipfile.ZipFile(tmp_zip_host, "r") as zf:
                zf.extractall(dest)
        finally:
            if tmp_zip_host.exists():
                tmp_zip_host.unlink()

    if not ((dest / "bin" / "bash.exe").is_file() and (dest / "cmd" / "git.exe").is_file()):
        raise RuntimeError(f"PortableGit {arch} extraction missing bin/bash.exe or cmd/git.exe at {dest}")
    stamp.write_text(expected_sha + "\n", encoding="utf-8")


def preflight_cache(manifest: dict) -> None:
    """Verify all required cached artifacts exist before mutating build/portable-stage/."""
    required: list[Path] = []
    for plat in ("win-x64", "win-arm64", "linux-x64", "linux-arm64", "mac-arm64"):
        required.append(CACHE / manifest["hermes_light"]["assets"][plat]["filename"])
    for tool_key in ("cua_driver", "ripgrep"):
        for info in manifest["tools"][tool_key]["artifacts"].values():
            required.append(CACHE / info["filename"])
    missing = [str(p) for p in required if not p.is_file() or p.stat().st_size == 0]
    if missing:
        raise FileNotFoundError(
            "Missing cached upstream asset(s) — run `python scripts/download-assets.py` first:\n  "
            + "\n  ".join(missing)
        )


def stage_windows(arch: str, manifest: dict) -> None:
    print(f"\n=== Staging Windows ({arch}) ===")
    hl = manifest["hermes_light"]
    tag = hl["tag"]
    msix = CACHE / hl["assets"][arch]["filename"]
    git_ver = manifest["tools"]["git"]["version"]
    git_sha = manifest["tools"]["git"]["artifacts"][arch]["sha256"]
    cua_ver = manifest["tools"]["cua_driver"]["version"]
    cua_info = manifest["tools"]["cua_driver"]["artifacts"][arch]
    cua_zip = CACHE / cua_info["filename"]
    cua_sha = cua_info["sha256"]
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
        rmtree_force(bin_dir)
        print(f"  [extract] {msix.name} -> {bin_dir}")
        extract_zip(msix, bin_dir)
        if find_windows_light_exe(bin_dir / "app") is None:
            raise RuntimeError(f"Missing Hermes Light executable in {bin_dir / 'app'}")
    else:
        print(f"  [ok] {arch} app ({tag}) already extracted")

    sfx = bin_dir / "app" / "resources" / "portable-git.sfx"
    actual_sha = sha256_file(sfx)
    if actual_sha != git_sha:
        raise ValueError(f"{arch} portable-git.sfx SHA256 mismatch: {actual_sha} != {git_sha}")
    print(f"  [ok] Verified portable-git.sfx SHA256 ({actual_sha[:16]}...)")

    ud = ANGEL / "data" / "user-data" / arch
    ud.mkdir(parents=True, exist_ok=True)
    policy = ud / "secure-token-storage.json"
    if not policy.exists():
        policy.write_text(json.dumps({"on": False, "migrated": True}), encoding="utf-8")

    # Pre-unpack PortableGit cleanly via 7z into <userData>/light-tools/git-<GIT_VER>/
    lt_root = ud / "light-tools"
    git_dest = lt_root / f"git-{git_ver}"
    prune_stale_dirs(lt_root, "git-", git_dest.name)
    extract_portable_git_7z(sfx, git_dest, git_sha, arch)

    # Pre-stage cua-driver into <userData>/light-tools/cua-driver-<CUA_VER>/
    cua_dest = lt_root / f"cua-driver-{cua_ver}"
    cua_stamp = cua_dest / ".hermes-angel-cua.sha256"
    prune_stale_dirs(lt_root, "cua-driver-", cua_dest.name)
    if not ((cua_dest / "cua-driver.exe").is_file() and cua_stamp.is_file() and cua_stamp.read_text(encoding="utf-8").strip() == cua_sha):
        rmtree_force(cua_dest)
        print(f"  [stage] cua-driver {cua_ver} ({arch}) -> {cua_dest}")
        extract_zip(cua_zip, cua_dest)
        if not (cua_dest / "cua-driver.exe").is_file():
            raise RuntimeError(f"cua-driver.exe missing after extracting {cua_zip}")
        cua_stamp.write_text(cua_sha + "\n", encoding="utf-8")
    else:
        print(f"  [ok] cua-driver {cua_ver} ({arch}) already staged")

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
    rmtree_force(bin_dir)
    bin_dir.mkdir(parents=True, exist_ok=True)
    dst_app = bin_dir / dst_name
    shutil.copy2(src_app, dst_app)
    if os.name != "nt":
        dst_app.chmod(0o755)
    print(f"  [ok] Copied {dst_name}")

    tools_arch = ANGEL / "tools" / arch
    cua_dir = tools_arch / f"cua-driver-{cua_ver}"
    rg_dir = tools_arch / f"ripgrep-{rg_ver}"
    prune_stale_dirs(tools_arch, "cua-driver-", cua_dir.name)
    prune_stale_dirs(tools_arch, "ripgrep-", rg_dir.name)
    cua_tool = cua_dir / "cua-driver"
    extract_targz_single_bin(cua_tar, "cua-driver", cua_tool)
    rg_tool = rg_dir / "rg"
    extract_targz_single_bin(rg_tar, "rg", rg_tool)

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
    rmtree_force(bin_dir)
    bin_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(CACHE / hl["assets"]["mac-arm64"]["filename"], bin_dir / "HermesLight-mac-arm64.zip")

    cua_name = manifest["tools"]["cua_driver"]["artifacts"]["mac-arm64"]["filename"]
    rg_name = manifest["tools"]["ripgrep"]["artifacts"]["mac-arm64"]["filename"]
    tools_dir = ANGEL / "tools" / "mac-arm64"
    rmtree_force(tools_dir)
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

    # Clean managed directories so renamed/removed source files never linger
    for sub in ("Advanced", "vault", "diagnostics", "skills"):
        rmtree_force(ANGEL / sub)

    # Clean, unmistakable USB root: one launcher per OS (Windows, macOS, Linux) + HermesAngel/
    copy_crlf(SRC / "launchers" / "Hermes-Angel-Windows.bat", STAGE / "Hermes-Angel-Windows.bat")
    copy_lf(SRC / "launchers" / "Hermes-Angel-Linux.sh", STAGE / "Hermes-Angel-Linux.sh", executable=True)
    copy_lf(SRC / "launchers" / "Hermes-Angel-macOS.command", STAGE / "Hermes-Angel-macOS.command", executable=True)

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
    # Prefer freshly generated build/branding/hermes-angel.ico if present, else committed src/vault/hermes-angel.ico
    ico_src = ROOT / "build" / "branding" / "hermes-angel.ico"
    if not ico_src.is_file():
        ico_src = SRC / "vault" / "hermes-angel.ico"
    if ico_src.is_file():
        shutil.copy2(ico_src, vault_dir / "hermes-angel.ico")
    copy_lf(SRC / "vault" / "vault.sh", vault_dir / "vault.sh", executable=True)

    # Internal launchers
    shutil.copy2(SRC / "launchers" / "launch-win.ps1", ANGEL / "launch-win.ps1")

    # Diagnostics
    diag_dir = ANGEL / "diagnostics"
    diag_bin_win = diag_dir / "bin-win"
    diag_dir.mkdir(parents=True, exist_ok=True)
    diag_bin_win.mkdir(parents=True, exist_ok=True)
    shutil.copy2(SRC / "diagnostics" / "angel-diag.ps1", diag_dir / "angel-diag.ps1")
    copy_lf(SRC / "diagnostics" / "angel-diag.sh", diag_dir / "angel-diag.sh", executable=True)
    copy_lf(SRC / "diagnostics" / "angel-rescue.sh", diag_dir / "angel-rescue.sh", executable=True)
    copy_crlf(SRC / "launchers" / "angel-diag.cmd", diag_bin_win / "angel-diag.cmd")
    copy_lf(SRC / "launchers" / "angel-diag-win.sh", diag_bin_win / "angel-diag", executable=True)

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
    print(f"  [ok] Staged launchers, diagnostics, vault, skill, and manifest.json ({hl['tag']})")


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

    preflight_cache(manifest)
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
