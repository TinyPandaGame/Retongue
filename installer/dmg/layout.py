"""dmgbuild settings. Only the three listed items are visible in Finder."""
from pathlib import Path

stage = Path(defines["stage"])
format = "ULMO"
filesystem = "HFS+"
background = str(stage / "background.tiff")
icon = str(stage / "Volume.icns")
# Finder includes a 32 pt title bar in the window bounds on current macOS.
window_rect = ((160, 120), (780, 522))
icon_locations = {
    "安装 Retongue.pkg": (160, 290),
    "使用说明.pdf": (390, 290),
    "卸载 Retongue.app": (620, 290),
}
files = [str(stage / name) for name in icon_locations]
default_view = "icon-view"
show_icon_preview = False
icon_size = 84
text_size = 14
# Finder can discard the entire icon view dictionary at 100 points or above.
grid_spacing = 68
