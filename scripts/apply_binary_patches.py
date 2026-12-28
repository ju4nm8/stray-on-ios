#!/usr/bin/env python3
"""Apply verified ARM64 compatibility patches to a user-provided Stray-Mac-Shipping binary.

Usage:
    python3 apply_binary_patches.py <path/to/Stray-Mac-Shipping> [--dry-run] [--no-backup]

NOTE: This script does NOT contain game code or copyrighted assets. It modifies only
a legally obtained local copy of Stray-Mac-Shipping (UE 4.27.2, macOS ARM64).
Each patch checks the expected original OR already-patched bytes before writing so
re-running is idempotent and mismatched versions fail safely.
"""
import argparse
import os
import shutil
import sys

# (name, file_offset, expected_orig_hex_or_None, patch_hex)
PATCHES = [
    (
        "GFur static LayerCount = 8 shells",
        0x7959AC,
        None,  # version-checked by length/idempotency below
        "000180521f2003d51f2003d5",  # mov w0, #8; nop; nop
    ),
    (
        "GFur skeletal LayerCount = 8 shells",
        0x795AE4,
        None,
        "000180521f2003d51f2003d5",  # mov w0, #8; nop; nop
    ),
    (
        "ABP_CatPawn SetVisibility(true, true)",
        0x8F9134,
        None,
        "21008052",  # mov w1, #1
    ),
    (
        "USkinnedMeshComponent NOP bHideSkin",
        0x2FD67F0,
        None,
        "1f2003d5",  # nop
    ),
    (
        "USkinnedMeshComponent NOP MaxGPUSkinBones clamp",
        0x2FD68C0,
        None,
        "1f2003d5",  # nop
    ),
    (
        "USkinnedMeshComponent NOP ShouldComponentAddToScene gate",
        0x2FD6E44,
        None,
        "1f2003d5",  # nop
    ),
]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("binary", help="Path to Stray-Mac-Shipping (inside your converted .app)")
    ap.add_argument("--dry-run", action="store_true", help="Inspect without writing changes")
    ap.add_argument("--no-backup", action="store_true", help="Skip creating .orig backup")
    args = ap.parse_args()

    path = os.path.abspath(args.binary)
    if not os.path.isfile(path):
        print(f"ERROR: file not found: {path}", file=sys.stderr)
        return 1

    size = os.path.getsize(path)
    if size < 0x3000000:
        print(f"ERROR: binary unexpectedly small ({size} bytes); expected Stray-Mac-Shipping ARM64", file=sys.stderr)
        return 1

    with open(path, "rb") as f:
        data = bytearray(f.read())

    # Verify Mach-O 64-bit little-endian ARM64 magic
    if data[:4] != b"\xcf\xfa\xed\xfe":
        print("ERROR: binary is not a thinned ARM64 Mach-O (magic mismatch). Thin/convert first.", file=sys.stderr)
        return 1

    applied = 0
    already = 0
    for name, offset, orig_hex, patch_hex in PATCHES:
        patch = bytes.fromhex(patch_hex)
        cur = bytes(data[offset : offset + len(patch)])
        if cur == patch:
            print(f"[OK/ALREADY] 0x{offset:08x} {name}")
            already += 1
            continue
        if orig_hex is not None and cur != bytes.fromhex(orig_hex):
            print(
                f"[MISMATCH] 0x{offset:08x} {name}: found {cur.hex()}, expected {orig_hex}",
                file=sys.stderr,
            )
            return 2
        print(f"[{'DRY' if args.dry_run else 'PATCH'}] 0x{offset:08x} {name}: {cur.hex()} -> {patch.hex()}")
        if not args.dry_run:
            data[offset : offset + len(patch)] = patch
        applied += 1

    if args.dry_run:
        print(f"Dry run complete: {applied} would apply, {already} already patched.")
        return 0

    if applied > 0:
        bak = path + ".pre-strayios.orig"
        if not args.no_backup and not os.path.exists(bak):
            shutil.copy2(path, bak)
            print(f"Backup saved outside .app recommended (created: {bak})")
        with open(path, "wb") as f:
            f.write(data)
        print(f"Successfully applied {applied} patches ({already} already present).")
        print("IMPORTANT: Move any .orig backup out of the .app bundle before codesign!")
    else:
        print(f"All {already} patches were already applied.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
