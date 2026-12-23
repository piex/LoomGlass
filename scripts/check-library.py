#!/usr/bin/env python3
"""Exercise the source ZIP from two clean SwiftPM clients, away from the checkout."""

from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parent.parent

# This is the part an existing AppKit host provides. Keep the public snippets
# verbatim, including the dependency path, bundle lookup and event handler.
CLIENT = """
@MainActor
func check() throws {
    _ = NSApplication.shared
    let frame = NSRect(x: 0, y: 0, width: 480, height: 400)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    guard let url = Bundle.module.url(forResource: "Preferences", withExtension: "loom") else {
        throw CocoaError(.fileReadNoSuchFile)
    }
    // Start without any application-level Glass registrations.
    let external = try GlassScreen(contentsOf: url, trust: .untrusted)
    let host = try Preferences(window: window)
    let screen = host.screen
    guard screen.trust == .app, screen.document.warnings.isEmpty, window.contentView === screen.view,
          screen.view.element(id: "save") != nil, screen.value("revision") == 0 else {
        throw CocoaError(.coderReadCorrupt)
    }
    try screen.set(["reminder":true,"phase":"pending"])
    guard screen.send("saved"), screen.value("phase") == "success",
          screen.value("revision") == 1 else { throw CocoaError(.coderInvalidValue) }
    try screen.validateIDs()
    let source = try String(contentsOf: url, encoding: .utf8)
    let child = try mountUserPage(source, in: screen, frame: frame)
    guard child.view.superview === screen.view, child.view.trust == .user,
          child.document.warnings.isEmpty, child.value("revision") == 0,
          external.view.trust == .untrusted, external.document.warnings.isEmpty,
          external.send("saved"), external.value("revision") == 1,
          child.value("revision") == 0, screen.value("revision") == 1 else {
        throw CocoaError(.coderInvalidValue)
    }
    print("README client passed. All three trust levels and nested state are independent.")
}

try MainActor.assumeIsolated { try check() }
"""


def run_client(folder, target, *arguments):
    subprocess.run(["swift", "run", target, *arguments], cwd=folder, check=True)
    products = Path(subprocess.check_output(
        ["swift", "build", "--show-bin-path"], cwd=folder, text=True
    ).strip())
    if not (products / "LoomGlass_LoomGlass.bundle").is_dir():
        raise RuntimeError(f"Missing library bundle for {target}")
    forbidden = ("LoomTools.", "LoomGlassGallery.", "LoomGlass_LoomGlassGallery.", "LoomGlassDemo")
    unwanted = [p.name for p in products.iterdir() if p.name.startswith(forbidden)]
    if unwanted:
        raise RuntimeError(f"Demo products linked into {target}: {unwanted}")
    print(f"{target} built without LoomTools or the gallery.", flush=True)


def snippets(path):
    readme = path.read_text(encoding="utf-8")
    manifest, host, child = re.findall(r"^```swift\n(.*?)^```", readme, re.M | re.S)
    screen, = re.findall(r"^```loom\n(.*?)^```", readme, re.M | re.S)
    return manifest, host, child, screen


def check_upstream_links(package):
    pin = (package / "UPSTREAM_COMMIT").read_text().strip()
    if not re.fullmatch(r"[0-9a-f]{40}", pin):
        raise ValueError("UPSTREAM_COMMIT must contain one full commit SHA")
    repo = "https://github.com/bilalgursen/liquid-glass"
    for name in ("README.md", "README.zh-CN.md", "AGENTS.md", "Demo/README.md"):
        text = (package / name).read_text(encoding="utf-8")
        if not any(f"{repo}/{kind}/{pin}" in text for kind in ("commit", "tree")):
            raise ValueError(f"{name} must link to the pinned Liquid Glass source at {pin}")
        if f"{repo}/compare/{pin}...main" not in text:
            raise ValueError(f"{name} must compare UPSTREAM_COMMIT with main")


def check():
    archive = ROOT / "dist/LoomGlass.zip"
    if not archive.is_file():
        raise FileNotFoundError("Run python3 scripts/package-library.py first")
    with TemporaryDirectory(prefix="LoomGlass check ") as temp:
        stage = Path(temp)
        subprocess.run(["ditto", "-x", "-k", archive, stage], check=True)
        package = stage / "LoomGlass"
        check_upstream_links(package)
        examples = snippets(package / "README.md")
        if examples != snippets(package / "README.zh-CN.md"):
            raise ValueError("Keep the Swift and Loom examples identical in both READMEs")
        manifest, host, child, screen = examples
        client = stage / "Client"
        src = client / "Sources/Client"
        src.mkdir(parents=True)
        (client / "Package.swift").write_text(manifest, encoding="utf-8")
        (src / "Preferences.loom").write_text(screen, encoding="utf-8")
        (src / "main.swift").write_text(host + child + CLIENT, encoding="utf-8")
        run_client(client, "Client")
        run_client(package / "Examples/Orders", "Orders", "--check")


if __name__ == "__main__":
    check()
