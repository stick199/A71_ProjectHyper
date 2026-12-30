#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS_BIN="${REPO_ROOT}/tools/bin"
TOOLS_LIBEXEC="${REPO_ROOT}/tools/libexec"
TOOLS_LIB64="${REPO_ROOT}/tools/lib64"
mkdir -p "${TOOLS_BIN}" "${TOOLS_LIBEXEC}" "${TOOLS_LIB64}" "${REPO_ROOT}/work" "${REPO_ROOT}/out"

SELINUX_PERMISSIVE="${SELINUX_PERMISSIVE:-false}"
CUSTOM_KERNEL_URL="${CUSTOM_KERNEL_URL:-}"
FS_TYPE="${FS_TYPE:-ext4}"
NEED_MAGISKBOOT="false"
if [[ "${SELINUX_PERMISSIVE}" == "true" || -n "${CUSTOM_KERNEL_URL}" || "${FS_TYPE}" == "erofs" ]]; then
  NEED_MAGISKBOOT="true"
fi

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

log "Downloading AOSP 15 prebuilt partition tools (lpmake, lpunpack, lpdump)..."
TMP_PART="${REPO_ROOT}/work/aosp15_partition_tools"
rm -rf "${TMP_PART}"
git clone --depth=1 https://github.com/Rprop/aosp15_partition_tools.git "${TMP_PART}"
for tool in lpmake lpunpack; do
  SRC_TOOL="$(find "${TMP_PART}/linux_glibc_x86_64" -type f -name "${tool}" | head -n 1 || true)"
  if [[ -n "${SRC_TOOL}" ]]; then
    cp -f "${SRC_TOOL}" "${TOOLS_BIN}/${tool}"
    chmod +x "${TOOLS_BIN}/${tool}"
  else
    echo "ERROR: ${tool} not found in aosp15_partition_tools" >&2
    exit 1
  fi
done
LPDUMPS_TOOL="$(find "${TMP_PART}/linux_glibc_x86_64" -type f -name "lpdumps" | head -n 1 || true)"
if [[ -n "${LPDUMPS_TOOL}" ]]; then
  cp -f "${LPDUMPS_TOOL}" "${TOOLS_BIN}/lpdump"
  chmod +x "${TOOLS_BIN}/lpdump"
fi
rm -rf "${TMP_PART}"

log "Downloading e2fsdroid, mke2fs, mkfs.erofs + lib64 from toraidl/HyperOS-Port-Python..."
TMP_HYP="${REPO_ROOT}/work/hyp_tools"
rm -rf "${TMP_HYP}"
git clone --depth=1 --filter=blob:none --sparse https://github.com/toraidl/HyperOS-Port-Python.git "${TMP_HYP}"
(
  cd "${TMP_HYP}"
  git sparse-checkout set bin/linux/x86_64
)
E2FS_SRC="${TMP_HYP}/bin/linux/x86_64/e2fsdroid"
MKE2FS_SRC="${TMP_HYP}/bin/linux/x86_64/mke2fs"
MKFS_EROFS_SRC="${TMP_HYP}/bin/linux/x86_64/mkfs.erofs"
LIB64_SRC="${TMP_HYP}/bin/linux/x86_64/lib64"
if [[ ! -f "${E2FS_SRC}" ]]; then
  echo "ERROR: e2fsdroid not found in toraidl/HyperOS-Port-Python" >&2
  exit 1
fi
cp -f "${E2FS_SRC}" "${TOOLS_LIBEXEC}/e2fsdroid"
chmod +x "${TOOLS_LIBEXEC}/e2fsdroid"
if [[ -d "${LIB64_SRC}" ]]; then
  rm -rf "${TOOLS_LIBEXEC}/lib64" "${TOOLS_LIB64}"
  cp -a "${LIB64_SRC}" "${TOOLS_LIBEXEC}/lib64"
  cp -a "${LIB64_SRC}" "${TOOLS_LIB64}"
fi

# Wrapper ensures sudo retains LD_LIBRARY_PATH when invoking e2fsdroid.
cat > "${TOOLS_BIN}/e2fsdroid" <<'EOF'
#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="${SCRIPT_DIR}/../libexec/lib64:${SCRIPT_DIR}/../lib64:${LD_LIBRARY_PATH:-}"
exec "${SCRIPT_DIR}/../libexec/e2fsdroid" "$@"
EOF
chmod +x "${TOOLS_BIN}/e2fsdroid"

# Generate AOSP-compatible mke2fs.conf so mke2fs never inherits Ubuntu 26.04's
# orphan_file / metadata_csum_seed features (incompatible with AOSP mke2fs and Linux 4.14).
cat > "${REPO_ROOT}/tools/mke2fs.conf" <<'EOF'
[defaults]
	base_features = sparse_super,large_file,filetype,resize_inode,dir_index,ext_attr
	default_mntopts = acl,user_xattr
	enable_periodic_fsck = 0
	blocksize = 4096
	inode_size = 256
	inode_ratio = 16384

[fs_types]
	ext4 = {
		features = has_journal,extent,huge_file,flex_bg,uninit_bg,dir_nlink,extra_isize
		inode_size = 256
	}
	small = {
		blocksize = 4096
		inode_size = 256
	}
EOF

# Use matched AOSP mke2fs (compatible with AOSP e2fsdroid and A71 kernel 4.14) when available.
if [[ -f "${MKE2FS_SRC}" ]]; then
  cp -f "${MKE2FS_SRC}" "${TOOLS_LIBEXEC}/mke2fs"
  chmod +x "${TOOLS_LIBEXEC}/mke2fs"
  cat > "${TOOLS_BIN}/mke2fs" <<'EOF'
#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export MKE2FS_CONFIG="${SCRIPT_DIR}/../mke2fs.conf"
export LD_LIBRARY_PATH="${SCRIPT_DIR}/../libexec/lib64:${SCRIPT_DIR}/../lib64:${LD_LIBRARY_PATH:-}"
exec "${SCRIPT_DIR}/../libexec/mke2fs" "$@"
EOF
  chmod +x "${TOOLS_BIN}/mke2fs"
elif command -v mke2fs >/dev/null 2>&1; then
  log "WARNING: AOSP mke2fs not found; falling back to system mke2fs with AOSP mke2fs.conf"
  SYS_MKE2FS="$(command -v mke2fs)"
  cat > "${TOOLS_BIN}/mke2fs" <<EOF
#!/usr/bin/env bash
SCRIPT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
export MKE2FS_CONFIG="\${SCRIPT_DIR}/../mke2fs.conf"
exec "${SYS_MKE2FS}" "\$@"
EOF
  chmod +x "${TOOLS_BIN}/mke2fs"
else
  echo "ERROR: Neither AOSP nor system mke2fs found" >&2
  exit 1
fi
if [[ -f "${MKFS_EROFS_SRC}" ]]; then
  cp -f "${MKFS_EROFS_SRC}" "${TOOLS_LIBEXEC}/mkfs.erofs"
  chmod +x "${TOOLS_LIBEXEC}/mkfs.erofs"
  cat > "${TOOLS_BIN}/mkfs.erofs" <<'EOF'
#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="${SCRIPT_DIR}/../libexec/lib64:${SCRIPT_DIR}/../lib64:${LD_LIBRARY_PATH:-}"
exec "${SCRIPT_DIR}/../libexec/mkfs.erofs" "$@"
EOF
  chmod +x "${TOOLS_BIN}/mkfs.erofs"
else
  echo "ERROR: Android mkfs.erofs not found in toraidl/HyperOS-Port-Python" >&2
  exit 1
fi
rm -rf "${TMP_HYP}"

gh_api_get() {
  local url="$1"
  if [[ -n "${GH_TOKEN:-}" ]]; then
    curl -fsSL -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" "${url}"
  else
    curl -fsSL -H "Accept: application/vnd.github+json" "${url}"
  fi
}

log "Downloading latest payload-dumper-go..."
PDG_URL="$(gh_api_get "https://api.github.com/repos/ssut/payload-dumper-go/releases/latest" \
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

if [[ "${NEED_MAGISKBOOT}" == "true" ]]; then
  log "Downloading magiskboot for boot.img / ramdisk / kernel patching..."
  MAGISK_URL="$(gh_api_get "https://api.github.com/repos/topjohnwu/Magisk/releases/latest" \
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

smoke_check_pattern() {
  local label="$1"
  local pattern="$2"
  shift 2
  local output
  output="$("$@" 2>&1 || true)"
  if echo "${output}" | grep -qiE "error while loading shared libraries|cannot open shared object|exec format error|no such file or directory"; then
    echo "ERROR: Smoke test failed for ${label}: loader/runtime error" >&2
    echo "${output}" | head -n 15 >&2
    exit 1
  fi
  if ! echo "${output}" | grep -qiE "${pattern}"; then
    echo "ERROR: Smoke test failed for ${label}: expected output matching /${pattern}/i" >&2
    echo "${output}" | head -n 15 >&2
    exit 1
  fi
  log "Smoke test OK: ${label}"
}

log "Verifying required binaries and running smoke tests..."
REQUIRED_TOOLS=(lpmake lpunpack e2fsdroid mke2fs mkfs.erofs avbtool payload-dumper-go)
if [[ "${NEED_MAGISKBOOT}" == "true" ]]; then
  REQUIRED_TOOLS+=(magiskboot)
fi
for tool in "${REQUIRED_TOOLS[@]}"; do
  if [[ ! -x "${TOOLS_BIN}/${tool}" ]]; then
    echo "ERROR: Required tool missing or not executable: ${TOOLS_BIN}/${tool}" >&2
    exit 1
  fi
done
for sys_tool in simg2img brotli fsck.erofs aria2c python3 unzip zip e2fsck zstd; do
  if ! command -v "${sys_tool}" >/dev/null 2>&1; then
    echo "ERROR: Required system command not found: ${sys_tool}" >&2
    exit 1
  fi
done

smoke_check_pattern "lpmake" "usage|metadata-size|version" "${TOOLS_BIN}/lpmake" --help
smoke_check_pattern "lpunpack" "usage|lpunpack" "${TOOLS_BIN}/lpunpack" --help
smoke_check_pattern "e2fsdroid" "usage|e2fsdroid" "${TOOLS_BIN}/e2fsdroid" -h
smoke_check_pattern "mke2fs" "usage|mke2fs" "${TOOLS_BIN}/mke2fs" -V
smoke_check_pattern "avbtool" "usage|make_vbmeta_image" "${TOOLS_BIN}/avbtool" --help
smoke_check_pattern "payload-dumper-go" "usage|partitions" "${TOOLS_BIN}/payload-dumper-go" -h
smoke_check_pattern "fsck.erofs" "usage|extract" fsck.erofs --help
smoke_check_pattern "mkfs.erofs" "usage|mkfs\.erofs" "${TOOLS_BIN}/mkfs.erofs" --help
if [[ "${NEED_MAGISKBOOT}" == "true" ]]; then
  smoke_check_pattern "magiskboot" "usage|unpack|magiskboot" "${TOOLS_BIN}/magiskboot"
fi

log "Running end-to-end 4 MiB ext4 repack smoke tests (-a /test and -a /)..."
SMOKE_DIR="${REPO_ROOT}/work/smoke_ext4"
rm -rf "${SMOKE_DIR}"
mkdir -p "${SMOKE_DIR}/src/bin" "${SMOKE_DIR}/src/etc"
echo "#!/bin/sh" > "${SMOKE_DIR}/src/bin/hello"
chmod 755 "${SMOKE_DIR}/src/bin/hello"
ln -s hello "${SMOKE_DIR}/src/bin/hello_link"
echo "ro.smoke=1" > "${SMOKE_DIR}/src/etc/test.prop"

patch_smoke_cap_and_ctx() {
  local s_fs="$1"
  local s_fc="$2"
  python3 - "${s_fs}" "${s_fc}" <<'PY'
import sys
from pathlib import Path

fs_path, fc_path = Path(sys.argv[1]), Path(sys.argv[2])
fs_lines = fs_path.read_text(encoding="utf-8").splitlines()
fs_out = [
    f"{ln} capabilities=0xc0" if ln.split(" ", 1)[0].endswith("bin/hello") else ln
    for ln in fs_lines
]
fs_path.write_bytes(("\n".join(fs_out) + "\n").encode("utf-8"))

fc_lines = fc_path.read_text(encoding="utf-8").splitlines()
fc_out = [
    f"{ln.rsplit(None, 1)[0]} u:object_r:init_exec:s0"
    if ln.split(None, 1)[0].endswith("/bin/hello")
    else ln
    for ln in fc_lines
]
fc_path.write_bytes(("\n".join(fc_out) + "\n").encode("utf-8"))
PY
}

run_ext4_smoke() {
  local part_name="$1"
  local mount_point="$2"
  local s_fs="${SMOKE_DIR}/${part_name}_fs_config"
  local s_fc="${SMOKE_DIR}/${part_name}_file_contexts"
  local s_img="${SMOKE_DIR}/${part_name}.img"

  python3 "${REPO_ROOT}/scripts/fs_config_sync.py" snapshot "${SMOKE_DIR}/src" "${part_name}" "${s_fs}" "${s_fc}"
  patch_smoke_cap_and_ctx "${s_fs}" "${s_fc}"
  "${TOOLS_BIN}/mke2fs" -O ^has_journal -L "${part_name}" -I 256 -N 256 -m 0 -t ext4 -b 4096 -q "${s_img}" 1024
  sudo "${TOOLS_BIN}/e2fsdroid" -e -T 1640995200 -S "${s_fc}" -C "${s_fs}" -a "${mount_point}" -f "${SMOKE_DIR}/src" "${s_img}"
  sudo chown "$(id -u):$(id -g)" "${s_img}"
  local smoke_rc=0
  e2fsck -fy "${s_img}" >/dev/null || smoke_rc=$?
  if [[ "${smoke_rc}" -ge 2 ]]; then
    echo "ERROR: Smoke test (${part_name}) e2fsck failed with exit code ${smoke_rc}" >&2
    exit "${smoke_rc}"
  fi
  resize2fs -f -M "${s_img}" >/dev/null
  log "Smoke test OK: ext4 repack (${part_name}, mount=${mount_point}, capabilities=0xc0)"
}

run_ext4_smoke "test" "/test"
run_ext4_smoke "system" "/"

run_erofs_smoke() {
  local part_name="$1"
  local mount_point="$2"
  local s_fs="${SMOKE_DIR}/${part_name}_erofs_fs_config"
  local s_fc="${SMOKE_DIR}/${part_name}_erofs_file_contexts"
  local s_img="${SMOKE_DIR}/${part_name}_erofs.img"
  local s_out="${SMOKE_DIR}/${part_name}_erofs_extract"
  local s_mnt="${SMOKE_DIR}/${part_name}_erofs_mnt"

  python3 "${REPO_ROOT}/scripts/fs_config_sync.py" snapshot "${SMOKE_DIR}/src" "${part_name}" "${s_fs}" "${s_fc}"
  patch_smoke_cap_and_ctx "${s_fs}" "${s_fc}"
  sudo "${TOOLS_BIN}/mkfs.erofs" -zlz4hc,9 -T 1640995200 \
    --mount-point="${mount_point}" \
    --fs-config-file="${s_fs}" \
    --file-contexts="${s_fc}" \
    "${s_img}" "${SMOKE_DIR}/src"
  sudo chown "$(id -u):$(id -g)" "${s_img}"
  if ! strings "${s_img}" | grep -q "u:object_r:init_exec:s0"; then
    echo "ERROR: Smoke test (${part_name}) mkfs.erofs did not embed u:object_r:init_exec:s0 xattr" >&2
    exit 1
  fi
  sudo modprobe erofs 2>/dev/null || true
  mkdir -p "${s_mnt}"
  if sudo mount -t erofs -o loop,ro "${s_img}" "${s_mnt}" 2>/dev/null; then
    log "Smoke test info: kernel erofs loop mount AVAILABLE (${part_name})"
    sudo umount "${s_mnt}"
  else
    log "Smoke test info: kernel erofs loop mount unavailable (${part_name}); fsck.erofs fallback will be used"
  fi
  rmdir "${s_mnt}" 2>/dev/null || true
  mkdir -p "${s_out}"
  fsck.erofs --extract="${s_out}" --overwrite "${s_img}"
  test -f "${s_out}/etc/test.prop"
  log "Smoke test OK: erofs repack+extract (${part_name}, mount=${mount_point}, capabilities=0xc0, init_exec embedded)"
}

if [[ "${FS_TYPE}" == "erofs" ]]; then
  log "Running end-to-end EROFS repack+extract smoke tests (-a /test and -a /)..."
  run_erofs_smoke "test" "/test"
  run_erofs_smoke "system" "/"
fi

rm -rf "${SMOKE_DIR}"

if [[ -n "${GITHUB_PATH:-}" ]]; then
  echo "${TOOLS_BIN}" >> "${GITHUB_PATH}"
fi
log "Environment setup complete."
