#!/usr/bin/env python3
"""Patch Android fstab files to mount logical partitions as EROFS first."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

EXT4_ONLY_OPTS = {
    "nobarrier",
    "journal_checksum",
    "noauto_da_alloc",
    "discard",
    "delalloc",
    "nodelalloc",
}
EXT4_ONLY_PREFIXES = (
    "barrier=",
    "errors=",
    "data=",
    "inode_readahead_blks=",
)


def _strip_ext4_opts(mnt_flags: str) -> str:
    kept: list[str] = []
    for opt in mnt_flags.split(","):
        o = opt.strip()
        if not o:
            continue
        if o in EXT4_ONLY_OPTS or any(o.startswith(p) for p in EXT4_ONLY_PREFIXES):
            continue
        kept.append(o)
    return ",".join(kept) if kept else "ro"


def patch_erofs_fstab(fstab_path: Path, partitions: list[str]) -> int:
    """Insert erofs mount lines before matching ext4 lines (idempotent).

    Returns the number of erofs lines inserted.
    """
    target_set = set(partitions)
    raw = fstab_path.read_text(encoding="utf-8", errors="replace")
    lines = raw.splitlines()

    existing_erofs: set[str] = set()
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        cols = stripped.split()
        if len(cols) >= 5 and cols[2] == "erofs" and cols[0] in target_set:
            existing_erofs.add(cols[0])

    out_lines: list[str] = []
    added = 0
    for line in lines:
        stripped = line.strip()
        if stripped and not stripped.startswith("#"):
            cols = stripped.split()
            if (
                len(cols) >= 5
                and cols[0] in target_set
                and cols[2] == "ext4"
                and cols[0] not in existing_erofs
            ):
                erofs_flags = _strip_ext4_opts(cols[3])
                erofs_line = f"{cols[0]}\t{cols[1]}\terofs\t{erofs_flags}\t{cols[4]}"
                if len(cols) > 5:
                    erofs_line += "\t" + "\t".join(cols[5:])
                out_lines.append(erofs_line)
                existing_erofs.add(cols[0])
                added += 1
        out_lines.append(line)

    if added > 0:
        text = "\n".join(out_lines) + "\n"
        fstab_path.write_bytes(text.encode("utf-8"))
    return added


def disable_zram_fstab(fstab_path: Path) -> int:
    """Comment out active /dev/block/zram0 swap lines (idempotent, LF-only).

    Returns the number of zram0 lines commented out.
    """
    raw = fstab_path.read_text(encoding="utf-8", errors="replace").replace("\r\n", "\n")
    lines = raw.splitlines()
    out_lines: list[str] = []
    changed = 0
    for line in lines:
        stripped = line.lstrip()
        if stripped and not stripped.startswith("#") and stripped.startswith("/dev/block/zram0"):
            cols = stripped.split()
            if len(cols) >= 3 and cols[0] == "/dev/block/zram0" and cols[2] == "swap":
                out_lines.append(f"# [a71-port] {line}")
                changed += 1
                continue
        out_lines.append(line)
    if changed > 0:
        fstab_path.write_bytes(("\n".join(out_lines) + "\n").encode("utf-8"))
    return changed


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Patch Android fstab for EROFS mounts")
    sub = parser.add_subparsers(dest="command", required=True)

    p_erofs = sub.add_parser("patch-erofs", help="Add erofs entries before ext4 logical mounts")
    p_erofs.add_argument("fstab_path", type=Path)
    p_erofs.add_argument(
        "--partitions",
        nargs="+",
        default=["system", "system_ext", "product"],
    )

    p_zram = sub.add_parser("disable-zram", help="Comment out /dev/block/zram0 swap entries")
    p_zram.add_argument("fstab_path", type=Path)

    args = parser.parse_args(argv)
    if args.command == "patch-erofs":
        added = patch_erofs_fstab(args.fstab_path, args.partitions)
        print(f"Patched {args.fstab_path}: added={added} erofs entries")
    elif args.command == "disable-zram":
        changed = disable_zram_fstab(args.fstab_path)
        print(f"Patched {args.fstab_path}: disabled={changed} zram entries")
    return 0


if __name__ == "__main__":
    sys.exit(main())
