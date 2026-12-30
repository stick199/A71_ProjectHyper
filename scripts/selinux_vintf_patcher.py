#!/usr/bin/env python3
"""Patch donor SELinux CIL/context files, init rc mi_ext hooks, and validate super budget."""

from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path

MIN_SUPER_METADATA_HEADROOM = 4 * 1024 * 1024  # 4 MiB safety margin for LP metadata


def load_patterns(list_path: Path) -> list[re.Pattern[str]]:
    patterns: list[re.Pattern[str]] = []
    if not list_path.is_file():
        return patterns
    for line in list_path.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        patterns.append(re.compile(stripped))
    return patterns


def _split_cil_top_level(text: str) -> list[str]:
    """Split CIL text into top-level blocks (preserving comments and blank lines)."""
    blocks: list[str] = []
    buf: list[str] = []
    depth = 0
    in_string = False
    escaped = False

    for line in text.splitlines(keepends=True):
        if depth == 0:
            stripped = line.lstrip()
            if not stripped or stripped.startswith(";"):
                blocks.append(line)
                continue

        buf.append(line)
        for ch in line:
            if escaped:
                escaped = False
                continue
            if ch == "\\" and in_string:
                escaped = True
                continue
            if ch == '"':
                in_string = not in_string
                continue
            if in_string:
                continue
            if ch == ";":
                # Ignore rest of line for paren counting.
                break
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1

        if depth <= 0:
            blocks.append("".join(buf))
            buf = []
            depth = 0

    if buf:
        blocks.append("".join(buf))
    return blocks


_SIMPLE_TYPEATTR_RE = re.compile(
    r"^(\s*\(typeattributeset\s+\S+\s+\()([^()]+)(\)\s*\)\s*)$",
    re.S,
)


def strip_cil_file(path: Path, patterns: list[re.Pattern[str]]) -> int:
    """Remove top-level S-expression blocks matching any pattern from a .cil file.

    For simple ``(typeattributeset <attr> (<tok1> <tok2> ...))`` blocks with no
    nested expressions, strips only matching member tokens so unrelated domains
    keep their membership (dropping the block only if zero tokens remain).
    """
    text = path.read_text(encoding="utf-8", errors="replace")
    blocks = _split_cil_top_level(text)
    kept: list[str] = []
    removed = 0
    for block in blocks:
        stripped = block.lstrip()
        if stripped.startswith("(") and any(p.search(block) for p in patterns):
            m = _SIMPLE_TYPEATTR_RE.match(block)
            if m:
                prefix, body, suffix = m.groups()
                tokens = body.split()
                kept_tokens = [tok for tok in tokens if not any(p.search(tok) for p in patterns)]
                if len(kept_tokens) < len(tokens):
                    removed += len(tokens) - len(kept_tokens)
                    if kept_tokens:
                        sep = "\n  " if "\n" in body else " "
                        kept.append(f"{prefix}{sep.join(kept_tokens)}{suffix}")
                    continue
            removed += 1
            continue
        kept.append(block)
    if removed:
        out = "".join(kept).replace("\r\n", "\n")
        path.write_bytes(out.encode("utf-8"))
    return removed


def strip_contexts_file(path: Path, patterns: list[re.Pattern[str]]) -> int:
    """Remove matching lines from *_file_contexts / *_service_contexts / *_hwservice_contexts."""
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    kept: list[str] = []
    removed = 0
    for line in lines:
        stripped = line.strip()
        if stripped and not stripped.startswith("#") and any(p.search(line) for p in patterns):
            removed += 1
            continue
        kept.append(line)
    if removed:
        text = "\n".join(kept)
        if text:
            text += "\n"
        path.write_bytes(text.encode("utf-8"))
    return removed


def strip_selinux_dir(selinux_dir: Path, patterns_file: Path) -> tuple[int, int]:
    """Strip conflicting rules/contexts under selinux_dir. Returns (files_touched, items_removed)."""
    patterns = load_patterns(patterns_file)
    if not patterns or not selinux_dir.is_dir():
        return (0, 0)

    files_touched = 0
    total_removed = 0
    for path in sorted(selinux_dir.rglob("*")):
        if not path.is_file():
            continue
        name = path.name
        if name.endswith(".cil"):
            removed = strip_cil_file(path, patterns)
        elif name.endswith("_contexts") or name.endswith("file_contexts"):
            removed = strip_contexts_file(path, patterns)
        else:
            continue
        if removed:
            files_touched += 1
            total_removed += removed
    return files_touched, total_removed


def _strip_standalone_token(block: str, token: str) -> tuple[str, bool]:
    """Remove standalone permission token from a CIL block while collapsing spaces."""
    pat = re.compile(rf"(?<![A-Za-z0-9_]){re.escape(token)}(?![A-Za-z0-9_])")
    if not pat.search(block):
        return block, False
    updated = pat.sub("", block)
    updated = re.sub(r"[ \t]{2,}", " ", updated)
    updated = re.sub(r"\(\s+", "(", updated)
    updated = re.sub(r"\s+\)", ")", updated)
    return updated, True


def patch_vendor_cil(cil_path: Path, vers: str | None = None, permissive: bool = False) -> dict[str, int]:
    """Patch LineageOS vendor_sepolicy.cil for HyperOS 3 secilc compatibility."""
    text = cil_path.read_text(encoding="utf-8", errors="replace").replace("\r\n", "\n")
    if not vers:
        m = re.search(r"\b(?:kernel|init)_(\d{6})\b", text)
        vers = m.group(1) if m else "202504"

    blocks = _split_cil_top_level(text)
    kept: list[str] = []
    stats = {
        "dropped_nlmsg": 0,
        "trimmed_nlmsg": 0,
        "dropped_qti": 0,
        "trimmed_firmware_load": 0,
        "dropped_firmware_load": 0,
        "added_permissive": 0,
    }
    qti_re = re.compile(r"^\(dontaudit\s+vendor-qti-testscripts\b")

    for block in blocks:
        stripped = block.lstrip()
        if not stripped.startswith("("):
            kept.append(block)
            continue
        if "(nlmsg " in block:
            stats["dropped_nlmsg"] += 1
            continue
        if qti_re.match(stripped):
            stats["dropped_qti"] += 1
            continue

        updated = block
        updated, changed_nlmsg = _strip_standalone_token(updated, "nlmsg")
        if changed_nlmsg:
            if re.search(r"\(\s*\)", updated):
                stats["dropped_nlmsg"] += 1
                continue
            stats["trimmed_nlmsg"] += 1

        if stripped.startswith("(dontaudit "):
            updated, changed_fw = _strip_standalone_token(updated, "firmware_load")
            if changed_fw:
                if re.search(r"\(\s*\)", updated):
                    stats["dropped_firmware_load"] += 1
                    continue
                stats["trimmed_firmware_load"] += 1

        kept.append(updated)

    out = "".join(kept).replace("\r\n", "\n")
    if permissive:
        existing_lines = {ln.strip() for ln in out.splitlines()}
        perm_rules = [
            f"(allow init_{vers} kernel_{vers} (security (setenforce)))",
            f"(allow init_{vers} selinuxfs_{vers} (dir (getattr search open read)))",
            f"(allow init_{vers} selinuxfs_{vers} (file (getattr open read write)))",
            "(typepermissive init)",
        ]
        to_add = [r for r in perm_rules if r not in existing_lines]
        if to_add:
            if out and not out.endswith("\n"):
                out += "\n"
            out += "\n".join(to_add) + "\n"
            stats["added_permissive"] = len(to_add)

    if out.count("(") != out.count(")"):
        raise ValueError(
            f"Unbalanced parentheses in patched CIL {cil_path}: "
            f"'('={out.count('(')} ')'={out.count(')')}"
        )

    cil_path.write_bytes(out.encode("utf-8"))
    return stats


def patch_vendor_property_contexts(vpc_path: Path) -> int:
    """Remap missing donor-absent vendor_fingerprint_prop context to vendor_default_prop."""
    text = vpc_path.read_text(encoding="utf-8", errors="replace").replace("\r\n", "\n")
    old_ctx = "u:object_r:vendor_fingerprint_prop:s0"
    new_ctx = "u:object_r:vendor_default_prop:s0"
    count = text.count(old_ctx)
    if count:
        vpc_path.write_bytes(text.replace(old_ctx, new_ctx).encode("utf-8"))
    return count


def patch_init_dir(init_dir: Path) -> tuple[int, int]:
    """Comment out donor mi_ext mount/wait triggers inside init.*.rc files."""
    if not init_dir.is_dir():
        return (0, 0)

    mi_ext_re = re.compile(r"^\s*(mount|mount_all|wait)\b.*\bmi_ext\b")
    files_touched = 0
    lines_commented = 0
    for rc_file in sorted(init_dir.rglob("*.rc")):
        if not rc_file.is_file():
            continue
        lines = rc_file.read_text(encoding="utf-8", errors="replace").splitlines()
        changed = False
        new_lines: list[str] = []
        for line in lines:
            if not line.lstrip().startswith("#") and mi_ext_re.search(line):
                new_lines.append(f"# [a71-port] {line}")
                lines_commented += 1
                changed = True
            else:
                new_lines.append(line)
        if changed:
            text = "\n".join(new_lines) + "\n"
            rc_file.write_bytes(text.encode("utf-8"))
            files_touched += 1
    return files_touched, lines_commented


def check_budget(super_size: int, group_size: int, images: list[tuple[str, Path]]) -> tuple[bool, str]:
    """Validate partition image sizes fit inside group_size and super_size."""
    lines: list[str] = []
    lines.append(f"Super partition size : {super_size:,} bytes ({super_size / (1024 ** 2):.2f} MiB)")
    lines.append(f"Dynamic group limit  : {group_size:,} bytes ({group_size / (1024 ** 2):.2f} MiB)")

    errors: list[str] = []
    if group_size > super_size - MIN_SUPER_METADATA_HEADROOM:
        errors.append(
            f"group_size ({group_size}) leaves less than {MIN_SUPER_METADATA_HEADROOM} bytes "
            f"metadata headroom inside super_size ({super_size})"
        )

    total = 0
    lines.append("Logical partitions:")
    for name, path in images:
        if not path.is_file():
            errors.append(f"Missing image for partition '{name}': {path}")
            lines.append(f"  - {name:<12}: MISSING ({path})")
            continue
        size = os.path.getsize(path)
        total += size
        lines.append(f"  - {name:<12}: {size:>14,} bytes ({size / (1024 ** 2):>8.2f} MiB)")

    free = group_size - total
    lines.append(f"Total used           : {total:,} bytes ({total / (1024 ** 2):.2f} MiB)")
    lines.append(f"Remaining headroom   : {free:,} bytes ({free / (1024 ** 2):.2f} MiB)")

    if total > group_size:
        errors.append(
            f"Partitions exceed dynamic group limit by {total - group_size:,} bytes "
            f"({(total - group_size) / (1024 ** 2):.2f} MiB)"
        )

    if errors:
        lines.append("BUDGET CHECK: FAILED")
        for err in errors:
            lines.append(f"  ERROR: {err}")
        return False, "\n".join(lines)

    lines.append("BUDGET CHECK: OK")
    return True, "\n".join(lines)


def _parse_image_spec(spec: str) -> tuple[str, Path]:
    if "=" not in spec:
        raise argparse.ArgumentTypeError(f"Expected name=path, got: {spec}")
    name, path = spec.split("=", 1)
    if not name or not path:
        raise argparse.ArgumentTypeError(f"Invalid image spec: {spec}")
    return name, Path(path)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="SELinux/init patcher and super budget checker")
    sub = parser.add_subparsers(dest="command", required=True)

    p_se = sub.add_parser("strip-selinux", help="Strip conflicting donor SELinux CIL/context entries")
    p_se.add_argument("--dir", type=Path, required=True)
    p_se.add_argument("--patterns", type=Path, required=True)

    p_vcil = sub.add_parser("patch-vendor-cil", help="Patch base vendor_sepolicy.cil for HyperOS 3 secilc")
    p_vcil.add_argument("--cil", type=Path, required=True)
    p_vcil.add_argument("--vers-file", type=Path, default=None)
    p_vcil.add_argument("--permissive", action="store_true")
    p_vcil.add_argument("--prop-contexts", type=Path, default=None)

    p_init = sub.add_parser("patch-init", help="Comment out mi_ext mount lines in init rc files")
    p_init.add_argument("--dir", type=Path, required=True)

    p_bud = sub.add_parser("check-budget", help="Validate logical partition sizes against super limits")
    p_bud.add_argument("--super-size", type=int, required=True)
    p_bud.add_argument("--group-size", type=int, required=True)
    p_bud.add_argument("--image", action="append", type=_parse_image_spec, required=True)

    args = parser.parse_args(argv)

    if args.command == "strip-selinux":
        files_touched, removed = strip_selinux_dir(args.dir, args.patterns)
        print(f"SELinux strip complete: files={files_touched}, removed={removed}")
        return 0
    if args.command == "patch-vendor-cil":
        vers: str | None = None
        if args.vers_file is not None and args.vers_file.is_file():
            vers = args.vers_file.read_text(encoding="utf-8", errors="replace").strip() or None
        stats = patch_vendor_cil(args.cil, vers=vers, permissive=args.permissive)
        if args.prop_contexts is not None and args.prop_contexts.is_file():
            stats["remapped_prop_contexts"] = patch_vendor_property_contexts(args.prop_contexts)
        summary = ", ".join(f"{k}={v}" for k, v in stats.items())
        print(f"Vendor CIL patch complete: {summary}")
        return 0
    if args.command == "patch-init":
        files_touched, commented = patch_init_dir(args.dir)
        print(f"Init patch complete: files={files_touched}, commented={commented}")
        return 0
    if args.command == "check-budget":
        ok, report = check_budget(args.super_size, args.group_size, args.image)
        print(report)
        return 0 if ok else 1
    return 1


if __name__ == "__main__":
    sys.exit(main())
