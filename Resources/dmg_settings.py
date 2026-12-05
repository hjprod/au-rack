# dmgbuild settings for the AU Rack disk image (used by dist.sh).
# Writes the Finder layout directly — no AppleScript / Finder automation needed.
app = defines.get("app", "build/AU Rack.app")
background = defines.get("background", "Resources/dmg_background.png")  # @2x picked up automatically

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}

default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
window_rect = ((200, 120), (660, 428))   # 400 pt background + title bar
icon_size = 112
text_size = 13
icon_locations = {
    "AU Rack.app": (165, 180),
    "Applications": (495, 180),
}
