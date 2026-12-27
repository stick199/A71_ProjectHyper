#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/config/a71.conf"

export PATH="${REPO_ROOT}/tools/bin:${PATH}"

BASE_ROM_URL="${BASE_ROM_URL:?BASE_ROM_URL is required}"
DONOR_ROM_URL="${DONOR_ROM_URL:?DONOR_ROM_URL is required}"

DL_DIR="${REPO_ROOT}/work/downloads"
BASE_DIR="${REPO_ROOT}/work/images/base"
DONOR_DIR="${REPO_ROOT}/work/images/donor"
mkdir -p "${DL_DIR}" "${BASE_DIR}" "${DONOR_DIR}"

log() {
  echo "[01_fetch_and_extract] $*"
}

is_sparse_img() {
  python3 - "$1" <<'PY'
import sys
with open(sys.argv[1], "rb") as fh:
    magic = fh.read(4)
sys.exit(0 if magic == b"\x3a\xff\x26\xed" else 1)
PY
}

desparse_if_needed() {
  local img="$1"
  if is_sparse_img "${img}"; then
    log "Converting sparse image ${img} to raw..."
    local raw="${img}.raw"
    simg2img "${img}" "${raw}"
    mv -f "${raw}" "${img}"
  fi
}

verify_archive_not_html() {
  local archive="$1"
  python3 - "$archive" <<'PY'
import sys
path = sys.argv[1]
with open(path, "rb") as fh:
    head = fh.read(512)
if not head:
    print(f"ERROR: Downloaded file is empty: {path}", file=sys.stderr)
    sys.exit(1)
low = head.lstrip().lower()
if low.startswith((b"<!doctype", b"<html", b"<?xml")):
    print(
        f"ERROR: Downloaded file appears to be HTML/XML instead of a ROM archive: {path}",
        file=sys.stderr,
    )
    sys.exit(1)
# Check common archive magic signatures (zip, gzip, 7z, ustar tar at offset 257).
valid = (
    head.startswith(b"PK\x03\x04")
    or head.startswith(b"PK\x05\x06")
    or head.startswith(b"\x1f\x8b")
    or head.startswith(b"7z\xbc\xaf\x27\x1c")
)
if not valid:
    with open(path, "rb") as fh:
        fh.seek(257)
        valid = fh.read(5) == b"ustar"
if not valid:
    print(
        f"ERROR: Unrecognized archive magic bytes for {path}: {head[:16].hex()}",
        file=sys.stderr,
    )
    sys.exit(1)
PY
}

download_file() {
  local url="$1"
  local out_name="$2"
  log "Downloading ${out_name}..."
  aria2c -x 8 -s 8 -k 1M --user-agent="Wget/1.21" \
    --file-allocation=none --allow-overwrite=true \
    --max-tries=5 --retry-wait=5 -d "${DL_DIR}" -o "${out_name}" "${url}"
  verify_archive_not_html "${DL_DIR}/${out_name}"
}

extract_payload_subset() {
  local payload_bin="$1"
  local wanted_space="$2"
  local out_dir="$3"

  local available
  available="$(payload-dumper-go -l "${payload_bin}" 2>/dev/null || true)"
  local to_extract=""
  for part in ${wanted_space}; do
    if echo "${available}" | grep -Eq "(^|[[:space:],])${part}([[:space:],(]|$)"; then
      to_extract+="${part},"
    fi
  done
  to_extract="${to_extract%,}"

  if [[ -z "${to_extract}" ]]; then
    echo "ERROR: None of the requested partitions (${wanted_space}) found in ${payload_bin}" >&2
    exit 1
  fi

  log "Extracting payload partitions (${to_extract}) -> ${out_dir}"
  payload-dumper-go -p "${to_extract}" -o "${out_dir}" "${payload_bin}"
}

extract_zip_raw_parts() {
  local archive="$1"
  local entries="$2"
  local raw_parts="$3"
  local out_dir="$4"
  for rpart in ${raw_parts}; do
    local entry
    entry="$(echo "${entries}" | grep -E "(^|/)${rpart}(_a)?\.img$" | head -n 1 || true)"
    if [[ -n "${entry}" ]]; then
      unzip -q -o -j "${archive}" "${entry}" -d "${out_dir}"
      local base_name
      base_name="$(basename "${entry}")"
      if [[ "${base_name}" != "${rpart}.img" ]]; then
        mv -f "${out_dir}/${base_name}" "${out_dir}/${rpart}.img"
      fi
    fi
  done
}

unpack_super_into_dir() {
  local super_img="$1"
  local lp_out="$2"
  local logical_parts="$3"
  local out_dir="$4"
  local role="$5"

  desparse_if_needed "${super_img}"
  mkdir -p "${lp_out}"
  lpunpack "${super_img}" "${lp_out}"
  rm -f "${super_img}"

  for part in ${logical_parts}; do
    # Handle A/B donor naming (e.g. system_a.img) gracefully.
    local found
    found="$(find "${lp_out}" -type f \( -name "${part}.img" -o -name "${part}_a.img" \) | head -n 1 || true)"
    if [[ -n "${found}" ]]; then
      mv -f "${found}" "${out_dir}/${part}.img"
    else
      log "${role}: optional logical partition ${part} not present in super.img"
    fi
  done
}

extract_rom_archive() {
  local archive="$1"
  local logical_parts="$2"
  local raw_parts="$3"
  local out_dir="$4"
  local role="$5"

  local tmp_dir="${DL_DIR}/extract_${role}"
  rm -rf "${tmp_dir}"
  mkdir -p "${tmp_dir}"

  local wanted_all="${logical_parts}"
  if [[ -n "${raw_parts}" ]]; then
    wanted_all="${logical_parts} ${raw_parts}"
  fi

  local entries=""
  case "${archive}" in
    *.zip)
      entries="$(unzip -Z1 "${archive}")"
      ;;
    *.tgz|*.tar.gz)
      entries="$(tar -tzf "${archive}")"
      ;;
    *.tar)
      entries="$(tar -tf "${archive}")"
      ;;
    *)
      entries="$(7z l -ba "${archive}" | awk '{print $NF}')"
      ;;
  esac

  if echo "${entries}" | grep -Eq '(^|/)payload\.bin$'; then
    log "${role}: detected payload.bin OTA format"
    local p_entry
    p_entry="$(echo "${entries}" | grep -E '(^|/)payload\.bin$' | head -n 1)"
    unzip -q -o -j "${archive}" "${p_entry}" -d "${tmp_dir}"
    rm -f "${archive}"
    extract_payload_subset "${tmp_dir}/payload.bin" "${wanted_all}" "${out_dir}"
    rm -f "${tmp_dir}/payload.bin"

  elif echo "${entries}" | grep -Eq '\.new\.dat(\.br)?$'; then
    log "${role}: detected sdat/brotli ROM format"
    unzip -q -o "${archive}" -d "${tmp_dir}"
    rm -f "${archive}"
    for part in ${logical_parts}; do
      local tl br dat
      tl="$(find "${tmp_dir}" -type f -name "${part}.transfer.list" | head -n 1 || true)"
      br="$(find "${tmp_dir}" -type f -name "${part}.new.dat.br" | head -n 1 || true)"
      dat="$(find "${tmp_dir}" -type f -name "${part}.new.dat" | head -n 1 || true)"
      if [[ -n "${tl}" && -n "${br}" ]]; then
        log "${role}: decompressing ${part}.new.dat.br..."
        brotli -d -f "${br}" -o "${tmp_dir}/${part}.new.dat"
        dat="${tmp_dir}/${part}.new.dat"
        rm -f "${br}"
      fi
      if [[ -n "${tl}" && -n "${dat}" ]]; then
        python3 "${REPO_ROOT}/scripts/sdat2img.py" "${tl}" "${dat}" "${out_dir}/${part}.img"
        rm -f "${dat}" "${tl}"
      else
        log "${role}: optional partition ${part} not present in sdat archive"
      fi
    done
    for rpart in ${raw_parts}; do
      local rimg
      rimg="$(find "${tmp_dir}" -type f -name "${rpart}.img" | head -n 1 || true)"
      if [[ -n "${rimg}" ]]; then
        cp -f "${rimg}" "${out_dir}/${rpart}.img"
      fi
    done

  elif [[ "${archive}" == *.zip ]] && echo "${entries}" | grep -Eq '(^|/)super\.img\.zst$'; then
    log "${role}: detected zstd-compressed super.img.zst format"
    local s_entry
    s_entry="$(echo "${entries}" | grep -E '(^|/)super\.img\.zst$' | head -n 1)"
    unzip -q -o -j "${archive}" "${s_entry}" -d "${tmp_dir}"
    if [[ -n "${raw_parts}" ]]; then
      extract_zip_raw_parts "${archive}" "${entries}" "${raw_parts}" "${out_dir}"
    fi
    rm -f "${archive}"
    log "${role}: decompressing super.img.zst..."
    zstd -d --rm "${tmp_dir}/super.img.zst" -o "${tmp_dir}/super.img"
    unpack_super_into_dir "${tmp_dir}/super.img" "${tmp_dir}/lp_out" "${logical_parts}" "${out_dir}" "${role}"

  elif [[ "${archive}" == *.zip ]] && echo "${entries}" | grep -Eq '(^|/)super\.img\.[0-9]+$'; then
    log "${role}: detected split sparse super.img.N format"
    mapfile -t split_entries < <(echo "${entries}" | grep -E '(^|/)super\.img\.[0-9]+$' | sort -V)
    if [[ "${#split_entries[@]}" -eq 0 ]]; then
      echo "ERROR: No split super.img.N entries matched in ${archive}" >&2
      exit 1
    fi
    for se in "${split_entries[@]}"; do
      unzip -q -o -j "${archive}" "${se}" -d "${tmp_dir}"
    done
    if [[ -n "${raw_parts}" ]]; then
      extract_zip_raw_parts "${archive}" "${entries}" "${raw_parts}" "${out_dir}"
    fi
    rm -f "${archive}"
    mapfile -t local_chunks < <(find "${tmp_dir}" -maxdepth 1 -type f -name 'super.img.*' | sort -V)
    log "${role}: combining ${#local_chunks[@]} split super chunks with simg2img..."
    simg2img "${local_chunks[@]}" "${tmp_dir}/super.img"
    rm -f "${local_chunks[@]}"
    unpack_super_into_dir "${tmp_dir}/super.img" "${tmp_dir}/lp_out" "${logical_parts}" "${out_dir}" "${role}"

  elif echo "${entries}" | grep -Eq '(^|/)super\.img$'; then
    log "${role}: detected fastboot super.img format"
    local super_img=""
    if [[ "${archive}" == *.zip ]]; then
      local s_entry
      s_entry="$(echo "${entries}" | grep -E '(^|/)super\.img$' | head -n 1)"
      unzip -q -o -j "${archive}" "${s_entry}" -d "${tmp_dir}"
      if [[ -n "${raw_parts}" ]]; then
        extract_zip_raw_parts "${archive}" "${entries}" "${raw_parts}" "${out_dir}"
      fi
      rm -f "${archive}"
      super_img="${tmp_dir}/super.img"
    else
      case "${archive}" in
        *.tgz|*.tar.gz)
          tar -xzf "${archive}" -C "${tmp_dir}"
          ;;
        *)
          7z x -y -o"${tmp_dir}" "${archive}" >/dev/null
          ;;
      esac
      rm -f "${archive}"
      super_img="$(find "${tmp_dir}" -type f -name "super.img" | head -n 1)"
      for rpart in ${raw_parts}; do
        local rimg
        rimg="$(find "${tmp_dir}" -type f \( -name "${rpart}.img" -o -name "${rpart}_a.img" \) | head -n 1 || true)"
        if [[ -n "${rimg}" ]]; then
          cp -f "${rimg}" "${out_dir}/${rpart}.img"
        fi
      done
    fi
    unpack_super_into_dir "${super_img}" "${tmp_dir}/lp_out" "${logical_parts}" "${out_dir}" "${role}"

  elif [[ "${archive}" == *.zip ]] && echo "${entries}" | grep -Eq '(^|/)images/(system|system_ext|product|mi_ext|vendor|odm)(_a)?\.img(\.zst)?$'; then
    log "${role}: detected standalone images/<partition>.img(.zst) format"
    for part in ${logical_parts}; do
      local entry
      entry="$(echo "${entries}" | grep -E "(^|/)images/${part}(_a)?\.img(\.zst)?$" | head -n 1 || true)"
      if [[ -n "${entry}" ]]; then
        unzip -q -o -j "${archive}" "${entry}" -d "${tmp_dir}"
        local fname
        fname="$(basename "${entry}")"
        if [[ "${fname}" == *.zst ]]; then
          local unz="${fname%.zst}"
          log "${role}: decompressing ${fname}..."
          zstd -d --rm "${tmp_dir}/${fname}" -o "${tmp_dir}/${unz}"
          fname="${unz}"
        fi
        desparse_if_needed "${tmp_dir}/${fname}"
        mv -f "${tmp_dir}/${fname}" "${out_dir}/${part}.img"
      else
        log "${role}: optional partition ${part} not present in images/"
      fi
    done
    if [[ -n "${raw_parts}" ]]; then
      extract_zip_raw_parts "${archive}" "${entries}" "${raw_parts}" "${out_dir}"
    fi
    rm -f "${archive}"

  else
    echo "ERROR: Unsupported ROM archive format for ${role}: ${archive}" >&2
    exit 1
  fi

  rm -rf "${tmp_dir}"
  log "${role}: extraction complete (archive removed to free disk space)."
}

guess_ext() {
  local url="$1"
  local clean="${url%%\?*}"
  clean="${clean%/download}"
  case "${clean}" in
    *.tgz) echo "tgz" ;;
    *.tar.gz) echo "tar.gz" ;;
    *.zip) echo "zip" ;;
    *) echo "zip" ;;
  esac
}

BASE_FILE="base_rom.$(guess_ext "${BASE_ROM_URL}")"
download_file "${BASE_ROM_URL}" "${BASE_FILE}"
extract_rom_archive "${DL_DIR}/${BASE_FILE}" "${BASE_LOGICAL_PARTITIONS}" "${BASE_RAW_PARTITIONS}" "${BASE_DIR}" "base"

DONOR_FILE="donor_rom.$(guess_ext "${DONOR_ROM_URL}")"
download_file "${DONOR_ROM_URL}" "${DONOR_FILE}"
extract_rom_archive "${DL_DIR}/${DONOR_FILE}" "${DONOR_PARTITIONS}" "" "${DONOR_DIR}" "donor"

log "Verifying mandatory extracted images..."
for req in "${BASE_DIR}/boot.img" "${BASE_DIR}/vendor.img" "${BASE_DIR}/odm.img" \
           "${DONOR_DIR}/system.img" "${DONOR_DIR}/system_ext.img" "${DONOR_DIR}/product.img"; do
  if [[ ! -s "${req}" ]]; then
    echo "ERROR: Mandatory image missing or empty after extraction: ${req}" >&2
    exit 1
  fi
done

if [[ ! -s "${BASE_DIR}/dtbo.img" ]]; then
  log "WARNING: base dtbo.img not found (flasher will skip dtbo if absent)"
fi

ls -lh "${BASE_DIR}" "${DONOR_DIR}"
df -h /
