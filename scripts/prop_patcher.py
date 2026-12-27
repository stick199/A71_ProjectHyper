#!/usr/bin/env python3
"""Merge, set, or remove Android build.prop entries without duplicating keys.

Preserves comments and blank lines. Always writes Unix LF line endings.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path


def _parse_kv(line: str) -> tuple[str, str] | None:
    stripped = line.strip()
    if not stripped or stripped.startswith("#") or "=" not in stripped:
        return None
    key, value = stripped.split("=", 1)
    key = key.strip()
    if not key:
        return None
    return key, value


def _read_lines(path: Path) -> list[str]:
    if not path.is_file():
        return []
    return path.read_text(encoding="utf-8", errors="replace").splitlines()


def _write_lines(path: Path, lines: list[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = "\n".join(lines)
    if text:
        text += "\n"
    path.write_bytes(text.encode("utf-8"))


def merge_props(base_path: Path, extra_path: Path, out_path: Path) -> int:
    """Merge extra_path properties into base_path and write to out_path.

    Existing keys are updated in place (collapsing any duplicates in base_path).
    New keys from extra_path are appended cleanly. Returns count of applied keys.
    """
    base_lines = _read_lines(base_path)
    extra_lines = _read_lines(extra_path)

    overrides: dict[str, str] = {}
    override_order: list[str] = []
    for line in extra_lines:
        parsed = _parse_kv(line)
        if parsed is None:
            continue
        key, val = parsed
        if key not in overrides:
            override_order.append(key)
        overrides[key] = val

    result: list[str] = []
    seen_keys: set[str] = set()
    for line in base_lines:
        parsed = _parse_kv(line)
        if parsed is None:
            result.append(line)
            continue
        key, _val = parsed
        if key in seen_keys:
            # Drop duplicate definitions so the file stays canonical.
            continue
        seen_keys.add(key)
        if key in overrides:
            result.append(f"{key}={overrides[key]}")
        else:
            result.append(line)

    new_entries = [f"{k}={overrides[k]}" for k in override_order if k not in seen_keys]
    if new_entries:
        if result and result[-1] != "":
            result.append("")
        result.append(f"# Merged from {extra_path.name}")
        result.extend(new_entries)

    _write_lines(out_path, result)
    return len(overrides)


def set_props(prop_path: Path, pairs: list[str]) -> int:
    """Set one or more key=value entries in prop_path."""
    overrides: dict[str, str] = {}
    order: list[str] = []
    for pair in pairs:
        parsed = _parse_kv(pair)
        if parsed is None:
            raise ValueError(f"Invalid key=value argument: {pair}")
        key, val = parsed
        if key not in overrides:
            order.append(key)
        overrides[key] = val

    lines = _read_lines(prop_path)
    result: list[str] = []
    seen: set[str] = set()
    for line in lines:
        parsed = _parse_kv(line)
        if parsed is None:
            result.append(line)
            continue
        key, _val = parsed
        if key in seen:
            continue
        seen.add(key)
        if key in overrides:
            result.append(f"{key}={overrides[key]}")
        else:
            result.append(line)

    for key in order:
        if key not in seen:
            result.append(f"{key}={overrides[key]}")

    _write_lines(prop_path, result)
    return len(overrides)


def remove_props(prop_path: Path, keys: list[str]) -> int:
    """Remove specified property keys from prop_path. Returns count removed."""
    targets = set(keys)
    lines = _read_lines(prop_path)
    result: list[str] = []
    removed = 0
    for line in lines:
        parsed = _parse_kv(line)
        if parsed is not None and parsed[0] in targets:
            removed += 1
            continue
        result.append(line)
    _write_lines(prop_path, result)
    return removed


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Android build.prop patching helper")
    sub = parser.add_subparsers(dest="command", required=True)

    p_merge = sub.add_parser("merge", help="Merge extra prop file into base prop file")
    p_merge.add_argument("base_prop", type=Path)
    p_merge.add_argument("extra_prop", type=Path)
    p_merge.add_argument("out_prop", type=Path)

    p_set = sub.add_parser("set", help="Set key=value properties in place")
    p_set.add_argument("prop_file", type=Path)
    p_set.add_argument("pairs", nargs="+", help="key=value entries")

    p_rm = sub.add_parser("remove", help="Remove property keys in place")
    p_rm.add_argument("prop_file", type=Path)
    p_rm.add_argument("keys", nargs="+", help="Property keys to remove")

    args = parser.parse_args(argv)

    if args.command == "merge":
        count = merge_props(args.base_prop, args.extra_prop, args.out_prop)
        print(f"Merged {count} keys into {args.out_prop}")
    elif args.command == "set":
        count = set_props(args.prop_file, args.pairs)
        print(f"Set {count} keys in {args.prop_file}")
    elif args.command == "remove":
        count = remove_props(args.prop_file, args.keys)
        print(f"Removed {count} matching lines from {args.prop_file}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
