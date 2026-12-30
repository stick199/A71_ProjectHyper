#!/usr/bin/env python3
"""Snapshot and reconcile Android fs_config and file_contexts metadata.

Handles e2fsdroid/mkfs.erofs formats cleanly, escapes regex metacharacters in
file_contexts paths, and assigns sensible defaults for newly added/merged files.
"""

from __future__ import annotations

import argparse
import os
import re
import stat
import struct
import sys
from pathlib import Path

_INVALID_SELINUX_CONTEXTS = {
    "u:object_r:system_bin_file:s0",
    "u:object_r:mi_ext_file:s0",
}

_FC_TYPE_FLAGS = {"--", "-d", "-l", "-c", "-b", "-s", "-p"}
_LITERAL_FC_PATTERN_RE = re.compile(r"^(?:[A-Za-z0-9_/-]|\\\.)+$")


def _escape_fc_path(mount_path: str) -> str:
    """Escape regex metacharacters in a file_contexts path (leaves '/' literal)."""
    return re.escape(mount_path)


def _mount_prefix(part_name: str, rel_posix: str) -> str:
    """Map an extracted partition-relative path to its Android fs_config path."""
    if part_name == "system":
        if not rel_posix:
            return "/"
        return f"/{rel_posix}"
    if not rel_posix:
        return f"/{part_name}"
    return f"/{part_name}/{rel_posix}"


def _fs_config_key(part_name: str, rel_posix: str) -> str:
    """Return the path key used in fs_config lines (no leading slash except root)."""
    if part_name == "system":
        return rel_posix if rel_posix else "/"
    return f"{part_name}/{rel_posix}" if rel_posix else part_name


def _default_mode_uid_gid(rel_posix: str, is_dir: bool, is_link: bool) -> tuple[int, int, str]:
    """Return (uid, gid, octal_mode) defaults matching Android partition layout."""
    if is_link:
        return (0, 0, "0777")
    parts = rel_posix.split("/") if rel_posix else []
    in_bin = "bin" in parts or "xbin" in parts
    if is_dir:
        if in_bin:
            return (0, 2000, "0755")
        return (0, 0, "0755")
    if in_bin:
        return (0, 2000, "0755")
    return (0, 0, "0644")


def _default_selinux_context(part_name: str, rel_posix: str) -> str:
    """Choose a valid default SELinux label based on partition and path."""
    parts = rel_posix.split("/") if rel_posix else []
    if part_name in ("vendor", "odm"):
        if parts and parts[0] == "etc":
            return "u:object_r:vendor_configs_file:s0"
        return "u:object_r:vendor_file:s0"
    if ("lib" in parts or "lib64" in parts) and rel_posix.endswith(".so"):
        return "u:object_r:system_lib_file:s0"
    return "u:object_r:system_file:s0"


def _sanitize_selinux_context(ctx: str | None, part_name: str, rel_posix: str) -> str | None:
    """Reject missing or invalid/donor-only SELinux contexts so callers fall back safely."""
    del part_name, rel_posix
    if not ctx:
        return None
    cleaned = ctx.strip()
    if not cleaned or cleaned in _INVALID_SELINUX_CONTEXTS or ":mi_ext_file:" in cleaned:
        return None
    return cleaned


def parse_vfs_capability_xattr(raw: bytes) -> int | None:
    """Parse Linux security.capability xattr (v1/v2/v3 little-endian) into a bitmask."""
    if len(raw) < 12:
        return None
    magic_etc = struct.unpack_from("<I", raw, 0)[0]
    version = (magic_etc >> 24) & 0xFF
    if version == 1:
        _, perm0, _ = struct.unpack_from("<3I", raw, 0)
        caps = perm0
    elif version in (2, 3):
        if len(raw) < 20:
            return None
        _, perm0, _, perm1, _ = struct.unpack_from("<5I", raw, 0)
        caps = perm0 | (perm1 << 32)
    else:
        return None
    return caps if caps > 0 else None


def _get_fs_capabilities(path: Path) -> int | None:
    """Read security.capability xattr if supported by host OS/filesystem."""
    if not hasattr(os, "getxattr"):
        return None
    try:
        raw = os.getxattr(path, "security.capability", follow_symlinks=False)
    except OSError:
        return None
    return parse_vfs_capability_xattr(raw)


class FileContextsMatcher:
    """Android libselinux-compatible file_contexts matcher (last-match-wins)."""

    def __init__(
        self,
        exact_rules: dict[tuple[str, str | None], tuple[int, str]],
        regex_rules: list[tuple[int, str | None, re.Pattern[str], str]],
    ) -> None:
        self._exact_rules = exact_rules
        self._regex_rules = regex_rules

    @classmethod
    def from_file(cls, path: Path) -> "FileContextsMatcher":
        exact_rules: dict[tuple[str, str | None], tuple[int, str]] = {}
        regex_rules: list[tuple[int, str | None, re.Pattern[str], str]] = []
        idx = 0
        for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) == 2:
                pat, ftype, ctx = parts[0], None, parts[1]
            elif len(parts) >= 3 and parts[1] in _FC_TYPE_FLAGS:
                pat, ftype, ctx = parts[0], parts[1], parts[2]
            else:
                continue
            if ctx == "<<none>>" or ctx in _INVALID_SELINUX_CONTEXTS or ":mi_ext_file:" in ctx:
                continue
            if _LITERAL_FC_PATTERN_RE.fullmatch(pat):
                literal = pat.replace(r"\.", ".")
                exact_rules[(literal, ftype)] = (idx, ctx)
            else:
                try:
                    compiled = re.compile(f"^(?:{pat})$")
                except re.error:
                    continue
                regex_rules.append((idx, ftype, compiled, ctx))
            idx += 1
        return cls(exact_rules, regex_rules)

    def lookup(self, mount_path: str, is_dir: bool, is_link: bool) -> str | None:
        ftype = "-d" if is_dir else ("-l" if is_link else "--")
        best_idx = -1
        best_ctx: str | None = None
        for cand_type in (ftype, None):
            hit = self._exact_rules.get((mount_path, cand_type))
            if hit is not None and hit[0] > best_idx:
                best_idx, best_ctx = hit
        for idx, rf, compiled, ctx in reversed(self._regex_rules):
            if idx <= best_idx:
                break
            if (rf is None or rf == ftype) and compiled.fullmatch(mount_path):
                return ctx
        return best_ctx


def _get_selinux_xattr(path: Path) -> str | None:
    """Read security.selinux xattr if supported by host OS/filesystem."""
    if not hasattr(os, "getxattr"):
        return None
    try:
        raw = os.getxattr(path, "security.selinux", follow_symlinks=False)
        ctx = raw.decode("utf-8", errors="ignore").rstrip("\x00").strip()
        return ctx or None
    except OSError:
        return None


def _walk_tree(root_dir: Path) -> list[tuple[str, Path, bool, bool]]:
    """Return sorted list of (rel_posix, full_path, is_dir, is_link) including root."""
    entries: list[tuple[str, Path, bool, bool]] = [("", root_dir, True, False)]
    for dirpath, dirnames, filenames in os.walk(root_dir, followlinks=False):
        dirnames.sort()
        filenames.sort()
        base = Path(dirpath)
        for name in dirnames:
            full = base / name
            rel = full.relative_to(root_dir).as_posix()
            is_link = full.is_symlink()
            entries.append((rel, full, not is_link, is_link))
        for name in filenames:
            full = base / name
            rel = full.relative_to(root_dir).as_posix()
            is_link = full.is_symlink()
            entries.append((rel, full, False, is_link))
    return entries


def _write_lf(path: Path, lines: list[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = "\n".join(lines)
    if text:
        text += "\n"
    path.write_bytes(text.encode("utf-8"))


def _fallback_fc_line(part_name: str) -> tuple[str, str]:
    """Return (pattern, full_line) universal fallback SELinux rule so /, lost+found, and /<part>/lost+found match."""
    pattern = "/.*"
    ctx = "u:object_r:vendor_file:s0" if part_name in ("vendor", "odm") else "u:object_r:system_file:s0"
    return pattern, f"{pattern} {ctx}"


def _special_fs_config_entries(part_name: str) -> list[tuple[str, str]]:
    """Special root and lost+found entries required by AOSP e2fsdroid canned_fs_config."""
    entries: list[tuple[str, str]] = [
        ("", " 0 0 0755"),
        ("/", "/ 0 0 0755"),
        ("lost+found", "lost+found 0 0 0700"),
    ]
    if part_name != "system":
        entries.append((part_name, f"{part_name} 0 0 0755"))
        entries.append((f"{part_name}/lost+found", f"{part_name}/lost+found 0 0 0700"))
    return entries


def snapshot(
    root_dir: Path,
    part_name: str,
    out_fs_config: Path,
    out_file_contexts: Path,
    fallback_fc: Path | None = None,
) -> int:
    """Walk root_dir and emit fs_config and file_contexts files."""
    if not root_dir.is_dir():
        raise FileNotFoundError(f"Partition directory does not exist: {root_dir}")

    matcher = (
        FileContextsMatcher.from_file(fallback_fc)
        if fallback_fc is not None and fallback_fc.is_file()
        else None
    )

    fallback_pat, fallback_line = _fallback_fc_line(part_name)
    fs_lines: list[str] = []
    emitted_fs_keys: set[str] = set()
    fc_lines: list[str] = [fallback_line]

    for sp_key, sp_line in _special_fs_config_entries(part_name):
        if sp_key not in emitted_fs_keys:
            fs_lines.append(sp_line)
            emitted_fs_keys.add(sp_key)

    for rel, full, is_dir, is_link in _walk_tree(root_dir):
        key = _fs_config_key(part_name, rel)
        fc_path = _mount_prefix(part_name, rel)

        try:
            st = os.lstat(full)
            uid = st.st_uid
            gid = st.st_gid
            mode_oct = f"{stat.S_IMODE(st.st_mode):04o}"
        except OSError:
            uid, gid, mode_oct = _default_mode_uid_gid(rel, is_dir, is_link)

        # Preserve authentic Android UIDs/GIDs when run as root on Linux; only
        # fall back to Android defaults when unprivileged or on Windows.
        is_root = hasattr(os, "geteuid") and os.geteuid() == 0
        if not is_root and (uid >= 1000 and uid not in (1000, 1001, 1002, 2000) or os.name == "nt"):
            uid, gid, mode_oct = _default_mode_uid_gid(rel, is_dir, is_link)

        # e2fsdroid/mkfs.erofs canned_fs_config expects 4 columns (path uid gid mode),
        # with optional capabilities=0x... as column 5 for non-symlinks.
        if key not in emitted_fs_keys:
            line = f"{key} {uid} {gid} {mode_oct}"
            if not is_link:
                caps = _get_fs_capabilities(full)
                if caps:
                    line += f" capabilities=0x{caps:x}"
            fs_lines.append(line)
            emitted_fs_keys.add(key)

        ctx = _sanitize_selinux_context(_get_selinux_xattr(full), part_name, rel)
        if ctx is None and matcher is not None:
            ctx = matcher.lookup(fc_path, is_dir, is_link)
        if ctx is None:
            ctx = _default_selinux_context(part_name, rel)
        escaped = _escape_fc_path(fc_path)
        if escaped != fallback_pat:
            fc_lines.append(f"{escaped} {ctx}")

    _write_lf(out_fs_config, fs_lines)
    _write_lf(out_file_contexts, fc_lines)
    return len(fs_lines)


def _parse_fs_config(path: Path) -> dict[str, str]:
    entries: dict[str, str] = {}
    if not path.is_file():
        return entries
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        raw = line.rstrip("\r\n")
        if not raw or not raw.strip():
            continue
        # Preserve leading space: " 0 0 0755" maps to key "" (AOSP root entry).
        key = raw.split(" ", 1)[0]
        entries[key] = raw
    return entries


def _parse_file_contexts(path: Path) -> dict[str, str]:
    entries: dict[str, str] = {}
    if not path.is_file():
        return entries
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        key = stripped.split(None, 1)[0]
        entries[key] = stripped
    return entries


def sync(root_dir: Path, part_name: str, fs_config_path: Path, file_contexts_path: Path) -> tuple[int, int]:
    """Reconcile fs_config and file_contexts with current contents of root_dir.

    Prunes entries for deleted files and appends defaults for added files.
    Returns (added_count, pruned_count).
    """
    if not root_dir.is_dir():
        raise FileNotFoundError(f"Partition directory does not exist: {root_dir}")

    existing_fs = _parse_fs_config(fs_config_path)
    existing_fc = _parse_file_contexts(file_contexts_path)

    fallback_pat, fallback_line = _fallback_fc_line(part_name)
    special_entries = _special_fs_config_entries(part_name)
    new_fs_lines: list[str] = []
    emitted_fs_keys: set[str] = set()
    new_fc_lines: list[str] = [existing_fc.get(fallback_pat, fallback_line)]
    live_fs_keys: set[str] = set()
    added = 0

    for sp_key, sp_line in special_entries:
        if sp_key not in emitted_fs_keys:
            new_fs_lines.append(existing_fs.get(sp_key, sp_line))
            emitted_fs_keys.add(sp_key)
            live_fs_keys.add(sp_key)

    for rel, full, is_dir, is_link in _walk_tree(root_dir):
        key = _fs_config_key(part_name, rel)
        fc_path = _mount_prefix(part_name, rel)
        escaped = _escape_fc_path(fc_path)

        live_fs_keys.add(key)

        if key not in emitted_fs_keys:
            if key in existing_fs:
                # Normalize any legacy 5-column symlink line down to 4 columns.
                parts = existing_fs[key].split()
                if len(parts) >= 5 and is_link:
                    new_fs_lines.append(" ".join(parts[:4]))
                else:
                    new_fs_lines.append(existing_fs[key])
            else:
                uid, gid, mode_oct = _default_mode_uid_gid(rel, is_dir, is_link)
                line = f"{key} {uid} {gid} {mode_oct}"
                if not is_link:
                    caps = _get_fs_capabilities(full)
                    if caps:
                        line += f" capabilities=0x{caps:x}"
                new_fs_lines.append(line)
                added += 1
            emitted_fs_keys.add(key)

        if escaped != fallback_pat:
            if escaped in existing_fc:
                fc_entry = existing_fc[escaped]
                fc_parts = fc_entry.rsplit(None, 1)
                ctx_val = fc_parts[1] if len(fc_parts) == 2 else ""
                if _sanitize_selinux_context(ctx_val, part_name, rel) is None:
                    new_fc_lines.append(f"{fc_parts[0]} {_default_selinux_context(part_name, rel)}")
                else:
                    new_fc_lines.append(fc_entry)
            else:
                ctx = _sanitize_selinux_context(_get_selinux_xattr(full), part_name, rel)
                if ctx is None:
                    ctx = _default_selinux_context(part_name, rel)
                new_fc_lines.append(f"{escaped} {ctx}")

    pruned = len(set(existing_fs.keys()) - live_fs_keys)
    _write_lf(fs_config_path, new_fs_lines)
    _write_lf(file_contexts_path, new_fc_lines)
    return added, pruned


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Snapshot and sync Android fs_config/file_contexts")
    sub = parser.add_subparsers(dest="command", required=True)

    p_snap = sub.add_parser("snapshot", help="Capture fs_config and file_contexts from extracted dir")
    p_snap.add_argument("root_dir", type=Path)
    p_snap.add_argument("part_name")
    p_snap.add_argument("out_fs_config", type=Path)
    p_snap.add_argument("out_file_contexts", type=Path)
    p_snap.add_argument("--fallback-fc", type=Path, default=None, help="Donor *_file_contexts fallback matcher")

    p_sync = sub.add_parser("sync", help="Reconcile fs_config and file_contexts after edits")
    p_sync.add_argument("root_dir", type=Path)
    p_sync.add_argument("part_name")
    p_sync.add_argument("fs_config", type=Path)
    p_sync.add_argument("file_contexts", type=Path)

    args = parser.parse_args(argv)

    if args.command == "snapshot":
        count = snapshot(
            args.root_dir,
            args.part_name,
            args.out_fs_config,
            args.out_file_contexts,
            fallback_fc=args.fallback_fc,
        )
        print(f"Snapshotted {count} entries for {args.part_name}")
    elif args.command == "sync":
        added, pruned = sync(args.root_dir, args.part_name, args.fs_config, args.file_contexts)
        print(f"Synced {args.part_name}: added={added}, pruned={pruned}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
