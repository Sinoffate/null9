"""One window with a title. GDK_BACKEND says whether it goes through X11 or Wayland."""

import sys

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gtk  # noqa: E402

window = Gtk.Window(title=sys.argv[1])
window.set_default_size(400, 300)
window.add(Gtk.Entry())
window.connect("destroy", Gtk.main_quit)
if "--full" in sys.argv:
    window.fullscreen()
window.show_all()
Gtk.main()
