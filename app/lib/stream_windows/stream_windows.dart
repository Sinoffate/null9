import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'stream_source.dart';
import 'stream_stage.dart';
import 'window_system.dart';

/// The streams and pages that have a window of their own.
class StreamWindows extends ChangeNotifier {
  StreamWindows(this._system) {
    _system?.onClosing = (view) {
      final window = _open.values.where((w) => w._view == view).firstOrNull;
      switch (window?.source) {
        case null:
          break;
        case final WindowPage page when !page.askToClose():
          break;
        case final source:
          close(source);
      }
      _others.where((w) => w._view == view).firstOrNull?._onClosing();
    };
    _system?.onNoInput = (view) =>
        _others.where((w) => w._view == view).firstOrNull?._onNoInput?.call();
    _system?.onFocus = (view, hasFocus) {
      if (hasFocus) {
        _focused = view;
      } else if (_focused == view) {
        _focused = null;
      }
      notifyListeners();
    };
  }

  static StreamWindows? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Scope>()?.notifier;

  /// The same without hearing of changes, for use outside of a build.
  static StreamWindows? findIn(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Scope>()?.notifier;

  /// How long a window says that a stream has ended.
  static const goodbye = Duration(seconds: 10);

  final WindowSystem? _system;
  final _open = <Object, StreamWindow>{};
  final _others = <OtherWindow>[];
  int? _focused;

  /// Whether this system has windows for streams.
  bool get isSupported => _system != null;

  /// Whether the person is using one of these windows, and not the app's own.
  bool get hasFocus => _focused != null;

  bool isOpen(WindowSource source) => _open.containsKey(source.id);

  /// Opens a window for [source], or changes the one that it has. With [isFullScreen] it
  /// closes when the person leaves full screen. Throws if the system can't open one.
  Future<void> open(WindowSource source, {bool isFullScreen = false}) async {
    final system = _system!;
    if (_open[source.id] case final window?) {
      if (isFullScreen) setFullScreen(window, true);
      return;
    }
    final window = StreamWindow._(source, isFullScreen);
    window._onChange = () => _check(window);
    _open[source.id] = window;
    source.changes.addListener(window._onChange);
    notifyListeners();
    try {
      final view = await system.open(
        title: source.title,
        isFullScreen: isFullScreen,
      );
      if (_open[source.id] != window) {
        await system.close(view);
        return;
      }
      window._view = view;
      notifyListeners();
      _check(window);
    } catch (_) {
      _remove(window);
      rethrow;
    }
  }

  void close(WindowSource source) {
    final window = _open[source.id];
    if (window == null) return;
    final view = window._view;
    if (view != null && _focused == view) _focused = null;
    _remove(window);
    if (view != null) {
      // The engine must not lose a view that something is still drawn in.
      unawaited(
        WidgetsBinding.instance.endOfFrame.then((_) => _system!.close(view)),
      );
    }
  }

  /// Opens a window for something that is no stream. [onClosing] hears that the person wants
  /// it closed, which only [closeOther] does. [onNoInput] hears that another program keeps the
  /// mouse or the keyboard from a window over everything. Throws if the system can't open one.
  Future<OtherWindow> openOther({
    required String title,
    required WidgetBuilder builder,
    required VoidCallback onClosing,
    VoidCallback? onNoInput,
    bool isFullScreen = false,
    bool isOverAll = false,
    bool isOutOfCaptures = false,
  }) async {
    final window = OtherWindow._(builder, onClosing, onNoInput);
    final view = await _system!.open(
      title: title,
      isFullScreen: isFullScreen,
      isOverAll: isOverAll,
      isOutOfCaptures: isOutOfCaptures,
    );
    window._view = view;
    _others.add(window);
    notifyListeners();
    return window;
  }

  void closeOther(OtherWindow window) {
    if (!_others.remove(window)) return;
    if (_focused == window._view) _focused = null;
    notifyListeners();
    unawaited(
      WidgetsBinding.instance.endOfFrame.then(
        (_) => _system!.close(window._view),
      ),
    );
  }

  void setFullScreen(StreamWindow window, bool isFullScreen) {
    if (!isFullScreen && window._closesAfterFullScreen) {
      close(window.source);
      return;
    }
    final view = window._view;
    if (view == null || window.isFullScreen == isFullScreen) return;
    window._isFullScreen = isFullScreen;
    notifyListeners();
    unawaited(_system!.setFullScreen(view, isFullScreen));
  }

  void _check(StreamWindow window) {
    final end = window.source.end;
    if (end == null) {
      window._goodbye?.cancel();
      window._goodbye = null;
    } else if (end.message == null) {
      close(window.source);
    } else {
      window._goodbye ??= Timer(goodbye, () => close(window.source));
    }
  }

  void _remove(StreamWindow window) {
    if (_open[window.source.id] != window) return;
    _open.remove(window.source.id);
    window._goodbye?.cancel();
    window.source.changes.removeListener(window._onChange);
    notifyListeners();
  }
}

/// One stream or page in a window.
class StreamWindow {
  StreamWindow._(this.source, this._isFullScreen)
    : _closesAfterFullScreen = _isFullScreen;

  final WindowSource source;
  final bool _closesAfterFullScreen;
  bool _isFullScreen;
  bool get isFullScreen => _isFullScreen;

  /// Null while the window opens.
  int? _view;
  Timer? _goodbye;
  late final VoidCallback _onChange;
}

/// A window with something else in it.
class OtherWindow {
  OtherWindow._(this._builder, this._onClosing, this._onNoInput);

  final WidgetBuilder _builder;
  final VoidCallback _onClosing;
  final VoidCallback? _onNoInput;
  late final int _view;
}

/// Draws the windows of the streams beside the app in [child], which finds them with
/// [StreamWindows.maybeOf].
class StreamWindowsLayer extends StatefulWidget {
  const StreamWindowsLayer({
    super.key,
    required this.windows,
    required this.child,
  });

  final StreamWindows windows;
  final Widget child;

  @override
  State<StreamWindowsLayer> createState() => _StreamWindowsLayerState();
}

class _StreamWindowsLayerState extends State<StreamWindowsLayer>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // A view can come a moment after its window.
  @override
  void didChangeMetrics() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final windows = widget.windows;
    return _Scope(
      notifier: windows,
      child: ListenableBuilder(
        listenable: windows,
        builder: (context, child) => ViewAnchor(
          view: ViewCollection(
            views: [
              for (final window in windows._open.values)
                if (window._view case final id?)
                  if (windows._system!.viewOf(id) case final view?)
                    View(
                      key: ValueKey(id),
                      view: view,
                      child: _WindowContent(
                        builder: (_) => ListenableBuilder(
                          listenable: windows,
                          builder: (_, _) => switch (window.source) {
                            final StreamSource source => StreamStage(
                              source: source,
                              isFullScreen: window.isFullScreen,
                              onFullScreen: (isFullScreen) =>
                                  windows.setFullScreen(window, isFullScreen),
                            ),
                            final WindowPage page => page.page(
                              isFullScreen: window.isFullScreen,
                              onFullScreen: (isFullScreen) =>
                                  windows.setFullScreen(window, isFullScreen),
                            ),
                            _ => const SizedBox.shrink(),
                          },
                        ),
                      ),
                    ),
              for (final window in windows._others)
                if (windows._system!.viewOf(window._view) case final view?)
                  View(
                    key: ValueKey(window._view),
                    view: view,
                    child: _WindowContent(builder: window._builder),
                  ),
            ],
          ),
          child: child!,
        ),
        child: widget.child,
      ),
    );
  }
}

class _Scope extends InheritedNotifier<StreamWindows> {
  const _Scope({required super.notifier, required super.child});
}

class _WindowContent extends StatelessWidget {
  const _WindowContent({required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => TapRegionSurface(
    // The app's own one hears nothing of what is pressed in this window.
    // Neither do the app's own shortcuts hear its keys, such as Backspace.
    child: Shortcuts(
      shortcuts: WidgetsApp.defaultShortcuts,
      child: DefaultTextEditingShortcuts(child: _pages()),
    ),
  );

  // Dialogs and messages at the bottom belong to this window too.
  Widget _pages() => ScaffoldMessenger(
    child: HeroControllerScope.none(
      child: Navigator(
        onGenerateRoute: (_) => PageRouteBuilder<void>(
          pageBuilder: (context, _, _) => Scaffold(body: builder(context)),
        ),
      ),
    ),
  );
}
