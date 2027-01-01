#!/usr/bin/env python3
"""Patch LineageOS audio@6.0-impl.sm6150.so to skip PrimaryDevice::setMode slot_id0 spin loop."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

# Thumb-2: cmp.w r9, #2; itt eq; ldrb.w r0, [sp, #0x70]; cmp r0, #'0'; beq 0x17cb0; ldrb.w ...
ORIG_SEQ = bytes.fromhex("b9 f1 02 0f 04 bf bd f8 70 00 30 28 51 d0 bd f8")
# Replace beq 0x17cb0 (51 d0) with 16-bit Thumb nop (00 bf) so setMode never loops on slot_id0.
PATCHED_SEQ = bytes.fromhex("b9 f1 02 0f 04 bf bd f8 70 00 30 28 00 bf bd f8")


def patch_audio_hal_binary(binary_path: Path, strict: bool = False) -> str:
    """NOP the ``vendor.calls.slot_id0 == '0'`` retry branch inside PrimaryDevice::setMode.

    Returns one of: ``patched``, ``already_patched``, ``not_found``.
    """
    data = binary_path.read_bytes()
    orig_count = data.count(ORIG_SEQ)
    patched_count = data.count(PATCHED_SEQ)

    if patched_count == 1 and orig_count == 0:
        return "already_patched"
    if orig_count == 1:
        idx = data.find(ORIG_SEQ)
        out = data[:idx] + PATCHED_SEQ + data[idx + len(ORIG_SEQ) :]
        binary_path.write_bytes(out)
        return "patched"

    msg = (
        f"audio@6.0-impl.sm6150.so patch sequence count mismatch in {binary_path}: "
        f"orig={orig_count}, patched={patched_count}"
    )
    if strict:
        raise ValueError(msg)
    print(f"WARNING: {msg}", file=sys.stderr)
    return "not_found"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Patch audio@6.0-impl.sm6150.so PrimaryDevice::setMode spin loop"
    )
    parser.add_argument("binary_paths", nargs="+", type=Path)
    parser.add_argument("--strict", action="store_true", help="Fail if sequence is not matched")
    args = parser.parse_args(argv)

    for path in args.binary_paths:
        status = patch_audio_hal_binary(path, strict=args.strict)
        print(f"audio@6.0-impl.sm6150.so: {status} ({path})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
