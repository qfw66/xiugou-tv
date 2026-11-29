"""Check the shipped MaterialIcons font against the matching Windows Release kernel.

Exit 0: all required glyphs present; 1: a required glyph is missing; 2: unverifiable.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile


DEFAULT_RELEASE = "build/windows/x64/runner/Release"
MATERIAL_FONT = "data/flutter_assets/fonts/MaterialIcons-Regular.otf"
ICON_LIBRARY = "package:flutter/src/widgets/icon_data.dart"


def file_hash(path, algorithm="sha256"):
    digest = hashlib.new(algorithm)
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def recorded_kernel(aot, sdk_root):
    build = aot.parent
    kernel = build / "app.dill"
    engine = sdk_root / "bin/cache/engine.stamp"
    try:
        stamp = json.loads((build / "aot_elf_release.stamp").read_bytes())
        # A stamp may name a junction such as Scoop's "current"; its filecache keeps that spelling.
        inputs = {path.resolve(): path for path in map(Path, stamp["inputs"])}
        outputs = {path.resolve(): path for path in map(Path, stamp["outputs"])}
        files = (inputs.get(kernel.resolve()), inputs.get(engine.resolve()), outputs.get(aot.resolve()))
        if None in files:
            raise ValueError("AOT inputs/outputs do not match the kernel and Flutter SDK")
        cache = json.loads((build / ".filecache").read_bytes())
        hashes = {Path(entry["path"]): entry["hash"] for entry in cache["files"]}
        # Flutter records MD5 here; matching the directory alone would accept a replaced kernel.
        for path in files:
            if hashes.get(path) != file_hash(path, "md5"):
                raise ValueError(f"file no longer matches the build record: {path}")
    except (KeyError, TypeError, ValueError) as exc:
        raise ValueError(f"Invalid Flutter build record in {build}: {exc}") from exc
    return kernel


def release_kernel(project, release, sdk_root):
    shipped = release / "data/app.so"
    size = shipped.stat().st_size
    if not size:
        raise ValueError(f"Empty Release AOT: {shipped}")
    digest = file_hash(shipped)
    cache = project / ".dart_tool/flutter_build"
    matches = []
    for stamp in sorted(cache.glob("*/release_bundle_windows-x64_assets.stamp")):
        aot = stamp.parent / "app.so"
        if aot.is_file() and aot.stat().st_size == size and file_hash(aot) == digest:
            matches.append(recorded_kernel(aot, sdk_root))
    if not matches:
        raise ValueError(f"No Windows x64 Release kernel matches {shipped} (SHA-256 {digest}) in {cache}")
    if len(matches) > 1 and len({file_hash(path) for path in matches}) != 1:
        raise ValueError("Different Release kernels match the same app.so: " + ", ".join(map(str, matches)))
    print(f"ICON_SUBSET_KERNEL {matches[0]} (app.so SHA-256 {digest})")
    return matches[0]


def material_codepoints(dart, finder, kernel):
    result = subprocess.run(
        [dart, finder, "--kernel-file", kernel, "--class-library-uri", ICON_LIBRARY,
         "--class-name", "IconData", "--annotation-class-name", "_StaticIconProvider",
         "--annotation-class-library-uri", ICON_LIBRARY],
        capture_output=True, timeout=120, env={**os.environ, "DART_SUPPRESS_ANALYTICS": "true"},
    )
    if result.returncode:
        raise ValueError(f"const_finder failed ({result.returncode}): {result.stderr.decode(errors='replace').strip()}")
    data = json.loads(result.stdout)
    if not isinstance(data, dict) or not isinstance(data.get("constantInstances"), list):
        raise ValueError("const_finder did not return a list of constantInstances")
    if data.get("nonConstantLocations") != []:
        raise ValueError("const_finder did not establish that all IconData instances are constant")
    required = set()
    for icon in data["constantInstances"]:
        if not isinstance(icon, dict) or not {"codePoint", "fontFamily", "fontPackage"} <= icon.keys():
            raise ValueError("Incomplete IconData in const_finder output")
        point, family, package = icon["codePoint"], icon["fontFamily"], icon["fontPackage"]
        if (type(point) is not int or not 0 <= point <= 0x10FFFF
                or (family is not None and not isinstance(family, str))
                or (package is not None and not isinstance(package, str))):
            raise ValueError("Invalid IconData in const_finder output")
        if family == "MaterialIcons" and package is None:
            required.add(point)
    if not required:
        raise ValueError("No MaterialIcons codepoints found in the Release kernel")
    return required


def first_missing_glyph(subsetter, font, required):
    raw = font.read_bytes()
    # OpenType's whole-font checksum also detects damaged outlines with an intact cmap.
    words = struct.iter_unpack(">I", raw + b"\0" * (-len(raw) % 4))
    if raw[:4] not in (b"OTTO", b"\0\1\0\0") or sum(w for (w,) in words) & 0xFFFFFFFF != 0xB1B0AFBA:
        raise ValueError(f"Invalid OpenType font or checksum: {font}")
    with tempfile.TemporaryDirectory(prefix="xiugou-icons-") as temp:
        output = Path(temp) / "checked.otf"
        result = subprocess.run(
            [subsetter, output, font], input=(" ".join(map(str, sorted(required))) + "\n").encode("ascii"),
            capture_output=True, timeout=60,
        )
        if result.returncode:
            reason = result.stderr.decode(errors="replace").strip()
            # font-subset uses the same exit code for a missing glyph and an internal error.
            missing = re.fullmatch(r"Codepoint (\d+) not found in font, aborting\.", reason)
            if missing and int(missing[1]) in required:
                return int(missing[1])
            raise ValueError(f"font-subset failed ({result.returncode}): {reason}")
        if not output.is_file() or not output.stat().st_size:
            raise ValueError("font-subset returned no output font")
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--release-dir", type=Path, help="Windows runner Release output directory")
    parser.add_argument("--flutter-root", required=True, type=Path, help="SDK root used for this build (not bin)")
    args = parser.parse_args()
    project = args.project_root.resolve()
    release = (args.release_dir or project / DEFAULT_RELEASE).resolve()
    sdk = args.flutter_root.resolve()
    tools = sdk / "bin/cache/artifacts/engine/windows-x64"
    font = release / MATERIAL_FONT
    try:
        kernel = release_kernel(project, release, sdk)
        required = material_codepoints(sdk / "bin/cache/dart-sdk/bin/dart.exe", tools / "const_finder.dart.snapshot", kernel)
        print(f"ICON_SUBSET_FONT {font}")
        print(f"ICON_SUBSET_REQUIRED {len(required)}")
        missing = first_missing_glyph(tools / "font-subset.exe", font, required)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(f"ICON_SUBSET_ERROR {exc}", file=sys.stderr)
        return 2
    if missing is not None:
        print(f"ICON_SUBSET_MISSING U+{missing:04X} (first missing required glyph)")
        return 1
    print(f"ICON_SUBSET_OK {len(required)}/{len(required)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
