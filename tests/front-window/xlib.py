"""The few calls of libX11 that the trial needs."""

import ctypes
import ctypes.util

_lib = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
_xres = ctypes.CDLL(ctypes.util.find_library("XRes") or "libXRes.so.1")

_ulong = ctypes.c_ulong
_pointer = ctypes.c_void_p


class ErrorEvent(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("display", _pointer), ("resource", _ulong),
                ("serial", _ulong), ("code", ctypes.c_ubyte), ("request", ctypes.c_ubyte),
                ("minor", ctypes.c_ubyte)]


class AnyEvent(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("serial", _ulong), ("sent", ctypes.c_int),
                ("display", _pointer), ("window", _ulong)]


class PropertyEvent(ctypes.Structure):
    _fields_ = AnyEvent._fields_ + [("atom", _ulong), ("time", _ulong), ("state", ctypes.c_int)]


class FocusEvent(ctypes.Structure):
    _fields_ = AnyEvent._fields_ + [("mode", ctypes.c_int), ("detail", ctypes.c_int)]


class Event(ctypes.Union):
    _fields_ = [("type", ctypes.c_int), ("any", AnyEvent), ("property", PropertyEvent),
                ("focus", FocusEvent), ("pad", ctypes.c_long * 24)]


class _ClientIdSpec(ctypes.Structure):
    _fields_ = [("client", _ulong), ("mask", ctypes.c_uint)]


class _ClientId(ctypes.Structure):
    _fields_ = [("spec", _ClientIdSpec), ("length", ctypes.c_long), ("value", _pointer)]


def _declare(name, result, *arguments, lib=_lib):
    function = getattr(lib, name)
    function.restype, function.argtypes = result, arguments
    return function


_open = _declare("XOpenDisplay", _pointer, ctypes.c_char_p)
_root = _declare("XDefaultRootWindow", _ulong, _pointer)
_atom = _declare("XInternAtom", _ulong, _pointer, ctypes.c_char_p, ctypes.c_int)
_select = _declare("XSelectInput", ctypes.c_int, _pointer, _ulong, ctypes.c_long)
_sync = _declare("XSync", ctypes.c_int, _pointer, ctypes.c_int)
_pending = _declare("XPending", ctypes.c_int, _pointer)
_next = _declare("XNextEvent", ctypes.c_int, _pointer, ctypes.POINTER(Event))
_fileno = _declare("XConnectionNumber", ctypes.c_int, _pointer)
_free = _declare("XFree", ctypes.c_int, _pointer)
_get_focus = _declare("XGetInputFocus", ctypes.c_int, _pointer, ctypes.POINTER(_ulong),
                      ctypes.POINTER(ctypes.c_int))
_get_property = _declare(
    "XGetWindowProperty", ctypes.c_int, _pointer, _ulong, _ulong, ctypes.c_long, ctypes.c_long,
    ctypes.c_int, _ulong, ctypes.POINTER(_ulong), ctypes.POINTER(ctypes.c_int),
    ctypes.POINTER(_ulong), ctypes.POINTER(_ulong), ctypes.POINTER(_pointer))
_query_tree = _declare(
    "XQueryTree", ctypes.c_int, _pointer, _ulong, ctypes.POINTER(_ulong), ctypes.POINTER(_ulong),
    ctypes.POINTER(ctypes.POINTER(_ulong)), ctypes.POINTER(ctypes.c_uint))
_query_ids = _declare(
    "XResQueryClientIds", ctypes.c_int, _pointer, ctypes.c_long, ctypes.POINTER(_ClientIdSpec),
    ctypes.POINTER(ctypes.c_long), ctypes.POINTER(ctypes.POINTER(_ClientId)), lib=_xres)
_id_pid = _declare("XResGetClientPid", ctypes.c_int, ctypes.POINTER(_ClientId), lib=_xres)
_free_ids = _declare("XResClientIdsDestroy", None, ctypes.c_long, ctypes.POINTER(_ClientId),
                     lib=_xres)

PROPERTY_CHANGE = 1 << 22
STRUCTURE_NOTIFY = 1 << 17
FOCUS_CHANGE = 1 << 21
FOCUS_IN, FOCUS_OUT, DESTROY_NOTIFY, UNMAP_NOTIFY, PROPERTY_NOTIFY = 9, 10, 17, 18, 28


class Display:
    """One connection. Asking about a window that is gone gives None.

    When the X server goes away, libX11 ends the whole program. That is why whoever watches has
    to be a program of its own, whose end counts as "not in front".
    """

    def __init__(self):
        # Kept on the object, or Python frees it while libX11 still calls it.
        self._handler = ctypes.CFUNCTYPE(ctypes.c_int, _pointer, ctypes.POINTER(ErrorEvent))(
            lambda _display, _event: 0)
        _lib.XSetErrorHandler(self._handler)
        self._display = _open(None)
        if not self._display:
            raise OSError("no X server")
        self.root = _root(self._display)
        self._atoms = {}

    def fileno(self):
        return _fileno(self._display)

    def atom(self, name):
        if name not in self._atoms:
            self._atoms[name] = _atom(self._display, name.encode(), 0)
        return self._atoms[name]

    def select(self, window, mask):
        _select(self._display, window, mask)
        _sync(self._display, 0)

    def events(self):
        while _pending(self._display):
            event = Event()
            _next(self._display, ctypes.byref(event))
            yield event

    def _property(self, window, name):
        kind, form, count, left, data = (_ulong(), ctypes.c_int(), _ulong(), _ulong(), _pointer())
        failed = _get_property(self._display, window, self.atom(name), 0, 1024, 0, 0,
                               ctypes.byref(kind), ctypes.byref(form), ctypes.byref(count),
                               ctypes.byref(left), ctypes.byref(data))
        if failed or not data.value:
            return None
        try:
            if form.value == 32:
                return list(ctypes.cast(data, ctypes.POINTER(_ulong))[:count.value])
            return ctypes.string_at(data, count.value * form.value // 8)
        finally:
            _free(data)

    def number(self, window, name):
        value = self._property(window, name)
        return value[0] if isinstance(value, list) and value else None

    def numbers(self, window, name):
        value = self._property(window, name)
        return value if isinstance(value, list) else []

    def text(self, window, name):
        value = self._property(window, name)
        return value.decode(errors="replace") if isinstance(value, bytes) else None

    def input_focus(self):
        window, revert = _ulong(), ctypes.c_int()
        _get_focus(self._display, ctypes.byref(window), ctypes.byref(revert))
        return window.value

    def parent(self, window):
        root, parent, children, count = (_ulong(), _ulong(), ctypes.POINTER(_ulong)(),
                                         ctypes.c_uint())
        if not _query_tree(self._display, window, ctypes.byref(root), ctypes.byref(parent),
                           ctypes.byref(children), ctypes.byref(count)):
            return None
        if children:
            _free(children)
        return parent.value

    def within(self, window, outer):
        """Whether `window` is `outer` or somewhere inside it."""
        while window and window != self.root:
            if window == outer:
                return True
            window = self.parent(window)
        return False

    def pid(self, window):
        """The program that made the window, as the X server knows it, not as the window says."""
        spec, count, ids = _ClientIdSpec(window, 2), ctypes.c_long(), ctypes.POINTER(_ClientId)()
        if _query_ids(self._display, 1, ctypes.byref(spec), ctypes.byref(count),
                      ctypes.byref(ids)):
            return None
        try:
            for index in range(count.value):
                pid = _id_pid(ctypes.byref(ids[index]))
                if pid > 0:
                    return pid
            return None
        finally:
            _free_ids(count.value, ids)
