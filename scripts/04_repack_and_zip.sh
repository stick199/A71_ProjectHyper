#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/config/a71.conf"

export PATH="${REPO_ROOT}/tools/bin:${PATH}"

FS_TYPE="${FS_TYPE:-${DEFAULT_FS_TYPE}}"
SUPER_SIZE_PROFILE="${SUPER_SIZE_PROFILE:-safe_7.5gb}"
CUSTOM_KERNEL_URL="${CUSTOM_KERNEL_URL:-}"

case "${SUPER_SIZE_PROFILE}" in
  safe_7.5gb)
    SUPER_PARTITION_SIZE="${SUPER_SIZE_SAFE}"
    SUPER_GROUP_SIZE="${SUPER_GROUP_SAFE}"
    PROFILE_TAG="7.5gb"
    OVERHEAD_DIV=25
    HEADROOM_MB=16
    INODE_PAD=512
    ;;
  extended_10.3gb)
    SUPER_PARTITION_SIZE="${SUPER_SIZE_EXTENDED}"
    SUPER_GROUP_SIZE="${SUPER_GROUP_EXTENDED}"
    PROFILE_TAG="10.3gb"
    OVERHEAD_DIV=10
    HEADROOM_MB="${EXT4_HEADROOM_MB}"
    INODE_PAD=4096
    ;;
  *)
    echo "ERROR: Invalid SUPER_SIZE_PROFILE='${SUPER_SIZE_PROFILE}' (expected safe_7.5gb or extended_10.3gb)" >&2
    exit 1
    ;;
esac

if [[ "${FS_TYPE}" != "ext4" && "${FS_TYPE}" != "erofs" ]]; then
  echo "ERROR: Invalid FS_TYPE='${FS_TYPE}' (expected ext4 or erofs)" >&2
  exit 1
fi

BASE_DIR="${REPO_ROOT}/work/images/base"
REPACK_DIR="${REPO_ROOT}/work/images/repacked"
EXTRACTED_DIR="${REPO_ROOT}/work/extracted"
META_DIR="${REPO_ROOT}/work/meta"
PKG_DIR="${REPO_ROOT}/work/flasher_pkg"
OUT_DIR="${REPO_ROOT}/out"
RELEASE_DIR="${OUT_DIR}/release_parts"

rm -rf "${REPACK_DIR}" "${PKG_DIR}" "${RELEASE_DIR}"
mkdir -p "${REPACK_DIR}" "${PKG_DIR}/super" "${OUT_DIR}" "${RELEASE_DIR}"

log() {
  echo "[04_repack_and_zip] $*"
}

repack_partition() {
  local part="$1"
  local target_fs="$2"
  local src_dir="${EXTRACTED_DIR}/${part}"
  local fs_cfg="${META_DIR}/${part}_fs_config"
  local fc_cfg="${META_DIR}/${part}_file_contexts"
  local out_img="${REPACK_DIR}/${part}.img"
  local mount_point="/${part}"
  if [[ "${part}" == "system" ]]; then
    mount_point="/"
  fi

  log "Syncing fs_config and file_contexts for ${part}..."
  sudo python3 "${REPO_ROOT}/scripts/fs_config_sync.py" sync \
    "${src_dir}" "${part}" "${fs_cfg}" "${fc_cfg}"

  if [[ "${target_fs}" == "ext4" ]]; then
    local raw_bytes headroom_bytes total_bytes blocks inode_count total_inodes e2fsck_rc
    raw_bytes="$(sudo du -sb "${src_dir}" | awk '{print $1}')"
    inode_count="$(sudo find "${src_dir}" | wc -l)"
    total_inodes=$(( inode_count + INODE_PAD ))
    headroom_bytes=$((HEADROOM_MB * 1024 * 1024))
    # Add profile-tuned filesystem overhead + headroom, aligned to 4096 bytes.
    total_bytes=$(( raw_bytes + (raw_bytes / OVERHEAD_DIV) + headroom_bytes ))
    blocks=$(( (total_bytes + 4095) / 4096 ))
    total_bytes=$(( blocks * 4096 ))

    log "Building ext4 image ${part}.img (${total_bytes} bytes, ${blocks} blocks, ${total_inodes} inodes)..."
    truncate -s "${total_bytes}" "${out_img}"
    "${REPO_ROOT}/tools/bin/mke2fs" -O ^has_journal -L "${part}" -I 256 -N "${total_inodes}" -m 0 -t ext4 -b 4096 -q "${out_img}" "${blocks}"
    # -e selects raw ext4 (unix_io_manager) instead of Android sparse I/O.
    sudo "${REPO_ROOT}/tools/bin/e2fsdroid" \
      -e \
      -T 1640995200 \
      -S "${fc_cfg}" \
      -C "${fs_cfg}" \
      -a "${mount_point}" \
      -f "${src_dir}" \
      "${out_img}"
    sudo chown "$(id -u):$(id -g)" "${out_img}"
    e2fsck_rc=0
    e2fsck -fy "${out_img}" >/dev/null || e2fsck_rc=$?
    if [[ "${e2fsck_rc}" -ge 2 ]]; then
      echo "ERROR: e2fsck failed on ${out_img} with exit code ${e2fsck_rc}" >&2
      exit "${e2fsck_rc}"
    fi
    log "Shrinking ${part}.img with resize2fs -f -M..."
    resize2fs -f -M "${out_img}" >/dev/null
    e2fsck_rc=0
    e2fsck -fy "${out_img}" >/dev/null || e2fsck_rc=$?
    if [[ "${e2fsck_rc}" -ge 2 ]]; then
      echo "ERROR: Post-resize e2fsck failed on ${out_img} with exit code ${e2fsck_rc}" >&2
      exit "${e2fsck_rc}"
    fi
    local final_size
    final_size="$(stat -c%s "${out_img}")"
    if (( final_size % 4096 != 0 )); then
      echo "ERROR: Repacked image ${out_img} size (${final_size}) is not 4096-byte aligned" >&2
      exit 1
    fi
    log "Packed ${part}.img final size: ${final_size} bytes (ext4)"
  else
    log "Building erofs image ${part}.img (lz4hc,9)..."
    sudo "${REPO_ROOT}/tools/bin/mkfs.erofs" -zlz4hc,9 -T 1640995200 \
      --mount-point="${mount_point}" \
      --fs-config-file="${fs_cfg}" \
      --file-contexts="${fc_cfg}" \
      "${out_img}" "${src_dir}"
    sudo chown "$(id -u):$(id -g)" "${out_img}"
    local final_size
    final_size="$(stat -c%s "${out_img}")"
    if (( final_size % 4096 != 0 )); then
      echo "ERROR: Repacked EROFS image ${out_img} size (${final_size}) is not 4096-byte aligned" >&2
      exit 1
    fi
    log "Packed ${part}.img final size: ${final_size} bytes (erofs)"
  fi

  sudo rm -rf "${src_dir}"
}

for part in system system_ext product; do
  repack_partition "${part}" "${FS_TYPE}"
done

# Repack vendor as ext4 when unpacked for EROFS fstab patching; otherwise reuse raw image.
if [[ -d "${EXTRACTED_DIR}/vendor" ]]; then
  repack_partition "vendor" "ext4"
else
  ln -sf "${BASE_DIR}/vendor.img" "${REPACK_DIR}/vendor.img"
fi
ln -sf "${BASE_DIR}/odm.img" "${REPACK_DIR}/odm.img"

log "Validating super partition budget (${SUPER_SIZE_PROFILE})..."
BUDGET_REPORT="$(python3 "${REPO_ROOT}/scripts/selinux_vintf_patcher.py" check-budget \
  --super-size "${SUPER_PARTITION_SIZE}" \
  --group-size "${SUPER_GROUP_SIZE}" \
  --image "system=${REPACK_DIR}/system.img" \
  --image "system_ext=${REPACK_DIR}/system_ext.img" \
  --image "product=${REPACK_DIR}/product.img" \
  --image "vendor=${REPACK_DIR}/vendor.img" \
  --image "odm=${REPACK_DIR}/odm.img")"
echo "${BUDGET_REPORT}"

log "Building raw super.img with lpmake..."
LPMAKE_ARGS=(
  --metadata-size "${SUPER_METADATA_SIZE}"
  --super-name super
  --metadata-slots "${SUPER_METADATA_SLOTS}"
  --device "super:${SUPER_PARTITION_SIZE}"
  --group "${SUPER_GROUP_NAME}:${SUPER_GROUP_SIZE}"
)
for part in ${PARTITION_LIST}; do
  p_img="${REPACK_DIR}/${part}.img"
  p_size="$(stat -Lc%s "${p_img}")"
  LPMAKE_ARGS+=(
    --partition "${part}:readonly:${p_size}:${SUPER_GROUP_NAME}"
    --image "${part}=${p_img}"
  )
done
RAW_SUPER="${REPO_ROOT}/work/super.img"
LPMAKE_ARGS+=(--output "${RAW_SUPER}")
lpmake "${LPMAKE_ARGS[@]}"

SUPER_ACTUAL_BYTES="$(stat -c%s "${RAW_SUPER}")"
log "Created super.img (${SUPER_ACTUAL_BYTES} bytes). Splitting into ${CHUNK_SIZE_MB}M gzip chunks..."
split -b "${CHUNK_SIZE_MB}M" -d -a 3 "${RAW_SUPER}" "${PKG_DIR}/super/raw_"
rm -f "${RAW_SUPER}" "${REPACK_DIR}/system.img" "${REPACK_DIR}/system_ext.img" "${REPACK_DIR}/product.img"

CHUNK_COUNT=0
for chunk in "${PKG_DIR}"/super/raw_*; do
  idx="$(printf '%03d' "${CHUNK_COUNT}")"
  gzip -6 -c "${chunk}" > "${PKG_DIR}/super/super.${idx}.gz"
  rm -f "${chunk}"
  CHUNK_COUNT=$((CHUNK_COUNT + 1))
done

(
  cd "${PKG_DIR}/super"
  sha256sum super.*.gz > SHA256SUMS
)

KERNEL_RELEASE=""
if [[ -s "${META_DIR}/kernel.release" ]]; then
  KERNEL_RELEASE="$(cat "${META_DIR}/kernel.release")"
fi

BUILD_DATE="$(date -u +%Y%m%d)"
cat > "${PKG_DIR}/super/super.meta" <<EOF
EXPECTED_SUPER_BYTES=${SUPER_ACTUAL_BYTES}
SUPER_PARTITION_SIZE=${SUPER_PARTITION_SIZE}
SUPER_GROUP_SIZE=${SUPER_GROUP_SIZE}
SUPER_SIZE_PROFILE=${SUPER_SIZE_PROFILE}
CHUNK_COUNT=${CHUNK_COUNT}
FS_TYPE=${FS_TYPE}
BUILD_DATE=${BUILD_DATE}
KERNEL_RELEASE=${KERNEL_RELEASE}
EOF

cp -f "${BASE_DIR}/boot.img" "${PKG_DIR}/boot.img"
cp -f "${BASE_DIR}/vbmeta.img" "${PKG_DIR}/vbmeta.img"
if [[ -f "${BASE_DIR}/dtbo.img" ]]; then
  cp -f "${BASE_DIR}/dtbo.img" "${PKG_DIR}/dtbo.img"
fi
if [[ -s "${REPO_ROOT}/work/extra_kernels/kernels.list" ]]; then
  log "Bundling extra kernel variants for volume-key selector..."
  mkdir -p "${PKG_DIR}/kernels"
  for vdir in "${REPO_ROOT}/work/extra_kernels"/*/; do
    [[ -d "${vdir}" ]] && cp -a "${vdir}" "${PKG_DIR}/kernels/"
  done
  {
    printf 'default|HyperKernel v1.3 Stable (Balanced / Battery)|%s\n' "${KERNEL_RELEASE}"
    cat "${REPO_ROOT}/work/extra_kernels/kernels.list"
  } > "${PKG_DIR}/kernels/kernels.list"
  (
    cd "${PKG_DIR}/kernels"
    sha256sum */*.gz > SHA256SUMS
  )
fi
cp -a "${REPO_ROOT}/flasher/META-INF" "${PKG_DIR}/META-INF"
chmod 755 "${PKG_DIR}/META-INF/com/google/android/update-binary"

EDITION_SUFFIX=""
if [[ "${FS_TYPE}" == "erofs" && -n "${CUSTOM_KERNEL_URL}" ]]; then
  EDITION_SUFFIX="-liteplus"
fi
ZIP_NAME="HyperOS3-${DEVICE_CODENAME}-${BUILD_DATE}-${FS_TYPE}-${PROFILE_TAG}${EDITION_SUFFIX}.zip"
ZIP_PATH="${OUT_DIR}/${ZIP_NAME}"
log "Creating store-mode flashable recovery ZIP: ${ZIP_NAME}..."
(
  cd "${PKG_DIR}"
  zip -0 -r -q "${ZIP_PATH}" .
)
rm -rf "${PKG_DIR}"

log "Splitting ZIP into ${RELEASE_PART_SIZE} parts for GitHub Releases (<2 GiB/asset)..."
split -b "${RELEASE_PART_SIZE}" -d -a 3 "${ZIP_PATH}" "${RELEASE_DIR}/${ZIP_NAME}.part_"
part_idx=1
for part_file in "${RELEASE_DIR}/${ZIP_NAME}.part_"*; do
  new_name="${RELEASE_DIR}/${ZIP_NAME}.$(printf '%03d' "${part_idx}")"
  mv -f "${part_file}" "${new_name}"
  part_idx=$((part_idx + 1))
done

(
  cd "${OUT_DIR}"
  sha256sum "${ZIP_NAME}" > SHA256SUMS.txt
  cd "${RELEASE_DIR}"
  sha256sum "${ZIP_NAME}".* >> "${OUT_DIR}/SHA256SUMS.txt"
)

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "## HyperOS 3 Port Build Summary (${DEVICE_MODEL} / \`${DEVICE_CODENAME}\`)"
    echo ""
    echo "- **Output ZIP**: \`${ZIP_NAME}\` ($(stat -c%s "${ZIP_PATH}") bytes)"
    echo "- **Filesystem**: \`${FS_TYPE}\`"
    echo "- **Super profile**: \`${SUPER_SIZE_PROFILE}\`"
    if [[ -n "${KERNEL_RELEASE}" ]]; then
      echo "- **Kernel**: \`${KERNEL_RELEASE}\`"
    fi
    echo "- **Super chunks**: \`${CHUNK_COUNT}\` x <= ${CHUNK_SIZE_MB} MiB gzip"
    echo "- **Release parts**: $((part_idx - 1)) file(s) (max ${RELEASE_PART_SIZE} each)"
    echo ""
    echo '```'
    echo "${BUDGET_REPORT}"
    echo '```'
  } >> "${GITHUB_STEP_SUMMARY}"
fi

log "Build complete: ${ZIP_PATH}"
ls -lh "${OUT_DIR}" "${RELEASE_DIR}"
