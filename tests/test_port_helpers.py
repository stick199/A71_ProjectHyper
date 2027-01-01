from __future__ import annotations

import re
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = REPO_ROOT / "scripts"
sys.path.insert(0, str(SCRIPTS_DIR))

import fs_config_sync
import fstab_patcher
import patch_audio_hal
import patch_composer
import prop_patcher
import sdat2img
import selinux_vintf_patcher


class PropPatcherTests(unittest.TestCase):
    def test_merge_updates_in_place_collapses_duplicates_and_appends(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            base = t / "base.prop"
            extra = t / "extra.prop"
            out = t / "out.prop"

            base.write_text(
                "# Header comment\n"
                "ro.sf.lcd_density=440\n"
                "ro.keep.me=true\n"
                "ro.sf.lcd_density=400\n",
                encoding="utf-8",
            )
            extra.write_text(
                "# Override comment\n"
                "ro.sf.lcd_density=420\n"
                "ro.new.flag=1\n",
                encoding="utf-8",
            )

            count = prop_patcher.merge_props(base, extra, out)
            self.assertEqual(count, 2)
            lines = out.read_text(encoding="utf-8").splitlines()
            self.assertIn("# Header comment", lines)
            self.assertIn("ro.keep.me=true", lines)
            self.assertEqual(lines.count("ro.sf.lcd_density=420"), 1)
            self.assertNotIn("ro.sf.lcd_density=440", lines)
            self.assertNotIn("ro.sf.lcd_density=400", lines)
            self.assertIn("ro.new.flag=1", lines)

    def test_set_and_remove_props(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            prop = Path(tmp) / "build.prop"
            prop.write_text("a=1\nb=2\n", encoding="utf-8")

            prop_patcher.set_props(prop, ["b=20", "c=30"])
            self.assertEqual(
                prop.read_text(encoding="utf-8").splitlines(),
                ["a=1", "b=20", "c=30"],
            )

            removed = prop_patcher.remove_props(prop, ["a", "missing"])
            self.assertEqual(removed, 1)
            self.assertEqual(
                prop.read_text(encoding="utf-8").splitlines(),
                ["b=20", "c=30"],
            )


class Sdat2ImgTests(unittest.TestCase):
    def test_v4_transfer_list_erase_new_zero(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            tl = t / "system.transfer.list"
            dat = t / "system.new.dat"
            out = t / "system.img"

            block0 = b"A" * 4096
            block2 = b"B" * 4096
            dat.write_bytes(block0 + block2)
            tl.write_text(
                "4\n"
                "4\n"
                "0\n"
                "0\n"
                "erase 2,0,4\n"
                "new 4,0,1,2,3\n"
                "zero 2,1,2\n",
                encoding="utf-8",
            )

            size = sdat2img.sdat2img(tl, dat, out)
            self.assertEqual(size, 4 * 4096)
            data = out.read_bytes()
            self.assertEqual(data[0:4096], block0)
            self.assertEqual(data[4096:8192], b"\x00" * 4096)
            self.assertEqual(data[8192:12288], block2)
            self.assertEqual(data[12288:16384], b"\x00" * 4096)


class FsConfigSyncTests(unittest.TestCase):
    def test_snapshot_and_sync_prune_add_and_escape_regex(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            root = t / "product"
            (root / "bin").mkdir(parents=True)
            (root / "lib64").mkdir(parents=True)
            (root / "app" / "OldApp").mkdir(parents=True)
            (root / "app" / "OldApp" / "OldApp.apk").write_bytes(b"old")
            (root / "bin" / "keep_tool").write_bytes(b"bin")

            fs_cfg = t / "product_fs_config"
            fc_cfg = t / "product_file_contexts"

            total = fs_config_sync.snapshot(root, "product", fs_cfg, fc_cfg)
            self.assertGreaterEqual(total, 5)

            # Remove OldApp and add new files with regex metacharacters
            (root / "app" / "OldApp" / "OldApp.apk").unlink()
            (root / "app" / "OldApp").rmdir()
            (root / "lib64" / "libstdc++.so").write_bytes(b"so")
            (root / "bin" / "new_tool").write_bytes(b"tool")

            added, pruned = fs_config_sync.sync(root, "product", fs_cfg, fc_cfg)
            self.assertEqual(added, 2)
            self.assertEqual(pruned, 2)

            fs_text = fs_cfg.read_text(encoding="utf-8")
            fc_text = fc_cfg.read_text(encoding="utf-8")

            fs_lines = fs_text.splitlines()
            self.assertIn(" 0 0 0755", fs_lines)
            self.assertIn("/ 0 0 0755", fs_lines)
            self.assertIn("lost+found 0 0 0700", fs_lines)
            self.assertIn("product/lost+found 0 0 0700", fs_lines)
            self.assertEqual(sum(1 for ln in fs_lines if ln.startswith("product ")), 1)
            self.assertEqual(sum(1 for ln in fs_lines if ln.startswith("/ ")), 1)
            self.assertNotIn("OldApp", fs_text)
            self.assertNotIn("OldApp", fc_text)
            self.assertIn("product/bin/new_tool 0 2000 0755", fs_text)
            self.assertIn("product/lib64/libstdc++.so 0 0 0644", fs_text)
            self.assertIn(r"/product/lib64/libstdc\+\+\.so u:object_r:system_lib_file:s0", fc_text)
            self.assertIn(r"/product/bin/new_tool u:object_r:system_file:s0", fc_text)
            self.assertNotIn("system_bin_file", fc_text)

            # Every emitted regex pattern in file_contexts must compile cleanly
            fc_lines = fc_text.splitlines()
            self.assertEqual(fc_lines[0], "/.* u:object_r:system_file:s0")
            self.assertEqual(fc_lines.count(fc_lines[0]), 1)
            for line in fc_lines:
                pattern = line.split(None, 1)[0]
                re.compile(pattern)

    def test_symlink_emits_four_column_fs_config_and_system_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            root = t / "system"
            (root / "bin").mkdir(parents=True)
            target = root / "bin" / "toybox"
            target.write_bytes(b"bin")
            link = root / "bin" / "sh_link"
            try:
                link.symlink_to("toybox")
                has_link = True
            except OSError:
                has_link = False

            fs_cfg = t / "system_fs_config"
            fc_cfg = t / "system_file_contexts"
            fs_config_sync.snapshot(root, "system", fs_cfg, fc_cfg)

            fc_lines = fc_cfg.read_text(encoding="utf-8").splitlines()
            self.assertEqual(fc_lines[0], "/.* u:object_r:system_file:s0")
            self.assertEqual(fc_lines.count(fc_lines[0]), 1)

            if has_link:
                fs_lines = fs_cfg.read_text(encoding="utf-8").splitlines()
                link_lines = [ln for ln in fs_lines if ln.startswith("bin/sh_link ")]
                self.assertEqual(len(link_lines), 1)
                self.assertEqual(len(link_lines[0].split()), 4)
                self.assertNotIn("toybox", link_lines[0])

                # Also verify legacy 5-column lines are normalized to 4 columns during sync
                fs_cfg.write_text(
                    "\n".join(
                        "bin/sh_link 0 0 0777 toybox" if ln.startswith("bin/sh_link ") else ln
                        for ln in fs_lines
                    )
                    + "\n",
                    encoding="utf-8",
                )
                fs_config_sync.sync(root, "system", fs_cfg, fc_cfg)
                normalized = [
                    ln
                    for ln in fs_cfg.read_text(encoding="utf-8").splitlines()
                    if ln.startswith("bin/sh_link ")
                ]
                self.assertEqual(normalized, ["bin/sh_link 0 0 0777"])
                fc_after = fc_cfg.read_text(encoding="utf-8").splitlines()
                self.assertEqual(fc_after[0], "/.* u:object_r:system_file:s0")
                self.assertEqual(fc_after.count(fc_after[0]), 1)

    def test_fallback_file_contexts_last_match_wins_and_file_types(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fc_file = Path(tmp) / "plat_file_contexts"
            fc_file.write_text(
                "# Comment line\n"
                "/system/bin(/.*)? u:object_r:system_file:s0\n"
                "/system/bin/sh -- u:object_r:shell_exec:s0\n"
                "/system/bin/sh -l u:object_r:system_file:s0\n"
                "/system/bin/init u:object_r:init_exec:s0\n"
                "/system/app -d u:object_r:system_app_dir:s0\n"
                "/system/app/foo\\.apk u:object_r:apk_data_file:s0\n"
                "/system/bin/skip <<none>>\n"
                "/system/bin/mi_bad u:object_r:mi_ext_file:s0\n"
                "/system/bin/old_bad u:object_r:system_bin_file:s0\n"
                "/system/vendor/lib.* u:object_r:vendor_file:s0\n"
                "/system/vendor/lib64/special\\.so u:object_r:same_process_hal_file:s0\n",
                encoding="utf-8",
            )
            matcher = fs_config_sync.FileContextsMatcher.from_file(fc_file)
            self.assertEqual(matcher.lookup("/system/bin/init", False, False), "u:object_r:init_exec:s0")
            self.assertEqual(matcher.lookup("/system/bin/sh", False, False), "u:object_r:shell_exec:s0")
            self.assertEqual(matcher.lookup("/system/bin/sh", False, True), "u:object_r:system_file:s0")
            self.assertEqual(matcher.lookup("/system/app", True, False), "u:object_r:system_app_dir:s0")
            self.assertEqual(matcher.lookup("/system/app/foo.apk", False, False), "u:object_r:apk_data_file:s0")
            # <<none>>, mi_ext_file, and system_bin_file are skipped so earlier /system/bin(/.*)? wins
            self.assertEqual(matcher.lookup("/system/bin/skip", False, False), "u:object_r:system_file:s0")
            self.assertEqual(matcher.lookup("/system/bin/mi_bad", False, False), "u:object_r:system_file:s0")
            self.assertEqual(matcher.lookup("/system/bin/old_bad", False, False), "u:object_r:system_file:s0")
            # Later literal rule beats earlier regex rule
            self.assertEqual(
                matcher.lookup("/system/vendor/lib64/special.so", False, False),
                "u:object_r:same_process_hal_file:s0",
            )
            self.assertEqual(
                matcher.lookup("/system/vendor/lib64/other.so", False, False),
                "u:object_r:vendor_file:s0",
            )

    def test_parse_vfs_capability_xattr(self) -> None:
        import struct

        # v1 (12 bytes)
        v1 = struct.pack("<3I", 0x01000000, 0x000000C0, 0)
        self.assertEqual(fs_config_sync.parse_vfs_capability_xattr(v1), 0xC0)
        # v2 (20 bytes, 64-bit mask)
        v2 = struct.pack("<5I", 0x02000000, 0x00000020, 0, 0x00000001, 0)
        self.assertEqual(fs_config_sync.parse_vfs_capability_xattr(v2), (1 << 32) | 0x20)
        # v3 (24 bytes, vfs_ns_cap_data)
        v3 = struct.pack("<6I", 0x03000000, 0x00002000, 0, 0, 0, 0)
        self.assertEqual(fs_config_sync.parse_vfs_capability_xattr(v3), 0x2000)
        # zero/short/unknown version
        self.assertIsNone(fs_config_sync.parse_vfs_capability_xattr(struct.pack("<3I", 0x01000000, 0, 0)))
        self.assertIsNone(fs_config_sync.parse_vfs_capability_xattr(b"\x00" * 8))
        self.assertIsNone(fs_config_sync.parse_vfs_capability_xattr(struct.pack("<5I", 0x09000000, 1, 0, 0, 0)))

    def test_sync_sanitizes_mi_ext_and_system_bin_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            root = t / "product"
            (root / "bin").mkdir(parents=True)
            (root / "etc").mkdir(parents=True)
            (root / "bin" / "tool").write_bytes(b"x")
            (root / "etc" / "mi.xml").write_bytes(b"x")
            fs_cfg = t / "product_fs_config"
            fc_cfg = t / "product_file_contexts"
            fs_cfg.write_text("", encoding="utf-8")
            fc_cfg.write_text(
                "/.* u:object_r:system_file:s0\n"
                "/product/bin/tool u:object_r:system_bin_file:s0\n"
                "/product/etc/mi\\.xml u:object_r:mi_ext_file:s0\n",
                encoding="utf-8",
            )
            fs_config_sync.sync(root, "product", fs_cfg, fc_cfg)
            fc_text = fc_cfg.read_text(encoding="utf-8")
            self.assertNotIn("system_bin_file", fc_text)
            self.assertNotIn("mi_ext_file", fc_text)
            self.assertIn("/product/bin/tool u:object_r:system_file:s0", fc_text)
            self.assertIn(r"/product/etc/mi\.xml u:object_r:system_file:s0", fc_text)


class SelinuxVintfPatcherTests(unittest.TestCase):
    def test_strip_cil_and_contexts_preserves_balanced_parens(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            se_dir = t / "selinux"
            se_dir.mkdir()
            patterns_file = t / "strip.list"
            patterns_file.write_text("vendor\\.xiaomi\\.hardware\\.\nmi_thermald\n", encoding="utf-8")

            cil = se_dir / "system_ext_sepolicy.cil"
            cil.write_text(
                "(type keep_type)\n"
                "(typeattributeset domain\n"
                "  (mi_thermald)\n"
                ")\n"
                "(allow system_app vendor.xiaomi.hardware.foo (file (read)))\n"
                "(allow system_app keep_type (file (read)))\n",
                encoding="utf-8",
            )
            ctx = se_dir / "system_ext_file_contexts"
            ctx.write_text(
                "/system_ext/bin/good u:object_r:system_file:s0\n"
                "/system_ext/bin/mi_thermald u:object_r:mi_thermald_exec:s0\n",
                encoding="utf-8",
            )

            files_touched, removed = selinux_vintf_patcher.strip_selinux_dir(se_dir, patterns_file)
            self.assertEqual(files_touched, 2)
            self.assertEqual(removed, 3)

            cil_out = cil.read_text(encoding="utf-8")
            self.assertEqual(cil_out.count("("), cil_out.count(")"))
            self.assertIn("keep_type", cil_out)
            self.assertNotIn("mi_thermald", cil_out)
            self.assertNotIn("vendor.xiaomi.hardware.", cil_out)

            ctx_out = ctx.read_text(encoding="utf-8")
            self.assertIn("/system_ext/bin/good", ctx_out)
            self.assertNotIn("mi_thermald", ctx_out)

    def test_patch_init_comments_only_mi_ext_mounts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            init_dir = Path(tmp)
            rc = init_dir / "init.mi.rc"
            rc.write_text(
                "on early-init\n"
                "    mount ext4 /dev/block/mapper/mi_ext /mnt/mi_ext ro\n"
                "    wait /dev/block/mapper/mi_ext\n"
                "    mount tmpfs tmpfs /mnt/keep\n",
                encoding="utf-8",
            )

            files_touched, commented = selinux_vintf_patcher.patch_init_dir(init_dir)
            self.assertEqual(files_touched, 1)
            self.assertEqual(commented, 2)
            out = rc.read_text(encoding="utf-8")
            self.assertIn("# [a71-port]     mount ext4 /dev/block/mapper/mi_ext", out)
            self.assertIn("# [a71-port]     wait /dev/block/mapper/mi_ext", out)
            self.assertIn("    mount tmpfs tmpfs /mnt/keep", out)

    def test_check_budget_pass_fail_and_headroom(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            img1 = t / "system.img"
            img2 = t / "vendor.img"
            img1.write_bytes(b"\x00" * (10 * 1024 * 1024))
            img2.write_bytes(b"\x00" * (5 * 1024 * 1024))

            ok, report = selinux_vintf_patcher.check_budget(
                super_size=32 * 1024 * 1024,
                group_size=20 * 1024 * 1024,
                images=[("system", img1), ("vendor", img2)],
            )
            self.assertTrue(ok, report)

            ok_over, report_over = selinux_vintf_patcher.check_budget(
                super_size=32 * 1024 * 1024,
                group_size=12 * 1024 * 1024,
                images=[("system", img1), ("vendor", img2)],
            )
            self.assertFalse(ok_over, report_over)

            ok_headroom, report_headroom = selinux_vintf_patcher.check_budget(
                super_size=20 * 1024 * 1024,
                group_size=18 * 1024 * 1024,
                images=[("system", img1), ("vendor", img2)],
            )
            self.assertFalse(ok_headroom, report_headroom)

    def test_patch_vendor_cil_strips_qpr2_and_adds_permissive_idempotently(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cil = Path(tmp) / "vendor_sepolicy.cil"
            cil.write_text(
                "(allow ot_rcp self (netlink_route_socket (nlmsg)))\n"
                "(allow ot_rcp self (netlink_route_socket (nlmsg_read nlmsg_readpriv)))\n"
                "(allow hal_foo self (netlink_route_socket (read nlmsg nlmsg_write)))\n"
                "(allowx ot_rcp self (nlmsg netlink_route_socket (0x12 0x16)))\n"
                "(dontaudit vendor-qti-testscripts kernel_202504 (system (module_load firmware_load)))\n"
                "(dontaudit other_dom kernel_202504 (system (module_load firmware_load)))\n"
                "(dontaudit only_fw kernel_202504 (system (firmware_load)))\n",
                encoding="utf-8",
            )
            stats1 = selinux_vintf_patcher.patch_vendor_cil(cil, vers="202504", permissive=True)
            self.assertEqual(stats1["dropped_nlmsg"], 2)
            self.assertEqual(stats1["trimmed_nlmsg"], 1)
            self.assertEqual(stats1["dropped_qti"], 1)
            self.assertEqual(stats1["trimmed_firmware_load"], 1)
            self.assertEqual(stats1["dropped_firmware_load"], 1)
            self.assertEqual(stats1["added_permissive"], 4)

            out = cil.read_text(encoding="utf-8")
            self.assertEqual(out.count("("), out.count(")"))
            self.assertIsNone(re.search(r"(?<![A-Za-z0-9_])nlmsg(?![A-Za-z0-9_])", out))
            self.assertIn("(allow ot_rcp self (netlink_route_socket (nlmsg_read nlmsg_readpriv)))", out)
            self.assertIn("(allow hal_foo self (netlink_route_socket (read nlmsg_write)))", out)
            self.assertNotIn("vendor-qti-testscripts", out)
            self.assertNotIn("firmware_load", out)
            self.assertIn("(dontaudit other_dom kernel_202504 (system (module_load)))", out)
            self.assertIn("(allow init_202504 kernel_202504 (security (setenforce)))", out)
            self.assertIn("(allow init_202504 selinuxfs_202504 (dir (getattr search open read)))", out)
            self.assertIn("(allow init_202504 selinuxfs_202504 (file (getattr open read write)))", out)
            self.assertIn("(typepermissive init)", out)

            stats2 = selinux_vintf_patcher.patch_vendor_cil(cil, vers="202504", permissive=True)
            self.assertEqual(stats2["added_permissive"], 0)
            self.assertEqual(cil.read_text(encoding="utf-8"), out)

    def test_patch_vendor_property_contexts_remaps_fingerprint_prop(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            vpc = Path(tmp) / "vendor_property_contexts"
            vpc.write_text(
                "vendor.keep.prop u:object_r:vendor_default_prop:s0\n"
                "vendor.finger.down u:object_r:vendor_fingerprint_prop:s0\n",
                encoding="utf-8",
            )
            self.assertEqual(selinux_vintf_patcher.patch_vendor_property_contexts(vpc), 1)
            text = vpc.read_text(encoding="utf-8")
            self.assertNotIn("vendor_fingerprint_prop", text)
            self.assertIn("vendor.finger.down u:object_r:vendor_default_prop:s0", text)
            self.assertEqual(selinux_vintf_patcher.patch_vendor_property_contexts(vpc), 0)


class FstabPatcherTests(unittest.TestCase):
    def test_patch_erofs_real_a71_fstab_and_idempotency(self) -> None:
        sample = (
            "#<src> <mnt_point> <type> <mnt_flags> <fs_mgr_flags>\n"
            "system\t/system\text4\tro\twait,avb=vbmeta,logical,first_stage_mount,avb_keys=/avb/q-gsi.avbpubkey:/avb/r-gsi.avbpubkey:/avb/s-gsi.avbpubkey,formattable,readahead_size_kb=128\n"
            "system\t/system\tf2fs\tro\twait,avb=vbmeta,logical,first_stage_mount,avb_keys=/avb/q-gsi.avbpubkey:/avb/r-gsi.avbpubkey:/avb/s-gsi.avbpubkey,formattable,readahead_size_kb=128\n"
            "system_ext\t\t\t\t\t\t/system_ext\t\text4\tro,barrier=1\t\twait,logical,first_stage_mount,readahead_size_kb=128\n"
            "product\t/product\text4\tro\twait,logical,first_stage_mount,readahead_size_kb=128\n"
            "vendor\t/vendor\text4\tro\twait,logical,first_stage_mount,readahead_size_kb=128\n"
            "odm\t/odm\text4\tro\twait,logical,first_stage_mount,readahead_size_kb=128\n"
            "/dev/block/platform/soc/1d84000.ufshc/by-name/metadata\t/metadata\text4\tnoatime,nosuid,nodev,noauto_da_alloc,discard,journal_checksum,data=ordered,errors=panic,sync\twait,first_stage_mount,formattable,check\n"
            "/dev/block/bootdevice/by-name/userdata\t/data\tf2fs\tnoatime,nosuid,nodev\tlatemount,wait,check\n"
            "/dev/block/zram0\tnone\tswap\tdefaults\tzramsize=2147483648,max_comp_streams=8\n"
        )
        with tempfile.TemporaryDirectory() as tmp:
            fstab = Path(tmp) / "fstab.qcom"
            fstab.write_bytes(sample.encode("utf-8"))

            added = fstab_patcher.patch_erofs_fstab(fstab, ["system", "system_ext", "product"])
            self.assertEqual(added, 3)

            lines = fstab.read_text(encoding="utf-8").splitlines()
            erofs_lines = [ln.split() for ln in lines if ln.strip() and not ln.startswith("#") and ln.split()[2] == "erofs"]
            self.assertEqual([c[0] for c in erofs_lines], ["system", "system_ext", "product"])
            # barrier=1 must be stripped from system_ext erofs line while keeping ro
            sys_ext_erofs = erofs_lines[1]
            self.assertEqual(sys_ext_erofs[3], "ro")
            self.assertNotIn("barrier", sys_ext_erofs[3])
            # Each erofs line appears strictly before its ext4 counterpart
            for part in ("system", "system_ext", "product"):
                i_erofs = next(i for i, ln in enumerate(lines) if ln.split() and ln.split()[0] == part and ln.split()[2] == "erofs")
                i_ext4 = next(i for i, ln in enumerate(lines) if ln.split() and ln.split()[0] == part and ln.split()[2] == "ext4")
                self.assertLess(i_erofs, i_ext4)
            # vendor and odm remain ext4-only
            self.assertFalse(any(c[0] in ("vendor", "odm") for c in erofs_lines))
            # Second pass is idempotent
            added_again = fstab_patcher.patch_erofs_fstab(fstab, ["system", "system_ext", "product"])
            self.assertEqual(added_again, 0)

    def test_disable_zram_fstab_and_idempotency(self) -> None:
        sample = (
            "/dev/block/bootdevice/by-name/userdata\t/data\tf2fs\tnoatime\twait\n"
            "/dev/block/zram0\tnone\tswap\tdefaults\tzramsize=2147483648\n"
        )
        with tempfile.TemporaryDirectory() as tmp:
            fstab = Path(tmp) / "fstab.qcom"
            fstab.write_bytes(sample.encode("utf-8"))
            self.assertEqual(fstab_patcher.disable_zram_fstab(fstab), 1)
            out = fstab.read_text(encoding="utf-8")
            self.assertIn("# [a71-port] /dev/block/zram0", out)
            self.assertNotIn("\n/dev/block/zram0", out)
            self.assertIn("/dev/block/bootdevice/by-name/userdata", out)
            self.assertEqual(fstab_patcher.disable_zram_fstab(fstab), 0)

    def test_vendor_default_contexts_and_strip_cil_domain_tokens(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            vendor = t / "vendor"
            (vendor / "etc" / "init").mkdir(parents=True)
            (vendor / "etc" / "permissions").mkdir(parents=True)
            (vendor / "bin").mkdir(parents=True)
            (vendor / "etc" / "init" / "init.hyper_bpffix.rc").write_text("on init\n", encoding="utf-8")
            (vendor / "etc" / "permissions" / "hyper_missing_libs.xml").write_text("<permissions/>\n", encoding="utf-8")
            (vendor / "bin" / "hyper_bpffix.sh").write_text("#!/vendor/bin/sh\n", encoding="utf-8")
            fs_cfg = t / "vendor_fs_config"
            fc_cfg = t / "vendor_file_contexts"
            fs_cfg.write_text("", encoding="utf-8")
            fc_cfg.write_text("", encoding="utf-8")
            fs_config_sync.sync(vendor, "vendor", fs_cfg, fc_cfg)
            fc_text = fc_cfg.read_text(encoding="utf-8")
            self.assertIn(r"/vendor/etc/init/init\.hyper_bpffix\.rc u:object_r:vendor_configs_file:s0", fc_text)
            self.assertIn(r"/vendor/etc/permissions/hyper_missing_libs\.xml u:object_r:vendor_configs_file:s0", fc_text)
            self.assertIn(r"/vendor/bin/hyper_bpffix\.sh u:object_r:vendor_file:s0", fc_text)

            cil = t / "system_ext_sepolicy.cil"
            pat_file = t / "strip.list"
            pat_file.write_text("mi_thermald\n", encoding="utf-8")
            cil.write_text(
                "(typeattributeset domain (joyose_app theme misight mi_thermald))\n"
                "(typeattributeset only_bad (mi_thermald))\n",
                encoding="utf-8",
            )
            removed = selinux_vintf_patcher.strip_cil_file(cil, selinux_vintf_patcher.load_patterns(pat_file))
            self.assertEqual(removed, 2)
            out = cil.read_text(encoding="utf-8")
            self.assertIn("(typeattributeset domain (joyose_app theme misight))", out)
            self.assertNotIn("mi_thermald", out)
            self.assertNotIn("only_bad", out)


class PatchComposerTests(unittest.TestCase):
    def test_patch_composer_binary_and_idempotency(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "composer"
            payload = b"\x7fELF" + b"\x00" * 16 + patch_composer.ORIG_SEQ + b"\xaa" * 16
            p.write_bytes(payload)
            self.assertEqual(patch_composer.patch_composer_binary(p, strict=True), "patched")
            patched = p.read_bytes()
            self.assertEqual(patched, b"\x7fELF" + b"\x00" * 16 + patch_composer.PATCHED_SEQ + b"\xaa" * 16)
            self.assertEqual(patch_composer.patch_composer_binary(p, strict=True), "already_patched")

    def test_patch_port_does_not_inject_android_is_aosp(self) -> None:
        sh_text = (REPO_ROOT / "scripts" / "03_patch_port.sh").read_text(encoding="utf-8")
        self.assertNotIn('set_cmdline_flag(text, "android.is_aosp", "1")', sh_text)
        self.assertIn('strip_cmdline_flag(text, "android.is_aosp")', sh_text)

    def test_calling_and_flashlight_fixes_present(self) -> None:
        debloat_lines = [
            ln.strip()
            for ln in (REPO_ROOT / "device" / "a71" / "debloat_lite.list").read_text(encoding="utf-8").splitlines()
            if ln.strip() and not ln.strip().startswith("#")
        ]
        self.assertNotIn("product/app/LyraSdkApp", debloat_lines)
        sh_text = (REPO_ROOT / "scripts" / "03_patch_port.sh").read_text(encoding="utf-8")
        self.assertNotIn('("continuity_sdk_app", "miui-appcompat.appcontinuity.jar")', sh_text)
        self.assertIn("/sys/class/leds/flashlight/brightness", sh_text)

    def test_stune_and_vm_tuning_present(self) -> None:
        sh_text = (REPO_ROOT / "scripts" / "03_patch_port.sh").read_text(encoding="utf-8")
        self.assertIn("/dev/stune/top-app/schedtune.boost", sh_text)
        self.assertIn("write /proc/sys/vm/page-cluster 0", sh_text)

    def test_volume_key_kernel_selector_present(self) -> None:
        patch_sh = (REPO_ROOT / "scripts" / "03_patch_port.sh").read_text(encoding="utf-8")
        repack_sh = (REPO_ROOT / "scripts" / "04_repack_and_zip.sh").read_text(encoding="utf-8")
        updater = (REPO_ROOT / "flasher" / "META-INF" / "com" / "google" / "android" / "update-binary").read_text(encoding="utf-8")
        self.assertIn("EXTRA_KERNELS", patch_sh)
        self.assertIn("repack_boot_variant", patch_sh)
        self.assertIn("kernels/kernels.list", repack_sh)
        self.assertIn("sha256sum */*.gz > SHA256SUMS", repack_sh)
        self.assertIn("read_vol_key", updater)
        self.assertIn("verify_kernel_asset", updater)
        self.assertIn("KEY_VOLUMEUP", updater)
        self.assertIn("KEY_VOLUMEDOWN", updater)

    def test_patch_audio_hal_binary_and_idempotency(self) -> None:
        self.assertEqual(len(patch_audio_hal.ORIG_SEQ), 16)
        self.assertEqual(len(patch_audio_hal.PATCHED_SEQ), 16)
        self.assertNotEqual(patch_audio_hal.ORIG_SEQ, patch_audio_hal.PATCHED_SEQ)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "android.hardware.audio@6.0-impl.sm6150.so"
            payload = b"\x7fELF" + b"\x00" * 16 + patch_audio_hal.ORIG_SEQ + b"\xbb" * 16
            p.write_bytes(payload)
            self.assertEqual(patch_audio_hal.patch_audio_hal_binary(p, strict=True), "patched")
            self.assertEqual(
                p.read_bytes(),
                b"\x7fELF" + b"\x00" * 16 + patch_audio_hal.PATCHED_SEQ + b"\xbb" * 16,
            )
            self.assertEqual(patch_audio_hal.patch_audio_hal_binary(p, strict=True), "already_patched")

    def test_xda_bug_fixes_present(self) -> None:
        sh_text = (REPO_ROOT / "scripts" / "03_patch_port.sh").read_text(encoding="utf-8")
        for token in (
            "patch_audio_hal.py",
            "*__nosdcard__*",
            "start nfc_hal_service",
            "pmf=0",
            "rsn_overriding=0",
        ):
            self.assertIn(token, sh_text)

    def test_extreme_edition_config_present(self) -> None:
        debloat_ext = (REPO_ROOT / "device" / "a71" / "debloat_extreme.list").read_text(encoding="utf-8")
        props_ext = (REPO_ROOT / "device" / "a71" / "props_extreme.prop").read_text(encoding="utf-8")
        patch_sh = (REPO_ROOT / "scripts" / "03_patch_port.sh").read_text(encoding="utf-8")
        repack_sh = (REPO_ROOT / "scripts" / "04_repack_and_zip.sh").read_text(encoding="utf-8")
        self.assertIn("product/app/Joyose", debloat_ext)
        self.assertNotIn("MiWallpaper", debloat_ext)
        self.assertNotIn("MiuiWallpaper", debloat_ext)
        self.assertIn("ro.sf.blurs_supported=0", props_ext)
        self.assertIn("debug.hwui.renderer=skiagl", props_ext)
        self.assertIn("hyper_extreme.sh", patch_sh)
        self.assertIn("init.hyper_extreme.rc", patch_sh)
        self.assertIn("comp_algorithm lz4", patch_sh)
        self.assertIn("/sys/block/sda/queue/scheduler deadline", patch_sh)
        self.assertIn('EDITION_SUFFIX="-extreme"', repack_sh)


class RepoSanityTests(unittest.TestCase):
    def test_a71_conf_sizes_and_required_keys(self) -> None:
        conf_path = REPO_ROOT / "config" / "a71.conf"
        values: dict[str, str] = {}
        for line in conf_path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            values[k.strip()] = v.strip().strip('"')

        for key in (
            "DEVICE_CODENAME",
            "DEVICE_MODEL",
            "SUPER_SIZE_SAFE",
            "SUPER_GROUP_SAFE",
            "SUPER_SIZE_EXTENDED",
            "SUPER_GROUP_EXTENDED",
            "SUPER_GROUP_NAME",
            "PARTITION_LIST",
        ):
            self.assertIn(key, values)

        safe_s = int(values["SUPER_SIZE_SAFE"])
        safe_g = int(values["SUPER_GROUP_SAFE"])
        ext_s = int(values["SUPER_SIZE_EXTENDED"])
        ext_g = int(values["SUPER_GROUP_EXTENDED"])

        self.assertLess(safe_s, ext_s)
        self.assertLessEqual(safe_g, safe_s - 4 * 1024 * 1024)
        self.assertLessEqual(ext_g, ext_s - 4 * 1024 * 1024)

    def test_unix_lf_line_endings(self) -> None:
        exts = {".sh", ".conf", ".yml", ".yaml", ".prop", ".list", ".py"}
        bad: list[str] = []
        for path in REPO_ROOT.rglob("*"):
            if ".git" in path.parts or "__pycache__" in path.parts or not path.is_file():
                continue
            if path.suffix in exts or path.name in ("update-binary", "updater-script"):
                if b"\r\n" in path.read_bytes():
                    bad.append(str(path.relative_to(REPO_ROOT)))
        self.assertEqual(bad, [], f"CRLF line endings found in: {bad}")


if __name__ == "__main__":
    unittest.main()
