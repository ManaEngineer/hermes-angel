#!/usr/bin/env bash
# Hermes Angel — Cross-Platform Passphrase-Locked Token Vault (Linux / macOS / Live Rescue OS)
# Uses exact HAVAULT1 format (PBKDF2-HMAC-SHA256 x600k + AES-256-CBC + HMAC-SHA256 Encrypt-then-MAC),
# bit-for-bit interoperable with HermesAngel\vault\vault.ps1 on Windows.
# - Passphrase is passed via pure in-memory stdin pipe (never CLI args, never Bash < 5.1 /tmp here-strings).
# - Python engine calls libcrypto EVP AES-256-CBC in-process via ctypes (never exposing -K on argv!).
# - Strict salt/iv/mac/ct length validation prevents Encrypt-then-MAC boundary shifting.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_HOME="${HERMES_HOME:-$(dirname "$SCRIPT_DIR")/data/hermes-home}"
HERMES_HOME_DIR="$DEFAULT_HOME"
PASS_FD=""
IN_FILE=""
OUT_FILE=""
REMOVE_VAULT=0
FORCE=0
ACTION="${1:-menu}"
shift || true

while [ $# -gt 0 ]; do
  case "$1" in
    --hermes-home) HERMES_HOME_DIR="$2"; shift 2 ;;
    --pass-fd)     PASS_FD="$2"; shift 2 ;;
    --in)          IN_FILE="$2"; shift 2 ;;
    --out)         OUT_FILE="$2"; shift 2 ;;
    --remove-vault) REMOVE_VAULT=1; shift ;;
    --force)       FORCE=1; shift ;;
    *) echo "[Hermes Angel Vault] Unknown option: $1" >&2; exit 2 ;;
  esac
done

PLAIN_PATH="${HERMES_HOME_DIR}/gateway-connection-tokens.json"
VAULT_PATH="${HERMES_HOME_DIR}/gateway-connection-tokens.json.vault"

has_real_python3() {
  if [ "$(uname -s)" = "Darwin" ]; then
    local py
    py="$(command -v python3 2>/dev/null || true)"
    [ -n "$py" ] || return 1
    if [ "$py" = "/usr/bin/python3" ] && ! xcode-select -p >/dev/null 2>&1; then
      return 1
    fi
    return 0
  fi
  command -v python3 >/dev/null 2>&1
}

secure_delete() {
  local f="$1"
  [ -f "$f" ] || return 0
  local sz
  sz="$(wc -c < "$f" 2>/dev/null | tr -d '[:space:]' || echo 0)"
  if [ "$sz" -gt 0 ] 2>/dev/null; then
    dd if=/dev/zero of="$f" bs=1 count="$sz" conv=notrunc 2>/dev/null || true
  fi
  rm -f "$f"
}

vault_state() {
  if [ -f "$VAULT_PATH" ] && [ -f "$PLAIN_PATH" ]; then
    echo "MIXED"
  elif [ -f "$VAULT_PATH" ]; then
    echo "LOCKED"
  elif [ -f "$PLAIN_PATH" ]; then
    echo "PLAINTEXT"
  else
    echo "EMPTY"
  fi
}

read_passphrase() {
  local prompt="$1"
  if [ -n "$PASS_FD" ]; then
    IFS= read -r -u "$PASS_FD" REPLY || true
    return 0
  fi
  IFS= read -r -s -p "$prompt" REPLY </dev/tty
  printf '\n' >/dev/tty
}

read_new_passphrase() {
  if [ -n "$PASS_FD" ]; then
    IFS= read -r -u "$PASS_FD" REPLY || true
    if [ -z "$REPLY" ]; then
      echo "[Hermes Angel Vault] Passphrase cannot be empty." >&2
      exit 2
    fi
    return 0
  fi
  local p1 p2
  while true; do
    IFS= read -r -s -p "Enter NEW vault passphrase (min 6 chars): " p1 </dev/tty
    printf '\n' >/dev/tty
    if [ "${#p1}" -lt 6 ]; then
      echo "Passphrase must be at least 6 characters. Try again." >&2
      continue
    fi
    IFS= read -r -s -p "Confirm NEW vault passphrase: " p2 </dev/tty
    printf '\n' >/dev/tty
    if [ "$p1" = "$p2" ]; then
      REPLY="$p1"
      return 0
    fi
    echo "Passphrases did not match. Try again." >&2
  done
}

# Crypto engine:
#   Primary:  python3 stdlib (PBKDF2-HMAC-SHA256 + HMAC-SHA256) + in-process libcrypto EVP AES-256-CBC via ctypes
#             (zero AES key exposure on argv; falls back to openssl CLI only if libcrypto shared lib is absent).
#   Fallback: core Perl (Digest::SHA + MIME::Base64) + openssl file I/O (zero pipe deadlock!) for bare macOS.
# Passphrase is piped purely over in-memory stdin (safe on Bash 3.2..5.x without /tmp here-strings).
run_crypto() {
  local mode="$1" # encrypt | decrypt | verify
  local src="$2"
  local dst="$3"
  local pass="$4"

  if has_real_python3; then
    local py_code
    IFS= read -r -d '' py_code <<'PYEOF' || true
import base64, ctypes, ctypes.util, hashlib, hmac, json, os, subprocess, sys

mode, src, dst = sys.argv[1], sys.argv[2], sys.argv[3]
pw = sys.stdin.buffer.readline().rstrip(b"\r\n")

def _load_libcrypto():
    candidates = []
    found = ctypes.util.find_library("crypto")
    if found:
        candidates.append(found)
    candidates.extend([
        "libcrypto.so.3", "libcrypto.so.1.1",
        "/usr/lib/libcrypto.dylib", "/opt/homebrew/opt/openssl@3/lib/libcrypto.dylib",
    ])
    for name in candidates:
        try:
            lib = ctypes.CDLL(name)
            lib.EVP_CIPHER_CTX_new.restype = ctypes.c_void_p
            lib.EVP_CIPHER_CTX_free.argtypes = [ctypes.c_void_p]
            lib.EVP_aes_256_cbc.restype = ctypes.c_void_p
            lib.EVP_CipherInit_ex.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int]
            lib.EVP_CipherInit_ex.restype = ctypes.c_int
            lib.EVP_CipherUpdate.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_int), ctypes.c_char_p, ctypes.c_int]
            lib.EVP_CipherUpdate.restype = ctypes.c_int
            lib.EVP_CipherFinal_ex.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_int)]
            lib.EVP_CipherFinal_ex.restype = ctypes.c_int
            return lib
        except OSError:
            continue
    return None

def aes256_cbc(encrypt: bool, data: bytes, key: bytes, iv: bytes) -> bytes:
    if len(key) != 32 or len(iv) != 16:
        raise ValueError("Invalid AES-256-CBC key/IV length")
    lib = _load_libcrypto()
    if lib is not None:
        ctx = lib.EVP_CIPHER_CTX_new()
        if not ctx:
            raise RuntimeError("EVP_CIPHER_CTX_new failed")
        try:
            if lib.EVP_CipherInit_ex(ctx, lib.EVP_aes_256_cbc(), None, key, iv, 1 if encrypt else 0) != 1:
                raise RuntimeError("EVP_CipherInit_ex failed")
            out_buf = ctypes.create_string_buffer(len(data) + 32)
            out_len = ctypes.c_int(0)
            if lib.EVP_CipherUpdate(ctx, out_buf, ctypes.byref(out_len), data, len(data)) != 1:
                raise RuntimeError("EVP_CipherUpdate failed")
            fin_buf = ctypes.create_string_buffer(32)
            fin_len = ctypes.c_int(0)
            if lib.EVP_CipherFinal_ex(ctx, fin_buf, ctypes.byref(fin_len)) != 1:
                raise RuntimeError("EVP_CipherFinal_ex failed (bad padding)")
            return out_buf.raw[:out_len.value] + fin_buf.raw[:fin_len.value]
        finally:
            lib.EVP_CIPHER_CTX_free(ctx)
    # Fallback to openssl CLI only if libcrypto shared library is unreachable
    op = "e" if encrypt else "d"
    cmd = ["openssl", "enc", "-aes-256-cbc", f"-{op}", "-K", key.hex(), "-iv", iv.hex(), "-nosalt"]
    res = subprocess.run(cmd, input=data, capture_output=True)
    if res.returncode != 0:
        raise RuntimeError(f"openssl {op} failed: {res.stderr.decode(errors='replace')}")
    return res.stdout

def mac_for(mac_key: bytes, iterations: int, salt: bytes, iv: bytes, ct: bytes) -> bytes:
    hdr = f"HAVAULT1|{iterations}|".encode("ascii")
    return hmac.new(mac_key, hdr + salt + iv + ct, hashlib.sha256).digest()

def atomic_write(path: str, payload: bytes) -> None:
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    tmp = f"{path}.tmp.{os.getpid()}"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise

if mode == "encrypt":
    if not pw:
        sys.stderr.write("Empty passphrase refused.\n")
        sys.exit(2)
    iterations = 600000
    salt = os.urandom(32)
    iv = os.urandom(16)
    dk = hashlib.pbkdf2_hmac("sha256", pw, salt, iterations, dklen=64)
    enc_key, mac_key = dk[:32], dk[32:]
    with open(src, "rb") as f:
        plain = f.read()
    ct = aes256_cbc(True, plain, enc_key, iv)
    mac = mac_for(mac_key, iterations, salt, iv, ct)
    env = {
        "format": "HAVAULT1",
        "kdf": "pbkdf2-hmac-sha256",
        "iterations": iterations,
        "cipher": "aes-256-cbc-hmac-sha256",
        "salt_b64": base64.b64encode(salt).decode("ascii"),
        "iv_b64": base64.b64encode(iv).decode("ascii"),
        "ciphertext_b64": base64.b64encode(ct).decode("ascii"),
        "mac_b64": base64.b64encode(mac).decode("ascii"),
    }
    atomic_write(dst, (json.dumps(env, indent=2) + "\n").encode("utf-8"))
elif mode in ("decrypt", "verify"):
    with open(src, "r", encoding="utf-8") as f:
        obj = json.load(f)
    if obj.get("format") != "HAVAULT1" or obj.get("kdf") != "pbkdf2-hmac-sha256" or obj.get("cipher") != "aes-256-cbc-hmac-sha256":
        sys.stderr.write("Unsupported or corrupted vault format.\n")
        sys.exit(2)
    iterations = int(obj["iterations"])
    if iterations < 100000 or iterations > 5000000:
        sys.stderr.write("Vault iteration count out of bounds.\n")
        sys.exit(2)
    salt = base64.b64decode(obj["salt_b64"])
    iv = base64.b64decode(obj["iv_b64"])
    ct = base64.b64decode(obj["ciphertext_b64"])
    mac = base64.b64decode(obj["mac_b64"])
    if len(salt) != 32 or len(iv) != 16 or len(mac) != 32 or len(ct) < 16 or (len(ct) % 16) != 0:
        sys.stderr.write("Corrupted vault field lengths.\n")
        sys.exit(2)
    dk = hashlib.pbkdf2_hmac("sha256", pw, salt, iterations, dklen=64)
    enc_key, mac_key = dk[:32], dk[32:]
    expected = mac_for(mac_key, iterations, salt, iv, ct)
    if not hmac.compare_digest(mac, expected):
        sys.stderr.write("INVALID_PASSPHRASE\n")
        sys.exit(10)
    plain = aes256_cbc(False, ct, enc_key, iv)
    if mode == "decrypt":
        atomic_write(dst, plain)
else:
    sys.exit(2)
PYEOF
    printf '%s\n' "$pass" | python3 -c "$py_code" "$mode" "$src" "$dst"
  else
    # Fallback for bare macOS without python3 CLT: pure core Perl + openssl file I/O (zero pipe deadlock!)
    local pl_code
    IFS= read -r -d '' pl_code <<'PERLEOF' || true
use strict;
use warnings;
use Digest::SHA qw(hmac_sha256);
use MIME::Base64 qw(encode_base64 decode_base64);
use File::Temp qw(tempfile);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use IO::Handle;

my ($mode, $src, $dst) = @ARGV;
binmode(STDIN, ":raw");
my $pw = <STDIN>;
defined($pw) or $pw = "";
$pw =~ s/\r?\n\z//;

sub pbkdf2_sha256 {
    my ($pass, $salt, $iters, $dklen) = @_;
    my $out = "";
    my $blocks = int(($dklen + 31) / 32);
    for my $i (1 .. $blocks) {
        my $u = hmac_sha256($salt . pack("N", $i), $pass);
        my $t = $u;
        for (2 .. $iters) {
            $u = hmac_sha256($u, $pass);
            $t ^= $u;
        }
        $out .= $t;
    }
    return substr($out, 0, $dklen);
}

sub zero_unlink {
    my ($p) = @_;
    return unless defined($p) && -f $p;
    my $sz = -s $p;
    if ($sz && open(my $fh, "+<:raw", $p)) {
        print $fh ("\0" x $sz);
        $fh->flush();
        close($fh);
    }
    unlink($p);
}

sub openssl_aes {
    my ($op, $data, $key, $iv) = @_;
    die "bad key/iv" if length($key) != 32 || length($iv) != 16;
    my $khex = unpack("H*", $key);
    my $ihex = unpack("H*", $iv);
    my $dir = (-d "/dev/shm" && -w "/dev/shm") ? "/dev/shm" : ($ENV{TMPDIR} || "/tmp");
    my ($ifh, $ifile) = tempfile("ha-aes-in-XXXXXX", DIR => $dir, UNLINK => 0);
    my ($ofh, $ofile) = tempfile("ha-aes-out-XXXXXX", DIR => $dir, UNLINK => 0);
    close($ofh);
    binmode($ifh, ":raw");
    print $ifh $data or do { close($ifh); zero_unlink($ifile); zero_unlink($ofile); die "write failed"; };
    close($ifh) or do { zero_unlink($ifile); zero_unlink($ofile); die "close failed"; };
    my $rc = system("openssl", "enc", "-aes-256-cbc", "-$op", "-K", $khex, "-iv", $ihex, "-nosalt", "-in", $ifile, "-out", $ofile);
    zero_unlink($ifile);
    if ($rc != 0) {
        zero_unlink($ofile);
        die "openssl $op failed ($rc)";
    }
    open(my $rfh, "<:raw", $ofile) or do { zero_unlink($ofile); die "read out: $!"; };
    my $res = do { local $/; <$rfh> };
    close($rfh);
    zero_unlink($ofile);
    return defined($res) ? $res : "";
}

sub rand_bytes {
    my ($n) = @_;
    open(my $rfh, "<:raw", "/dev/urandom") or die "urandom: $!";
    read($rfh, my $buf, $n) == $n or die "short read";
    close($rfh);
    return $buf;
}

sub ct_eq {
    my ($a, $b) = @_;
    return 0 if length($a) != length($b);
    my $d = 0;
    for my $i (0 .. length($a)-1) { $d |= ord(substr($a,$i,1)) ^ ord(substr($b,$i,1)); }
    return $d == 0;
}

sub atomic_write {
    my ($path, $payload) = @_;
    my $parent = dirname($path);
    make_path($parent) if defined($parent) && length($parent) && !-d $parent;
    my $tmp = "$path.tmp.$$";
    open(my $ofh, ">:raw", $tmp) or die "open $tmp: $!";
    if (!(print $ofh $payload) || !$ofh->flush() || !close($ofh)) {
        unlink($tmp);
        die "write failed for $tmp: $!";
    }
    if (!rename($tmp, $path)) {
        unlink($tmp);
        die "rename failed for $path: $!";
    }
}

if ($mode eq "encrypt") {
    die "Empty passphrase refused\n" unless length($pw);
    my $iters = 600000;
    my $salt = rand_bytes(32);
    my $iv   = rand_bytes(16);
    my $dk   = pbkdf2_sha256($pw, $salt, $iters, 64);
    my ($ek, $mk) = (substr($dk,0,32), substr($dk,32,32));
    open(my $ifh, "<:raw", $src) or die "open $src: $!";
    my $plain = do { local $/; <$ifh> };
    close($ifh);
    my $ct  = openssl_aes("e", $plain, $ek, $iv);
    my $mac = hmac_sha256("HAVAULT1|$iters|" . $salt . $iv . $ct, $mk);
    my $sb = encode_base64($salt, ""); my $ib = encode_base64($iv, "");
    my $cb = encode_base64($ct, "");   my $mb = encode_base64($mac, "");
    my $json = "{\n  \"format\": \"HAVAULT1\",\n  \"kdf\": \"pbkdf2-hmac-sha256\",\n  \"iterations\": $iters,\n  \"cipher\": \"aes-256-cbc-hmac-sha256\",\n  \"salt_b64\": \"$sb\",\n  \"iv_b64\": \"$ib\",\n  \"ciphertext_b64\": \"$cb\",\n  \"mac_b64\": \"$mb\"\n}\n";
    atomic_write($dst, $json);
} elsif ($mode eq "decrypt" || $mode eq "verify") {
    open(my $ifh, "<:raw", $src) or die "open $src: $!";
    my $txt = do { local $/; <$ifh> };
    close($ifh);
    my ($fmt) = ($txt =~ /"format"\s*:\s*"([^"]+)"/) or die "bad vault";
    my ($kdf) = ($txt =~ /"kdf"\s*:\s*"([^"]+)"/) or die "bad vault";
    my ($cip) = ($txt =~ /"cipher"\s*:\s*"([^"]+)"/) or die "bad vault";
    die "unsupported vault format\n" if $fmt ne "HAVAULT1" || $kdf ne "pbkdf2-hmac-sha256" || $cip ne "aes-256-cbc-hmac-sha256";
    my ($iters) = ($txt =~ /"iterations"\s*:\s*(\d+)/) or die "bad vault";
    die "iterations out of bounds\n" if $iters < 100000 || $iters > 5000000;
    my ($sb) = ($txt =~ /"salt_b64"\s*:\s*"([^"]+)"/) or die "bad vault";
    my ($ib) = ($txt =~ /"iv_b64"\s*:\s*"([^"]+)"/) or die "bad vault";
    my ($cb) = ($txt =~ /"ciphertext_b64"\s*:\s*"([^"]+)"/) or die "bad vault";
    my ($mb) = ($txt =~ /"mac_b64"\s*:\s*"([^"]+)"/) or die "bad vault";
    my ($salt,$iv,$ct,$mac) = (decode_base64($sb), decode_base64($ib), decode_base64($cb), decode_base64($mb));
    die "corrupted vault field lengths\n" if length($salt) != 32 || length($iv) != 16 || length($mac) != 32 || length($ct) < 16 || (length($ct) % 16) != 0;
    my $dk = pbkdf2_sha256($pw, $salt, $iters, 64);
    my ($ek, $mk) = (substr($dk,0,32), substr($dk,32,32));
    my $exp = hmac_sha256("HAVAULT1|$iters|" . $salt . $iv . $ct, $mk);
    if (!ct_eq($mac, $exp)) { print STDERR "INVALID_PASSPHRASE\n"; exit 10; }
    my $plain = openssl_aes("d", $ct, $ek, $iv);
    if ($mode eq "decrypt") {
        atomic_write($dst, $plain);
    }
}
PERLEOF
    printf '%s\n' "$pass" | perl -e "$pl_code" -- "$mode" "$src" "$dst"
  fi
}

case "$ACTION" in
  status)
    vault_state
    ;;
  verify)
    src="${IN_FILE:-$VAULT_PATH}"
    [ -f "$src" ] || { echo "[Hermes Angel Vault] Vault not found: $src" >&2; exit 1; }
    read_passphrase "Enter Hermes Angel vault passphrase: "
    run_crypto verify "$src" "" "$REPLY"
    ;;
  encrypt)
    src="${IN_FILE:-$PLAIN_PATH}"
    dst="${OUT_FILE:-$VAULT_PATH}"
    [ -f "$src" ] || { echo "[Hermes Angel Vault] File not found: $src" >&2; exit 1; }
    read_new_passphrase
    run_crypto encrypt "$src" "$dst" "$REPLY"
    ;;
  lock)
    src="${IN_FILE:-$PLAIN_PATH}"
    dst="${OUT_FILE:-$VAULT_PATH}"
    [ -f "$src" ] || { echo "[Hermes Angel Vault] No saved login token found at $src" >&2; exit 1; }
    read_new_passphrase
    echo "[Hermes Angel Vault] Encrypting with PBKDF2-HMAC-SHA256 (600,000 iterations) + AES-256..."
    run_crypto encrypt "$src" "$dst" "$REPLY"
    secure_delete "$src"
    echo "[Hermes Angel Vault] LOCKED! Plaintext token wiped; vault saved at $dst"
    ;;
  decrypt)
    src="${IN_FILE:-$VAULT_PATH}"
    dst="${OUT_FILE:-$PLAIN_PATH}"
    [ -f "$src" ] || { echo "[Hermes Angel Vault] Vault not found: $src" >&2; exit 1; }
    read_passphrase "Enter Hermes Angel vault passphrase: "
    run_crypto decrypt "$src" "$dst" "$REPLY"
    if [ "$REMOVE_VAULT" -eq 1 ]; then
      secure_delete "$src"
    fi
    ;;
  unlock)
    src="${IN_FILE:-$VAULT_PATH}"
    dst="${OUT_FILE:-$PLAIN_PATH}"
    [ -f "$src" ] || { echo "[Hermes Angel Vault] Vault not found: $src" >&2; exit 1; }
    read_passphrase "Enter vault passphrase to remove encryption: "
    run_crypto decrypt "$src" "$dst" "$REPLY"
    secure_delete "$src"
    echo "[Hermes Angel Vault] Vault removed; saved login restored to plaintext."
    ;;
  change-passphrase)
    [ -f "$VAULT_PATH" ] || { echo "[Hermes Angel Vault] No vault found at $VAULT_PATH" >&2; exit 1; }
    tmp_dir="/tmp"
    if [ -d /dev/shm ] && [ -w /dev/shm ]; then
      tmp_dir="/dev/shm"
    elif [ -n "${TMPDIR:-}" ] && [ -d "${TMPDIR}" ] && [ -w "${TMPDIR}" ]; then
      tmp_dir="${TMPDIR%/}"
    fi
    tmp_plain="$(mktemp "${tmp_dir}/ha-vault-chg-XXXXXX")"
    trap 'secure_delete "$tmp_plain"' EXIT
    read_passphrase "Enter CURRENT vault passphrase: "
    run_crypto decrypt "$VAULT_PATH" "$tmp_plain" "$REPLY"
    read_new_passphrase
    run_crypto encrypt "$tmp_plain" "$VAULT_PATH" "$REPLY"
    echo "[Hermes Angel Vault] Vault passphrase updated cleanly!"
    ;;
  wipe)
    if [ "$FORCE" -ne 1 ]; then
      echo "WARNING: This permanently deletes your saved Hermes Cloud login tokens from this USB."
      IFS= read -r -p "Type WIPE to confirm: " confirm </dev/tty
      [ "$confirm" = "WIPE" ] || { echo "Cancelled."; exit 0; }
    fi
    secure_delete "$PLAIN_PATH"
    secure_delete "$VAULT_PATH"
    echo "[Hermes Angel Vault] Saved login tokens securely wiped from USB."
    ;;
  menu)
    st="$(vault_state)"
    echo "====================================================="
    echo "  HERMES ANGEL  |  Portable Credential Vault Manager"
    echo "====================================================="
    echo "  HERMES_HOME: $HERMES_HOME_DIR"
    echo "  Status:      $st"
    echo "-----------------------------------------------------"
    echo "  [1] Lock / Encrypt saved login with a passphrase"
    echo "  [2] Change vault passphrase"
    echo "  [3] Unlock / Remove vault encryption (instant launch)"
    echo "  [4] Wipe saved login tokens completely from USB"
    echo "  [Q] Quit"
    echo ""
    IFS= read -r -p "Choose an option: " ch </dev/tty
    case "$ch" in
      1) "$0" lock --hermes-home "$HERMES_HOME_DIR" ;;
      2) "$0" change-passphrase --hermes-home "$HERMES_HOME_DIR" ;;
      3) "$0" unlock --hermes-home "$HERMES_HOME_DIR" ;;
      4) "$0" wipe --hermes-home "$HERMES_HOME_DIR" ;;
      *) echo "Exiting." ;;
    esac
    ;;
  *)
    echo "Usage: $(basename "$0") <menu|status|verify|lock|unlock|decrypt|encrypt|change-passphrase|wipe> [--hermes-home DIR]" >&2
    exit 2
    ;;
esac
