#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
verify_deb.py — NotchIsland（刘海灵动岛）deb 硬核验脚本。

不依赖外部工具（纯 Python 解析 ar / tar / Mach-O fat 头 / load commands），
本地 Linux 与 CI macOS 均可运行。校验：
  1. ar/deb 结构、debian-binary、control 元数据；
  2. rootless 安装布局（DynamicLibraries / PreferenceBundles / PreferenceLoader）；
  3. 主 dylib 为 arm64 + arm64e fat，且不硬链 CydiaSubstrate / libellekit；
  4. filter plist 仅注入 com.apple.springboard；
  5. 面板 bundle 存在、Root.plist 可解析且 key 与 Sources/AxsNotchIslandKeys.m 对齐；
  6. 关键类 / 私有 API 动态解析字符串已编入；
  7. postinst 存在且可执行。

用法：python3 verify_deb.py <package.deb> [--project-root DIR]
退出码：0 全部 PASS；1 存在 FAIL。
"""

import sys, os, io, re, tarfile, plistlib, struct, argparse

PASS, FAIL = "PASS", "FAIL"
results = []

def check(name, ok, detail=""):
    results.append((PASS if ok else FAIL, name, detail))
    print(f"  [{PASS if ok else FAIL}] {name}" + (f" — {detail}" if detail and not ok else ""))

# ---------- ar / deb ----------
def parse_ar(data):
    assert data[:8] == b"!<arch>\n", "not a deb/ar"
    members = {}
    off = 8
    while off + 60 <= len(data):
        hdr = data[off:off+60]
        if hdr[58:60] != b"`\n":
            break
        name = hdr[0:16].decode("ascii").strip()
        size = int(hdr[48:58].decode("ascii").strip())
        body = data[off+60:off+60+size]
        members[name] = body
        off += 60 + size + (size % 2)
    return members

def open_tar(body, name):
    if name.endswith(".tar.gz") or name.endswith(".tgz"):
        import gzip; raw = gzip.decompress(body)
    elif name.endswith(".tar.lzma"):
        import lzma; raw = lzma.decompress(body)
    elif name.endswith(".tar.xz"):
        import lzma; raw = lzma.decompress(body)
    else:
        raw = body
    return tarfile.open(fileobj=io.BytesIO(raw), mode="r:*")

# ---------- Mach-O ----------
CPU_TYPE_ARM64 = 0x0100000C
CPU_SUBTYPE_ARM64E = 2
# arm64e 切片的 cpusubtype 常带 CPU_SUBTYPE_ARM64E_PTR_AUTH_MASK(0x80000000)
# 指针认证标志（如 0x80000002），比较前必须掩码掉高位。
CPU_SUBTYPE_MASK = 0x00FFFFFF

def _norm_subtype(cs):
    return cs & CPU_SUBTYPE_MASK

def fat_slices(data):
    """返回 [(cputype, cpusubtype(已掩码), offset, size)]，支持 fat(32/64) / thin。"""
    if len(data) < 8:
        return []
    magic_be = struct.unpack(">I", data[:4])[0]
    magic_le = struct.unpack("<I", data[:4])[0]
    # fat 32-bit（大端）
    if magic_be in (0xCAFEBABE, 0xCAFEBABF):
        n = struct.unpack(">I", data[4:8])[0]
        out = []
        off = 8
        for _ in range(min(n, 16)):
            if off + 20 > len(data):
                break
            ct, cs, fo, sz, _al = struct.unpack(">iiIII", data[off:off+20]); off += 20
            out.append((ct, _norm_subtype(cs), fo, sz))
        return out
    # fat 64-bit（大端，fat_arch64 每项 32 字节）
    if magic_be == 0xCAFEBABF:
        n = struct.unpack(">I", data[4:8])[0]
        out = []
        off = 8
        for _ in range(min(n, 16)):
            if off + 32 > len(data):
                break
            ct, cs, fo, sz, _al, _r = struct.unpack(">iiQQII", data[off:off+32]); off += 32
            out.append((ct, _norm_subtype(cs), fo, sz))
        return out
    # thin mach-o 64（小端 magic 0xfeedfacf）
    if magic_le == 0xFEEDFACF:
        ct, cs = struct.unpack("<ii", data[4:12])
        return [(ct, _norm_subtype(cs), 0, len(data))]
    # thin mach-o 32（小端 0xfeedface）
    if magic_le == 0xFEEDFACE:
        ct, cs = struct.unpack("<ii", data[4:12])
        return [(ct, _norm_subtype(cs), 0, len(data))]
    return []

def linked_dylibs(data, slice_off, slice_size):
    """解析某切片 LC_LOAD_DYLIB，返回 install name 列表。"""
    base = slice_off
    magic = struct.unpack("<I", data[base:base+4])[0]
    if magic != 0xFEEDFACF:
        return []
    ncmds = struct.unpack("<I", data[base+16:base+20])[0]
    p = base + 32  # mach_header_64 大小 32
    libs = []
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack("<II", data[p:p+8])
        if cmd in (0xC, 0x18):  # LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB
            name_off = struct.unpack("<I", data[p+8:p+12])[0]
            end = data.index(b"\x00", p + name_off)
            libs.append(data[p+name_off:end].decode("utf-8", "replace"))
        p += cmdsize
    return libs

def undefined_internal_symbols(data, slice_off, slice_size):
    """解析某切片 LC_SYMTAB，返回【未定义 N_UNDF】且属于本模块命名空间的符号名。

    用于拦截“只 extern 声明、漏写定义”的全局变量/函数：这类符号在
    -undefined dynamic_lookup 下链接期不报错，但运行时是 non-lazy GOT 绑定，
    dyld 加载 dylib 时解析不到会直接导致镜像加载失败（插件完全不注入）。
    """
    base = slice_off
    if base + 32 > len(data):
        return []
    magic = struct.unpack("<I", data[base:base+4])[0]
    if magic != 0xFEEDFACF:
        return []
    ncmds = struct.unpack("<I", data[base+16:base+20])[0]
    p = base + 32
    symoff = nsyms = stroff = None
    for _ in range(ncmds):
        if p + 8 > len(data):
            break
        cmd, cmdsize = struct.unpack("<II", data[p:p+8])
        if cmd == 0x2:  # LC_SYMTAB
            symoff, nsyms, stroff, _strsize = struct.unpack("<IIII", data[p+8:p+24])
            break
        if cmdsize <= 0:
            break
        p += cmdsize
    if symoff is None or stroff is None:
        return []
    sym_base = base + symoff
    str_base = base + stroff
    out = []
    for i in range(nsyms):
        e = sym_base + i * 16  # nlist_64 = 16 字节
        if e + 8 > len(data):
            break
        n_strx, n_type, _n_sect, _n_desc = struct.unpack("<IBBH", data[e:e+8])
        if n_strx == 0:
            continue
        if (n_type & 0x0E) != 0x00:  # N_TYPE != N_UNDF
            continue
        name_start = str_base + n_strx
        if name_start >= len(data):
            continue
        end = data.find(b"\x00", name_start)
        if end == -1:
            continue
        name = data[name_start:end].decode("utf-8", "replace")
        if ("AxsNotchIsland" in name) or ("axs_notchisland_" in name):
            out.append(name)
    return sorted(set(out))

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("deb")
    ap.add_argument("--project-root", default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    args = ap.parse_args()
    root = args.project_root

    print(f"== 核验 {os.path.basename(args.deb)} ==")
    data = open(args.deb, "rb").read()

    # 1. ar 结构
    try:
        members = parse_ar(data)
        check("ar/deb 结构可解析", True, f"members={list(members)}")
    except Exception as e:
        check("ar/deb 结构可解析", False, str(e)); return finish()

    has_binary = any(n.startswith("debian-binary") for n in members)
    check("含 debian-binary", has_binary)

    # 2. control
    control_text = ""
    control_tar = None
    for n, b in members.items():
        if n.startswith("control.tar"):
            control_tar = open_tar(b, n)
    if control_tar:
        for m in control_tar.getmembers():
            if m.name.lstrip("./") == "control" and m.isfile():
                control_text = control_tar.extractfile(m).read().decode("utf-8", "replace")
    fields = {}
    for line in control_text.splitlines():
        if ":" in line and not line.startswith(" "):
            k, v = line.split(":", 1); fields[k.strip()] = v.strip()
    check("control Package=com.axs.notchisland", fields.get("Package") == "com.axs.notchisland", fields.get("Package",""))
    check("control Version 非空", bool(fields.get("Version")), fields.get("Version",""))
    check("control Architecture=iphoneos-arm64", fields.get("Architecture") == "iphoneos-arm64", fields.get("Architecture",""))
    check("control Depends 含 mobilesubstrate/preferenceloader",
          "mobilesubstrate" in fields.get("Depends","") and "preferenceloader" in fields.get("Depends",""),
          fields.get("Depends",""))

    # postinst
    has_postinst = False
    if control_tar:
        for m in control_tar.getmembers():
            if m.name.lstrip("./") == "postinst":
                has_postinst = True
                check("postinst 权限 0755", (m.mode & 0o111) == 0o111, oct(m.mode))
    check("含 postinst", has_postinst)

    # 3. data.tar 布局
    data_tar = None
    for n, b in members.items():
        if n.startswith("data.tar"):
            data_tar = open_tar(b, n)
    names = []
    if data_tar:
        names = [m.name.lstrip("./") for m in data_tar.getmembers()]
    def has(path):
        return any(n == path or n.endswith("/"+path) or n == path for n in names)

    dylib_path = "var/jb/Library/MobileSubstrate/DynamicLibraries/AxsNotchIsland.dylib"
    filter_path = "var/jb/Library/MobileSubstrate/DynamicLibraries/AxsNotchIsland.plist"
    # 双目录保险：NathanLR/ElleKit 真机从 TweakInject 加载，DynamicLibraries 作兼容。
    ti_dylib_path = "var/jb/usr/lib/TweakInject/AxsNotchIsland.dylib"
    ti_filter_path = "var/jb/usr/lib/TweakInject/AxsNotchIsland.plist"
    bundle_bin = "var/jb/Library/PreferenceBundles/AxsNotchIslandPrefs.bundle/AxsNotchIslandPrefs"
    root_plist = "var/jb/Library/PreferenceBundles/AxsNotchIslandPrefs.bundle/AxsNotchIslandRoot.plist"
    entry_plist = "var/jb/Library/PreferenceLoader/Preferences/AxsNotchIslandPrefs.plist"

    check("dylib 位于 DynamicLibraries", has(dylib_path))
    check("filter plist 位于 DynamicLibraries", has(filter_path))
    check("dylib 镜像位于 TweakInject", has(ti_dylib_path))
    check("filter plist 镜像位于 TweakInject", has(ti_filter_path))
    check("Prefs bundle 二进制存在", has(bundle_bin))
    check("面板 Root.plist 已打包", has(root_plist))
    check("PreferenceLoader 入口存在", has(entry_plist))

    # 4. 提取主 dylib 做 Mach-O 校验（DynamicLibraries 与 TweakInject 两份必须字节一致）
    dylib_bytes = None
    ti_dylib_bytes = None
    if data_tar:
        for m in data_tar.getmembers():
            nm = m.name.lstrip("./")
            if nm == dylib_path and m.isfile():
                dylib_bytes = data_tar.extractfile(m).read()
            elif nm == ti_dylib_path and m.isfile():
                ti_dylib_bytes = data_tar.extractfile(m).read()
    if dylib_bytes is not None and ti_dylib_bytes is not None:
        check("TweakInject 与 DynamicLibraries 的 dylib 字节一致",
              dylib_bytes == ti_dylib_bytes,
              "size=%d vs %d" % (len(dylib_bytes), len(ti_dylib_bytes)))
    else:
        check("TweakInject 与 DynamicLibraries 的 dylib 字节一致", False, "缺少其中一份")
    if dylib_bytes:
        slices = fat_slices(dylib_bytes)
        archs = {(ct, cs) for ct, cs, _, _ in slices}
        if not any(ct == CPU_TYPE_ARM64 and cs == CPU_SUBTYPE_ARM64E for ct, cs, _, _ in slices):
            print("    [diag] dylib magic=%s slices=%s" % (dylib_bytes[:4].hex(),
                  [(hex(ct), cs) for ct, cs, _, _ in slices]))
        check("fat 含 arm64", any(ct == CPU_TYPE_ARM64 and cs == 0 for ct, cs, _, _ in slices))
        check("fat 含 arm64e", any(ct == CPU_TYPE_ARM64 and cs == CPU_SUBTYPE_ARM64E for ct, cs, _, _ in slices))

        all_libs = []
        internal_undef = []
        for ct, cs, fo, sz in slices:
            all_libs += linked_dylibs(dylib_bytes, fo, sz)
            internal_undef += undefined_internal_symbols(dylib_bytes, fo, sz)
        bad = [l for l in all_libs if "CydiaSubstrate" in l or "libellekit" in l or "Substrate" in l]
        check("不硬链 CydiaSubstrate/libellekit", not bad, str(bad))
        check("链接系统 UIKit/Foundation", any("UIKit" in l for l in all_libs))
        check("无缺失定义的内部符号(防 dyld 加载失败)", not internal_undef,
              "undefined=" + ",".join(internal_undef))

        # 5. 关键类与私有 API 字符串
        blob = dylib_bytes
        for cls in [b"AxsNotchIslandController", b"AxsNotchIslandBus", b"AxsNotchIslandIslandView",
                    b"AxsNotchIslandLiveActivityModule", b"AxsNotchIslandMediaModule",
                    b"AxsNotchIslandCallModule", b"AxsNotchIslandEventModules", b"AxsNotchIslandWindow"]:
            check(f"编入类 {cls.decode()}", cls in blob)
        for api in [b"ACActivityCenter", b"ACUISActivityHostViewControllerFactory",
                    b"MRMediaRemoteRegisterForNowPlayingNotifications", b"TUCallCenter",
                    b"SBUIFlashlightController", b"SBLockScreenManager"]:
            check(f"动态解析 {api.decode()}", api in blob)

    # 6. filter plist 仅 springboard（两个目录各一份，都要正确）
    if data_tar:
        filter_members = {m.name.lstrip("./"): m for m in data_tar.getmembers() if m.isfile()}
        for fp_path, label in ((filter_path, "DynamicLibraries"), (ti_filter_path, "TweakInject")):
            m = filter_members.get(fp_path)
            if m is None:
                check("filter 仅 com.apple.springboard（%s）" % label, False, "缺失")
                continue
            fp = plistlib.loads(data_tar.extractfile(m).read())
            bundles = fp.get("Filter", {}).get("Bundles", [])
            check("filter 仅 com.apple.springboard（%s）" % label,
                  bundles == ["com.apple.springboard"], str(bundles))

    # 7. 面板 Root.plist 与 Keys.m 对齐
    if data_tar:
        for m in data_tar.getmembers():
            if m.name.lstrip("./") == root_plist and m.isfile():
                rp = plistlib.loads(data_tar.extractfile(m).read())
                pkeys = {it.get("key") for it in rp.get("items", []) if it.get("key")}
                keys_m = open(os.path.join(root, "Sources/AxsNotchIslandKeys.m"), encoding="utf-8").read()
                mvals = set(re.findall(r'NSString \*const ANIKey\w+\s*=\s*@"([^"]+)"', keys_m))
                missing = pkeys - mvals
                check("面板所有 key 均在 Keys.m", not missing, f"missing={missing}")
                check("面板 key 数量 >= 80", len(pkeys) >= 80, f"count={len(pkeys)}")

    return finish()

def finish():
    n_fail = sum(1 for s, _, _ in results if s == FAIL)
    print(f"\n== 结果: {len(results)-n_fail} PASS / {n_fail} FAIL ==")
    sys.exit(1 if n_fail else 0)

if __name__ == "__main__":
    main()
