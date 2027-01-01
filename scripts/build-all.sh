#!/usr/bin/env bash
# Hermes Angel — One-Command Full Build (Linux & macOS)
# Downloads official Nous Hermes Light binaries + tools, builds the Docker packaging image,
# stages the 5-platform Portable Host Mode tree, and builds the native Secure Boot Rescue OS images.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LATEST=0
CHANNEL=""
SKIP_RESCUE=0
RUN_QEMU=0

while [ $# -gt 0 ]; do
  case "$1" in
    --latest)         LATEST=1; shift ;;
    --channel)        CHANNEL="$2"; shift 2 ;;
    --skip-rescue-os) SKIP_RESCUE=1; shift ;;
    --run-qemu-test)  RUN_QEMU=1; shift ;;
    -h|--help)
      echo "Usage: $(basename "$0") [--latest] [--channel canary|stable] [--skip-rescue-os] [--run-qemu-test]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 is required." >&2; exit 1; }
command -v docker  >/dev/null 2>&1 || { echo "ERROR: docker is required." >&2; exit 1; }

echo "================================================================="
echo "  HERMES ANGEL — ONE-COMMAND FULL BUILD ($(uname -s))"
echo "================================================================="

DL_ARGS=("${ROOT}/scripts/download-assets.py")
[ "$LATEST" -eq 1 ] && DL_ARGS+=("--latest")
[ -n "$CHANNEL" ] && DL_ARGS+=("--channel" "$CHANNEL")
[ "$SKIP_RESCUE" -eq 0 ] && DL_ARGS+=("--with-ubuntu-iso")

echo ""
echo "[1/4] Downloading & verifying upstream assets..."
python3 "${DL_ARGS[@]}"

if [ "$LATEST" -eq 1 ]; then
  MANIFEST_HOST="${ROOT}/build/resolved-versions.json"
  MANIFEST_CONT="/work/build/resolved-versions.json"
else
  MANIFEST_HOST="${ROOT}/versions.json"
  MANIFEST_CONT="/work/versions.json"
fi

echo ""
echo "[2/4] Ensuring Docker builder image & generating branding artwork..."
docker build -t hermes-angel-builder -f "${ROOT}/Dockerfile.iso-builder" "${ROOT}"
DOCKER_USER_ARGS=()
if [ "$(uname -s)" = "Linux" ]; then
  DOCKER_USER_ARGS=(-u "$(id -u):$(id -g)")
fi
docker run --rm "${DOCKER_USER_ARGS[@]}" -v "${ROOT}:/work" hermes-angel-builder python3 /work/scripts/generate-branding.py

echo ""
echo "[3/4] Building 5-platform Portable Host Mode staging tree..."
python3 "${ROOT}/scripts/build-portable.py" --manifest "$MANIFEST_HOST"

if [ "$SKIP_RESCUE" -eq 0 ]; then
  echo ""
  echo "[4/4] Building 4-layer Secure Boot Rescue OS & native USB partition images..."
  docker run --rm -e "VERSIONS_FILE=${MANIFEST_CONT}" -v "${ROOT}:/work" hermes-angel-builder \
    bash -c 'set -euo pipefail; bash /work/scripts/build-live-iso.sh; bash /work/scripts/build-native-usb-images.sh --reuse-iso; bash /work/scripts/verify-linux-and-iso.sh'

  if [ "$RUN_QEMU" -eq 1 ]; then
    echo ""
    echo "[Bonus] Running real QEMU + OVMF Microsoft Secure Boot test..."
    docker run --rm -v "${ROOT}:/work" hermes-angel-builder bash /work/scripts/test-qemu-uefi-boot.sh
  fi
else
  echo ""
  echo "[4/4] Skipped Rescue OS build (--skip-rescue-os)."
fi

echo ""
echo "================================================================="
echo "  BUILD COMPLETE!"
echo "  Next step: sudo bash scripts/flash-hermes-angel-usb.sh"
echo "================================================================="
