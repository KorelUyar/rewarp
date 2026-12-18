# dmgbuild settings for Rewarp's install window (scripts/make-dmg.sh passes app and background).
# dmgbuild writes the window's .DS_Store itself: no Finder, no AppleScript.
import os
app = defines["app"]
background = defines["background"]            # background.png; background@2x.png next to it is picked up for Retina
volume_name = "Rewarp"
format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
window_rect = ((200, 140), (660, 448))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
include_icon_view_settings = True
icon_size = 128
text_size = 12
arrange_by = None
icon_locations = {os.path.basename(app): (165, 190), "Applications": (495, 190)}
hide_extension = [os.path.basename(app)]
