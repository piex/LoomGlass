#!/usr/bin/env python3
"""Create a reproducible local SwiftPM package, without build products or recordings."""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent.parent
ROOT_FILES = ("Package.swift", "LICENSE", "README.md", "README.zh-CN.md", "AGENTS.md", "UPSTREAM_COMMIT", ".gitignore")
INPUTS = ROOT_FILES + ("Sources", "Demo", "Examples/Orders", "Tests", "Vendor/Loom", "scripts")
EXCLUDE = {".build", ".git", ".github", ".swiftpm", ".DS_Store", "DerivedData", "xcuserdata",
           "node_modules", ".venv", "__pycache__", ".env"}
LOCAL_SUFFIXES = (".xcuserstate", ".p8", ".p12", ".mobileprovision", ".provisionprofile")


def sources(folder):
    if folder.name in EXCLUDE or folder.name.endswith(LOCAL_SUFFIXES):
        return
    if folder.name.startswith(".env.") and folder.name != ".env.example":
        return
    if folder.is_symlink():
        raise ValueError(f"Untracked link in the source tree: {folder}")
    if folder.is_file():
        yield folder
    else:
        for child in sorted(folder.iterdir()):
            yield from sources(child)


def package():
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    with TemporaryDirectory(dir=dist) as work:
        output = Path(work) / "LoomGlass.zip"
        with ZipFile(output, "w") as archive:
            for source in INPUTS:
                for path in sources(ROOT / source):
                    name = "LoomGlass/" + path.relative_to(ROOT).as_posix()
                    info = ZipInfo(name)
                    info.create_system = 3
                    info.external_attr = (0o100755 if path.stat().st_mode & 0o111 else 0o100644) << 16
                    archive.writestr(info, path.read_bytes(), compress_type=ZIP_DEFLATED, compresslevel=9)
        with ZipFile(output) as archive:
            bad = archive.testzip()
            if bad:
                raise ValueError(f"Corrupt entry: {bad}")
            for required in (*ROOT_FILES, "scripts/check-upstream.cjs",
                             "Sources/LoomGlass/Resources/Liquid-Glass-UI-LICENSE.txt",
                             "Sources/LoomGlass/Resources/Hugeicons-LICENSE.txt",
                             "Sources/LoomGlass/Resources/Fonts/CalSans-LICENSE.txt",
                             "Sources/LoomGlass/Resources/Fonts/Geist-LICENSE.txt",
                             "Sources/LoomGlass/Resources/Modules/glass_ui.loom",
                             "Sources/LoomGlass/Resources/Prelude/restricted.prelude.loom",
                             "Sources/LoomGlass/Resources/Restricted/glass_ui.loom",
                             "Sources/LoomGlass/Resources/Restricted/glass_parts.loom",
                             "Vendor/Loom/Package.swift", "Vendor/Loom/LICENSE", "Demo/App/main.swift",
                             "Examples/Orders/Package.swift", "Examples/Orders/Sources/Orders/Orders.loom"):
                archive.getinfo("LoomGlass/" + required)
        print(output.replace(dist / output.name))


if __name__ == "__main__":
    package()
