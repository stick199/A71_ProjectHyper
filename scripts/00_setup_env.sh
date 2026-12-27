#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS_BIN="${REPO_ROOT}/tools/bin"
mkdir -p "${TOOLS_BIN}" "${REPO_ROOT}/work" "${REPO_ROOT}/out"

SELINUX_PERMISSIVE="${SELINUX_PERMISSIVE:-false}"

log() {
  echo "[00_setup_env] $*"
}

if [[ "${GITHUB_ACTIONS:-false}" == "true" ]]; then
  log "Freeing disk space on GitHub Actions runner..."
  df -h /
  sudo rm -rf /usr/share/dotnet \
              /usr/local/lib/android \
              /opt/ghc \
              /usr/local/.ghcup \
              /opt/hostedtoolcache/CodeQL || true
  sudo apt-get clean || true
  if command -v docker >/dev/null 2>&1; then
    sudo docker image prune -af >/dev/null 2>&1 || true
  fi
  df -h /
fi

log "Installing system packages..."
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends \
  android-sdk-libsparse-utils \
  e2fsprogs \
  erofs-utils \
  brotli \
  aria2 \
  p7zip-full \
  zstd \
  unzip \
  zip \
  curl \
  jq \
  python3 \
  git \
  ca-certificates

log "Downloading avbtool..."
curl -fsSL "https://android.googlesource.com/platform/external/avb/+/refs/heads/main/avbtool.py?format=TEXT" \
  | base64 --decode > "${TOOLS_BIN}/avbtool"
chmod +x "${TOOLS_BIN}/avbtool"

log "Downloading AOSP 15 prebuilt partition tools..."
TMP_PART="${REPO_ROOT}/work/aosp15_partition_tools"
rm -rf "${TMP_PART}"
git clone --depth=1 https://github.com/Rprop/aosp15_partition_tools.git "${TMP_PART}"
for tool in lpmake lpunpack lpdump e2fsdroid mke2fs; do
  SRC_TOOL="$(find "${TMP_PART}" -type f -name "${tool}" | head -n 1 || true)"
  if [[ -n "${SRC_TOOL}" ]]; then
    cp -f "${SRC_TOOL}" "${TOOLS_BIN}/${tool}"
    chmod +x "${TOOLS_BIN}/${tool}"
  else
    log "WARNING: ${tool} not found in aosp15_partition_tools"
  fi
done
# Fallback to system mke2fs if prebuilt repo omits it
if [[ ! -x "${TOOLS_BIN}/mke2fs" ]] && command -v mke2fs >/dev/null 2>&1; then
  ln -sf "$(command -v mke2fs)" "${TOOLS_BIN}/mke2fs"
fi
rm -rf "${TMP_PART}"

log "Downloading latest payload-dumper-go..."
PDG_URL="$(curl -fsSL "https://api.github.com/repos/ssut/payload-dumper-go/releases/latest" \
  | jq -r '.assets[] | select(.name | test("linux_amd64\\.tar\\.gz$")) | .browser_download_url' \
  | head -n 1)"
if [[ -z "${PDG_URL}" || "${PDG_URL}" == "null" ]]; then
  echo "ERROR: Could not resolve payload-dumper-go Linux amd64 release URL" >&2
  exit 1
fi
PDG_TMP="${REPO_ROOT}/work/pdg_tmp"
rm -rf "${PDG_TMP}"
mkdir -p "${PDG_TMP}"
curl -fsSL "${PDG_URL}" -o "${PDG_TMP}/pdg.tar.gz"
tar -xzf "${PDG_TMP}/pdg.tar.gz" -C "${PDG_TMP}"
PDG_BIN="$(find "${PDG_TMP}" -type f -name "payload-dumper-go" | head -n 1)"
cp -f "${PDG_BIN}" "${TOOLS_BIN}/payload-dumper-go"
chmod +x "${TOOLS_BIN}/payload-dumper-go"
rm -rf "${PDG_TMP}"

if [[ "${SELINUX_PERMISSIVE}" == "true" ]]; then
  log "Downloading magiskboot for SELinux permissive boot.img patch..."
  MAGISK_URL="$(curl -fsSL "https://api.github.com/repos/topjohnwu/Magisk/releases/latest" \
    | jq -r '.assets[] | select(.name | test("Magisk-v.*\\.apk$")) | .browser_download_url' \
    | head -n 1)"
  if [[ -z "${MAGISK_URL}" || "${MAGISK_URL}" == "null" ]]; then
    echo "ERROR: Could not resolve latest Magisk APK URL" >&2
    exit 1
  fi
  MAGISK_TMP="${REPO_ROOT}/work/magisk_tmp"
  rm -rf "${MAGISK_TMP}"
  mkdir -p "${MAGISK_TMP}"
  curl -fsSL "${MAGISK_URL}" -o "${MAGISK_TMP}/magisk.apk"
  unzip -q -j "${MAGISK_TMP}/magisk.apk" "lib/x86_64/libmagiskboot.so" -d "${MAGISK_TMP}"
  cp -f "${MAGISK_TMP}/libmagiskboot.so" "${TOOLS_BIN}/magiskboot"
  chmod +x "${TOOLS_BIN}/magiskboot"
  rm -rf "${MAGISK_TMP}"
fi

log "Verifying required binaries..."
REQUIRED_TOOLS=(lpmake lpunpack e2fsdroid mke2fs avbtool payload-dumper-go)
if [[ "${SELINUX_PERMISSIVE}" == "true" ]]; then
  REQUIRED_TOOLS+=(magiskboot)
fi
for tool in "${REQUIRED_TOOLS[@]}"; do
  if [[ ! -x "${TOOLS_BIN}/${tool}" ]]; then
    echo "ERROR: Required tool missing or not executable: ${TOOLS_BIN}/${tool}" >&2
    exit 1
  fi
done
for sys_tool in simg2img brotli fsck.erofs mkfs.erofs aria2c python3 unzip zip e2fsck; do
  if ! command -v "${sys_tool}" >/dev/null 2>&1; then
    echo "ERROR: Required system command not found: ${sys_tool}" >&2
    exit 1
  fi
done

if [[ -n "${GITHUB_PATH:-}" ]]; then
  echo "${TOOLS_BIN}" >> "${GITHUB_PATH}"
fi
log "Environment setup complete."
