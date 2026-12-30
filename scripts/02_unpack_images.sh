#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/config/a71.conf"

export PATH="${REPO_ROOT}/tools/bin:${PATH}"

BASE_DIR="${REPO_ROOT}/work/images/base"
DONOR_DIR="${REPO_ROOT}/work/images/donor"
EXTRACTED_DIR="${REPO_ROOT}/work/extracted"
META_DIR="${REPO_ROOT}/work/meta"
mkdir -p "${EXTRACTED_DIR}" "${META_DIR}"

MOUNT_TMP=""
cleanup_mount() {
  if [[ -n "${MOUNT_TMP}" ]] && mountpoint -q "${MOUNT_TMP}" 2>/dev/null; then
    sudo umount "${MOUNT_TMP}" || true
  fi
  if [[ -n "${MOUNT_TMP}" && -d "${MOUNT_TMP}" ]]; then
    rmdir "${MOUNT_TMP}" 2>/dev/null || true
  fi
}
trap cleanup_mount EXIT

log() {
  echo "[02_unpack_images] $*"
}

detect_fs() {
  python3 - "$1" <<'PY'
import sys
with open(sys.argv[1], "rb") as fh:
    head = fh.read(4)
    if head == b"\x3a\xff\x26\xed":
        print("sparse")
        sys.exit(0)
    fh.seek(1024)
    erofs = fh.read(4)
    if erofs == b"\xe2\xe1\xf5\xe0":
        print("erofs")
        sys.exit(0)
    fh.seek(1080)
    ext4 = fh.read(2)
    if ext4 == b"\x53\xef":
        print("ext4")
        sys.exit(0)
print("unknown")
PY
}

desparse_if_needed() {
  local img="$1"
  if [[ "$(detect_fs "${img}")" == "sparse" ]]; then
    log "Converting sparse image ${img}..."
    simg2img "${img}" "${img}.raw"
    mv -f "${img}.raw" "${img}"
  fi
}

resolve_donor_fc() {
  local part="$1"
  local root_dir="$2"
  local cand=""
  case "${part}" in
    system)
      for cand in \
        "${root_dir}/system/etc/selinux/plat_file_contexts" \
        "${root_dir}/etc/selinux/plat_file_contexts"; do
        [[ -f "${cand}" ]] && { echo "${cand}"; return 0; }
      done
      ;;
    system_ext)
      cand="${root_dir}/etc/selinux/system_ext_file_contexts"
      [[ -f "${cand}" ]] && { echo "${cand}"; return 0; }
      ;;
    product)
      cand="${root_dir}/etc/selinux/product_file_contexts"
      [[ -f "${cand}" ]] && { echo "${cand}"; return 0; }
      ;;
    vendor)
      cand="${root_dir}/etc/selinux/vendor_file_contexts"
      [[ -f "${cand}" ]] && { echo "${cand}"; return 0; }
      ;;
  esac
  return 0
}

snapshot_with_fallback() {
  local root_dir="$1"
  local part="$2"
  local fs_cfg="$3"
  local fc_cfg="$4"
  local donor_fc
  donor_fc="$(resolve_donor_fc "${part}" "${root_dir}")"
  if [[ -n "${donor_fc}" ]]; then
    log "Snapshotting ${part} metadata with fallback ${donor_fc#"${root_dir}/"}"
    sudo python3 "${REPO_ROOT}/scripts/fs_config_sync.py" snapshot \
      "${root_dir}" "${part}" "${fs_cfg}" "${fc_cfg}" --fallback-fc "${donor_fc}"
  else
    sudo python3 "${REPO_ROOT}/scripts/fs_config_sync.py" snapshot \
      "${root_dir}" "${part}" "${fs_cfg}" "${fc_cfg}"
  fi
}

unpack_partition() {
  local part="$1"
  local img="$2"
  local dest="${EXTRACTED_DIR}/${part}"
  local fs_cfg="${META_DIR}/${part}_fs_config"
  local fc_cfg="${META_DIR}/${part}_file_contexts"

  desparse_if_needed "${img}"
  local fstype
  fstype="$(detect_fs "${img}")"
  log "Unpacking donor ${part} (detected: ${fstype}) -> ${dest}"

  sudo rm -rf "${dest}"
  mkdir -p "${dest}"

  if [[ "${fstype}" == "erofs" ]]; then
    sudo modprobe erofs 2>/dev/null || true
    MOUNT_TMP="$(mktemp -d)"
    if sudo mount -t erofs -o loop,ro "${img}" "${MOUNT_TMP}" 2>/dev/null; then
      log "Mounted donor ${part} via kernel erofs (preserving native xattrs/capabilities)"
      snapshot_with_fallback "${MOUNT_TMP}" "${part}" "${fs_cfg}" "${fc_cfg}"
      sudo cp -a "${MOUNT_TMP}/." "${dest}/"
      sudo umount "${MOUNT_TMP}"
      rmdir "${MOUNT_TMP}"
      MOUNT_TMP=""
    else
      rmdir "${MOUNT_TMP}" 2>/dev/null || true
      MOUNT_TMP=""
      log "WARNING: kernel erofs mount unavailable for ${part}; falling back to fsck.erofs + donor file_contexts"
      sudo fsck.erofs --extract="${dest}" --overwrite "${img}"
      snapshot_with_fallback "${dest}" "${part}" "${fs_cfg}" "${fc_cfg}"
    fi
  elif [[ "${fstype}" == "ext4" ]]; then
    MOUNT_TMP="$(mktemp -d)"
    sudo mount -o loop,ro "${img}" "${MOUNT_TMP}"
    snapshot_with_fallback "${MOUNT_TMP}" "${part}" "${fs_cfg}" "${fc_cfg}"
    sudo cp -a "${MOUNT_TMP}/." "${dest}/"
    sudo umount "${MOUNT_TMP}"
    rmdir "${MOUNT_TMP}"
    MOUNT_TMP=""
  else
    echo "ERROR: Unsupported filesystem '${fstype}' for ${img}" >&2
    exit 1
  fi

  sudo rm -f "${img}"
}

for part in ${DONOR_PARTITIONS}; do
  img="${DONOR_DIR}/${part}.img"
  if [[ -f "${img}" ]]; then
    unpack_partition "${part}" "${img}"
  else
    log "Skipping optional donor partition ${part} (not present)"
  fi
done

FS_TYPE="${FS_TYPE:-${DEFAULT_FS_TYPE}}"

# Base odm stays unmodified; always unpack vendor so vendor_sepolicy.cil (and fstab for EROFS) can be patched.
for bpart in ${BASE_LOGICAL_PARTITIONS}; do
  bimg="${BASE_DIR}/${bpart}.img"
  if [[ -f "${bimg}" ]]; then
    desparse_if_needed "${bimg}"
    bfstype="$(detect_fs "${bimg}")"
    if [[ "${bpart}" == "vendor" ]]; then
      dest="${EXTRACTED_DIR}/vendor"
      fs_cfg="${META_DIR}/vendor_fs_config"
      fc_cfg="${META_DIR}/vendor_file_contexts"
      log "Unpacking base vendor (detected: ${bfstype}) for SELinux/fstab patching -> ${dest}"
      sudo rm -rf "${dest}"
      mkdir -p "${dest}"
      if [[ "${bfstype}" != "ext4" ]]; then
        echo "ERROR: Expected base vendor.img to be ext4 for patching, got '${bfstype}'" >&2
        exit 1
      fi
      MOUNT_TMP="$(mktemp -d)"
      sudo mount -o loop,ro "${bimg}" "${MOUNT_TMP}"
      snapshot_with_fallback "${MOUNT_TMP}" "vendor" "${fs_cfg}" "${fc_cfg}"
      sudo cp -a "${MOUNT_TMP}/." "${dest}/"
      sudo umount "${MOUNT_TMP}"
      rmdir "${MOUNT_TMP}"
      MOUNT_TMP=""
    else
      log "Base ${bpart}.img kept raw (fs=${bfstype}, size=$(stat -c%s "${bimg}") bytes)"
    fi
  fi
done

log "Verifying unpacked SELinux file_contexts integrity..."
python3 - "${META_DIR}" <<'PY'
import re
import sys
from pathlib import Path

meta_dir = Path(sys.argv[1])
errors: list[str] = []

for fc_path in sorted(meta_dir.glob("*_file_contexts")):
    text = fc_path.read_text(encoding="utf-8", errors="replace")
    types = set(re.findall(r"\bu:object_r:([A-Za-z0-9_]+):", text))
    print(f"[02_unpack_images] {fc_path.name}: {len(types)} distinct SELinux types")
    if "system_bin_file" in types:
        errors.append(f"{fc_path.name} contains invalid label system_bin_file")
    if fc_path.name in ("system_file_contexts", "product_file_contexts") and "mi_ext_file" in types:
        errors.append(f"{fc_path.name} contains invalid label mi_ext_file")
    if fc_path.name == "system_file_contexts":
        if "/system/bin/init u:object_r:init_exec:s0" not in text.splitlines():
            errors.append("system_file_contexts missing '/system/bin/init u:object_r:init_exec:s0'")
        if len(types) < 20:
            errors.append(f"system_file_contexts has only {len(types)} distinct types (expected >= 20)")

if errors:
    for err in errors:
        print(f"ERROR: {err}", file=sys.stderr)
    sys.exit(1)
print("[02_unpack_images] SELinux file_contexts verification PASSED.")
PY

if [[ -d "${EXTRACTED_DIR}/vendor/etc" ]]; then
  log "Inspecting unpacked base vendor fstab entries:"
  grep -hE '^\S+\s+/(system|system_ext|product|vendor|odm|mi_ext)\b' "${EXTRACTED_DIR}/vendor/etc"/fstab.* 2>/dev/null || true
else
  VENDOR_IMG="${BASE_DIR}/vendor.img"
  if [[ -f "${VENDOR_IMG}" && "$(detect_fs "${VENDOR_IMG}")" == "ext4" ]]; then
    MOUNT_TMP="$(mktemp -d)"
    if sudo mount -o loop,ro "${VENDOR_IMG}" "${MOUNT_TMP}" 2>/dev/null; then
      log "Inspecting base vendor fstab entries:"
      grep -hE '^\S+\s+/(system|system_ext|product|vendor|odm|mi_ext)\b' "${MOUNT_TMP}"/etc/fstab.* 2>/dev/null || true
      sudo umount "${MOUNT_TMP}"
    fi
    rmdir "${MOUNT_TMP}" 2>/dev/null || true
    MOUNT_TMP=""
  fi
fi

df -h /
log "Unpack stage complete."
