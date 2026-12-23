#!/usr/bin/env python3
"""Check the public Loom and Swift API of two prebuilt Release packages."""
from hashlib import sha256
import json
from pathlib import Path
import platform
import re
import subprocess
import sys
from tempfile import TemporaryDirectory


def inspect(package, output):
    source = package / "Sources/LoomGlass/Resources/Modules/glass_ui.loom"
    declarations = re.findall(r"(?ms)^component (Glass\w+\(.*?\))\s*\{", source.read_text(encoding="utf-8"))
    signatures = [" ".join(d.split()) for d in declarations]
    if len(signatures) != 22:
        raise ValueError(f"Expected the 22 public Loom components, got {len(signatures)} in {source}")
    release = Path(subprocess.check_output(["swift", "build", "-c", "release", "--show-bin-path"],
                                           cwd=package, text=True).strip())
    module = package / ".build/out/Intermediates.noindex/GeneratedModuleMaps/LoomAtomic.modulemap"
    if not module.exists():
        module = release / "LoomAtomic.build/module.modulemap"
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    include = release / "Modules" if (release / "Modules").exists() else release
    subprocess.run(["xcrun", "swift-api-digester", "-dump-sdk", "-module", "LoomGlass", "-sdk", sdk,
                    "-target", platform.machine()+"-apple-macos14.0", "-I", include, "-Xcc",
                    "-fmodule-map-file="+str(module), "-o", output], check=True, cwd=package)
    root = json.loads(output.read_text(encoding="utf-8"))["ABIRoot"]
    root.pop("tool_arguments", None)
    if not any(child.get("name") == "GlassScreen" for child in root["children"]):
        raise ValueError("No public GlassScreen in digester output")
    return signatures, root


def compare(before, after):
    with TemporaryDirectory() as folder:
        path = Path(folder)
        old = inspect(before, path / "old.json")
        new = inspect(after, path / "new.json")
        if old[0] != new[0]:
            raise ValueError("Loom declaration, argument order or default changed")
        if old[1] != new[1]:
            subprocess.run(["xcrun", "swift-api-digester", "-diagnose-sdk", "--input-paths", path / "old.json",
                            "--input-paths", path / "new.json"], check=False)
            raise ValueError("Swift API changed")
        print(json.dumps(dict(components=len(old[0]), declarations=old[0], swift_api_identical=True,
                              swift_api_sha256=sha256(json.dumps(old[1], sort_keys=True).encode()).hexdigest()),
                         ensure_ascii=False, indent=2))


if __name__ == "__main__":
    compare(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
