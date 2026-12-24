"""Read-only checks for a mounted, final-format image (before or after stapling)."""
import hashlib
from pathlib import Path
import plistlib
import re
import runpy
import subprocess
import sys
from ds_store import DSStore
from pypdf import PdfReader


def require(condition, message):
    if not condition:
        raise SystemExit(message)


volume, pkg = map(Path, sys.argv[1:])
settings = runpy.run_path(str(Path(__file__).with_name("layout.py")),
                           init_globals={"defines": {"stage": str(volume)}})
locations = settings["icon_locations"]
visible = {p.name for p in volume.iterdir() if not p.name.startswith(".")}
require(visible == set(locations), "Unexpected visible DMG contents")
for name in (*locations, ".DS_Store", ".background.tiff", ".VolumeIcon.icns"):
    item = volume / name
    require(item.exists() and not item.is_symlink(), f"Missing or linked item: {name}")
with DSStore.open(str(volume / ".DS_Store"), "r") as db:
    for name, point in locations.items():
        require(tuple(db[name]["Iloc"]) == point, f"Incorrect Finder icon position: {name}")
    view = db["."]["icvp"]
    window = db["."]["bwsp"]
    require(view["backgroundType"] == 2 and view.get("backgroundImageAlias"), "Missing Finder artwork")
    require(view["iconSize"] == settings["icon_size"] and view["arrangeBy"] == "none", "Finder grid changed")
    require(view["gridSpacing"] < 100, "Finder may ignore icon view settings")
    require("780, 522" in window["WindowBounds"] and not window["ShowToolbar"], "Unexpected Finder window")

inner = volume / "安装 Retongue.pkg"
require(inner.read_bytes() == pkg.read_bytes(), "Nested installer differs from the verified PKG")
print("Exact nested PKG SHA-256", hashlib.sha256(inner.read_bytes()).hexdigest())
release = re.fullmatch(r"Retongue-(\d+\.\d+\.\d+)-macOS-universal\.pkg", pkg.name)
require(release, "Unexpected release package name")
version = release.group(1)
pdf = PdfReader(volume / "使用说明.pdf")
require(pdf.metadata and pdf.metadata.title == f"Retongue 使用说明 · {version}", "Guide version mismatch")
require(len(pdf.pages) == 3 and len(pdf.outline) == 3, "Incomplete guide")
for page, keyword in zip(pdf.pages, ("安装", "回车", "卸载")):
    require(keyword in page.extract_text(), "PDF text check failed")
app = volume / "卸载 Retongue.app"
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
require(info["CFBundleIdentifier"] == "com.tinypanda.inputmethod.Retongue.uninstaller", "Wrong bundle ID")
require(info["LSMinimumSystemVersion"] == "13.0", "Wrong minimum OS")
require(info.get("CFBundleShortVersionString") == version, "Uninstaller version mismatch")
exe = app / "Contents/MacOS/RetongueUninstall"
slices = subprocess.check_output(["lipo", "-archs", exe], text=True).split()
require(set(slices) == {"arm64", "x86_64"}, "Uninstaller missing a CPU architecture")
for cpu in slices:
    header = subprocess.check_output(["otool", "-arch", cpu, "-l", exe], text=True)
    require(re.search(r"^\s*minos 13\.0(?:\.0)?$", header, re.M), f"Wrong target for {cpu}")
for f in (exe, app / "Contents/Info.plist", volume / "使用说明.pdf", volume / ".DS_Store"):
    data = f.read_bytes()
    require(not re.search(rb"sk-[\w-]{20,}|BEGIN (?:[A-Z]+ )*PRIVATE KEY|/Users/[^/\0]+/", data),
            f"Private data or build path in {f.name}")
print("PASS: Finder layout, three-page guide, signed installer contents and universal removal tool")
