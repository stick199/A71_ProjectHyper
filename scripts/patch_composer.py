#!/usr/bin/env python3
"""Patch LineageOS composer@2.4-service to skip unknown QTI vendor HWC commands."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

ORIG_SEQ = bytes.fromhex("c97e052920070036c92640b9")
PATCHED_SEQ = bytes.fromhex("c97e05291f2003d5c92640b9")


def patch_composer_binary(binary_path: Path, strict: bool = False) -> str:
    """Patch ``tbz w0, #0, err`` to ARM64 ``nop`` after executeCommand returns false.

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
        f"composer@2.4 patch sequence count mismatch in {binary_path}: "
        f"orig={orig_count}, patched={patched_count}"
    )
    if strict:
        raise ValueError(msg)
    print(f"WARNING: {msg}", file=sys.stderr)
    return "not_found"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Patch composer@2.4-service unknown command abort")
    parser.add_argument("binary_path", type=Path)
    parser.add_argument("--strict", action="store_true", help="Fail if sequence is not matched")
    args = parser.parse_args(argv)

    status = patch_composer_binary(args.binary_path, strict=args.strict)
    print(f"composer@2.4 patch status for {args.binary_path}: {status}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
