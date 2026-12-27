#!/usr/bin/env python3
"""Convert Android sparse transfer list + new.dat files into a raw ext4/erofs image.

Supports transfer list versions 1 through 4 (commands: erase, new, zero).
Zero external dependencies.
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

BLOCK_SIZE = 4096


def rangeset(src: str) -> list[tuple[int, int]]:
    """Parse an Android transfer list range string into (begin, end) block tuples."""
    tokens = [int(tok) for tok in src.strip().split(",")]
    if not tokens:
        raise ValueError("Empty rangeset")
    count = tokens[0]
    nums = tokens[1:]
    if len(nums) != count or count % 2 != 0:
        raise ValueError(f"Malformed rangeset length: header={count}, values={len(nums)}")
    return [(nums[i], nums[i + 1]) for i in range(0, len(nums), 2)]


def parse_transfer_list(path: Path) -> tuple[int, int, list[tuple[str, list[tuple[int, int]]]]]:
    """Parse transfer.list and return (version, new_blocks, commands)."""
    with path.open("r", encoding="utf-8") as fh:
        lines = [line.strip() for line in fh if line.strip()]

    if len(lines) < 2:
        raise ValueError(f"Invalid transfer list (too short): {path}")

    version = int(lines[0])
    if version not in (1, 2, 3, 4):
        raise ValueError(f"Unsupported transfer list version: {version}")

    new_blocks = int(lines[1])
    cmd_start = 4 if version >= 2 else 2
    if len(lines) < cmd_start:
        raise ValueError(f"Invalid transfer list header for version {version}: {path}")

    commands: list[tuple[str, list[tuple[int, int]]]] = []
    for line in lines[cmd_start:]:
        parts = line.split(" ")
        cmd = parts[0]
        if cmd in ("erase", "new", "zero"):
            if len(parts) < 2:
                raise ValueError(f"Missing rangeset for command '{cmd}': {line}")
            commands.append((cmd, rangeset(parts[1])))
        elif cmd.isdigit():
            continue
        else:
            raise ValueError(f"Unknown transfer list command: {line}")

    return version, new_blocks, commands


def sdat2img(transfer_list: Path, new_dat: Path, output_img: Path) -> int:
    """Write raw image bytes from transfer_list + new_dat and return final byte size."""
    version, _new_blocks, commands = parse_transfer_list(transfer_list)
    if not new_dat.is_file():
        raise FileNotFoundError(f"Missing new.dat file: {new_dat}")

    max_end_block = 0
    for _cmd, ranges in commands:
        for begin, end in ranges:
            if end < begin:
                raise ValueError(f"Invalid block range [{begin}, {end})")
            if end > max_end_block:
                max_end_block = end

    output_img.parent.mkdir(parents=True, exist_ok=True)
    total_size = max_end_block * BLOCK_SIZE
    zero_block = b"\x00" * BLOCK_SIZE

    with new_dat.open("rb") as dat_fh, output_img.open("wb") as out_fh:
        for cmd, ranges in commands:
            if cmd == "new":
                for begin, end in ranges:
                    block_count = end - begin
                    out_fh.seek(begin * BLOCK_SIZE)
                    remaining = block_count
                    while remaining > 0:
                        chunk_blocks = min(remaining, 256)
                        data = dat_fh.read(chunk_blocks * BLOCK_SIZE)
                        if len(data) != chunk_blocks * BLOCK_SIZE:
                            raise EOFError(
                                f"Unexpected EOF in {new_dat} while reading "
                                f"{chunk_blocks} blocks for [{begin}, {end})"
                            )
                        out_fh.write(data)
                        remaining -= chunk_blocks
            elif cmd == "zero" or (cmd == "erase" and version >= 2):
                for begin, end in ranges:
                    out_fh.seek(begin * BLOCK_SIZE)
                    for _ in range(end - begin):
                        out_fh.write(zero_block)

        out_fh.truncate(total_size)

    actual_size = os.path.getsize(output_img)
    return actual_size


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Convert Android sdat to raw image")
    parser.add_argument("transfer_list", type=Path, help="Path to <part>.transfer.list")
    parser.add_argument("new_dat", type=Path, help="Path to <part>.new.dat")
    parser.add_argument(
        "output_img",
        type=Path,
        nargs="?",
        default=Path("system.img"),
        help="Output raw image path (default: system.img)",
    )
    args = parser.parse_args(argv)

    size_bytes = sdat2img(args.transfer_list, args.new_dat, args.output_img)
    print(f"Created {args.output_img} ({size_bytes} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
