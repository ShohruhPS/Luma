import os
format = "UDZO"
compression_level = 9
size = '40m'
filesystem = 'HFS+'
files = [os.path.abspath("Luma.app")]
symlinks = {"Applications": "/Applications"}
icon = os.path.abspath('Luma.app/Contents/Resources/Luma.icns')
window_rect = ((240, 155), (660,392))
icon_size = 116
text_size = 14
background = os.path.abspath("Install.png")
icon_locations = {"Luma.app": (182,216), "Applications": (478,216)}
default_view = 'icon-view'
show_icon_preview = True
