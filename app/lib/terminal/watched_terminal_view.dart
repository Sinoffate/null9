import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/watch_agreement.dart' show WatchEnd, WatchPhase;
import '../profiles/person_picture.dart';
import '../screens/call_places.dart';
import '../screens/encryption_sign.dart' show CheckingRing;
import '../screens/trust_words.dart';
import '../screens/watch_parts.dart';
import '../screens/watching_view.dart' show PictureMessage;
import '../state/session.dart';
import '../stream_windows/stream_source.dart';
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import 'terminal_text.dart';
import 'terminals.dart';

String terminalTitle(String name) => 'Terminal of $name';

/// The terminal of someone else in a window of its own, or on the whole screen.
class WatchedTerminalWindow implements WindowPage {
  WatchedTerminalWindow(this._session, this._opened, this._places)
    : title = terminalTitle(_session.nameIn(_opened.channelId, _opened.userId));

  final Session _session;
  final OpenTerminal _opened;

  /// Puts a [CallPlaces] around its page.
  final Widget Function(Widget child) _places;

  Terminals get _terminals => _session.calls.watching.terminals;

  @override
  Object get id => _opened;
  @override
  final String title;
  @override
  Listenable get changes => _terminals;
  @override
  StreamEnd? get end => !_terminals.watched.contains(_opened)
      ? const StreamEnd.now()
      : _opened.isEnded
      ? StreamEnd(title)
      : null;

  /// The app shows it again.
  @override
  bool askToClose() => true;

  @override
  Widget page({
    required bool isFullScreen,
    required ValueChanged<bool> onFullScreen,
  }) => _places(
    WatchedTerminalView(
      session: _session,
      opened: _opened,
      isFullScreen: isFullScreen,
      onFullScreen: onFullScreen,
    ),
  );
}

/// Someone else's terminal, always in a frame with their name. So whatever a program draws in
/// it, it can't look like a question from Null9. There is no place to type.
class WatchedTerminalView extends StatefulWidget {
  const WatchedTerminalView({
    super.key,
    required this.session,
    required this.opened,
    this.isFullScreen = false,
    this.onFullScreen,
    this.onBack,
  });

  final Session session;
  final OpenTerminal opened;
  final bool isFullScreen;

  /// Null in the app, which has a button for a window instead.
  final ValueChanged<bool>? onFullScreen;

  /// Leads back to the channels on a phone.
  final VoidCallback? onBack;

  @override
  State<WatchedTerminalView> createState() => _WatchedTerminalViewState();
}

class _WatchedTerminalViewState extends State<WatchedTerminalView> {
  static const _smallest = 4.0;
  static const _largest = 40.0;
  static const _padding = EdgeInsets.all(8);

  final _focus = FocusNode(debugLabel: 'watched terminal');
  final _text = GlobalKey<TerminalTextState>();

  /// What the person chose. Null as long as the whole width fits.
  double? _chosen;
  double _shown = 14;
  String? _marked;

  /// Two fingers change the size.
  final _fingers = <int, Offset>{};
  double? _apart;
  double _sizeBefore = 0;

  Session get _session => widget.session;
  Terminals get _terminals => _session.calls.watching.terminals;
  OpenTerminal get _opened => widget.opened;
  String get _name => _session.nameIn(_opened.channelId, _opened.userId);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  // The size of the text

  /// The largest at which all columns fit into [width].
  double _fitting(double width) {
    final columns = max(1, _opened.terminal.screen.columns);
    // The width of a character goes with its size.
    final perColumn = TerminalFont(20).width / 20;
    final size = (width - _padding.horizontal) / columns / perColumn;
    // Not larger than it would be in a terminal of one's own.
    final most = MediaQuery.textScalerOf(context).scale(16);
    return _rounded(min(size, most), down: true);
  }

  static double _rounded(double size, {bool down = false}) =>
      ((down ? (size * 2).floor() : (size * 2).round()) / 2).clamp(
        _smallest,
        _largest,
      );

  void _change(double factor) => _setSize(_shown * factor);

  void _setSize(double size) {
    final rounded = _rounded(size);
    if (rounded != _chosen) setState(() => _chosen = rounded);
  }

  double _between() {
    final [one, other] = _fingers.values.toList();
    return max(1, (one - other).distance);
  }

  void _touched(PointerEvent event, {required bool isDown}) {
    if (event.kind != PointerDeviceKind.touch) return;
    if (isDown) {
      _fingers[event.pointer] = event.position;
    } else {
      _fingers.remove(event.pointer);
    }
    _apart = _fingers.length == 2 ? _between() : null;
    _sizeBefore = _shown;
  }

  void _moved(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    _fingers[event.pointer] = event.position;
    if (_apart case final apart?) _setSize(_sizeBefore * _between() / apart);
  }

  // Keys

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed &&
        keys.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.keyL) {
      _readLine();
      return KeyEventResult.handled;
    }
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (event.character == '+') {
      _change(1.2);
      return KeyEventResult.handled;
    }
    if (event.character == '-') {
      _change(1 / 1.2);
      return KeyEventResult.handled;
    }
    // With Shift, they change what is marked.
    if (keys.isShiftPressed) return KeyEventResult.ignored;
    final text = _text.currentState;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        text?.scrollBy(1);
      case LogicalKeyboardKey.arrowDown:
        text?.scrollBy(-1);
      case LogicalKeyboardKey.pageUp:
        text?.scrollBy(20);
      case LogicalKeyboardKey.pageDown:
        text?.scrollBy(-20);
      case LogicalKeyboardKey.end:
        text?.backToNow();
      case LogicalKeyboardKey.escape when widget.isFullScreen:
        widget.onFullScreen!(false);
      case LogicalKeyboardKey.f11 when widget.onFullScreen != null:
        widget.onFullScreen!(!widget.isFullScreen);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _readLine() => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      _opened.terminal.screen.lastRow,
      TextDirection.ltr,
    ),
  );

  void _copy() {
    if (_marked case final text?) {
      unawaited(Clipboard.setData(ClipboardData(text: text)));
    }
  }

  Future<void> _openWindow(
    StreamWindows windows, {
    bool isFullScreen = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final places = CallPlaces.of(context);
    try {
      await windows.open(
        WatchedTerminalWindow(_session, _opened, places.around),
        isFullScreen: isFullScreen,
      );
    } on PlatformException {
      messenger.showSnackBar(
        const SnackBar(content: Text("The window couldn't be opened")),
      );
    }
  }

  // How it looks

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _terminals,
      _opened.terminal,
      _session.codeChecks,
    ]),
    builder: (context, _) {
      final palette = context.palette;
      final windows = widget.onFullScreen == null
          ? StreamWindows.maybeOf(context)
          : null;
      final source = WatchedTerminalWindow(_session, _opened, (child) => child);
      final isElsewhere = windows?.isOpen(source) ?? false;
      final frame = isElsewhere
          ? PictureMessage(
              icon: Icon(Icons.open_in_new, size: 36, color: palette.text),
              title: 'It is open in its own window',
              text: '',
              buttons: [
                OutlinedButton(
                  onPressed: () => windows!.close(source),
                  child: const Text('Show it here'),
                ),
              ],
            )
          : _instead(palette) ?? _frame(palette);
      final page = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.onFullScreen == null) _heading(palette),
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.onFullScreen != null
                    ? 0
                    : widget.onBack == null
                    ? 16
                    : 8,
              ),
              child: frame,
            ),
          ),
          if (!isElsewhere && !_opened.isEnded) _buttons(windows),
        ],
      );
      return ColoredBox(color: palette.main, child: page);
    },
  );

  Widget _heading(Palette palette) {
    final channel = _session.loadedChannel(_opened.channelId);
    return Container(
      constraints: BoxConstraints(minHeight: palette.headerHeight),
      padding: EdgeInsets.fromLTRB(
        widget.onBack != null ? 8 : palette.inset,
        2,
        12,
        2,
      ),
      child: Row(
        children: [
          if (widget.onBack case final onBack?)
            IconButton(
              tooltip: 'Back',
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back),
            ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                channel?.name ?? terminalTitle(_name),
                style: palette.heading(palette.titleSize),
              ),
            ),
          ),
          if (!_opened.isEnded)
            IconButton(
              tooltip: 'Stop watching',
              onPressed: () => _terminals.close(_opened),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }

  /// What stands in place of the terminal.
  Widget? _instead(Palette palette) {
    final name = _name;
    Widget message(
      IconData icon,
      String title,
      String text, {
      bool mayTryAgain = true,
    }) => PictureMessage(
      icon: Icon(icon, size: 36, color: palette.text),
      title: title,
      text: text,
      buttons: [
        OutlinedButton(
          onPressed: () => _terminals.close(_opened),
          child: const Text('Close'),
        ),
        if (mayTryAgain && widget.onFullScreen == null)
          FilledButton(
            onPressed: () =>
                CallPlaces.of(context)
                    .watchTerminal(_opened.channelId, _opened.userId),
            child: const Text('Open it again'),
          ),
      ],
    );
    if (_opened.terminal.isBroken) {
      return message(
        Icons.warning_amber_rounded,
        'This terminal was closed',
        'It sent something that Null9 does not show. The call goes on.',
      );
    }
    final watch = _opened.terminal.watch;
    if (_opened.hasFailed) {
      return message(
        Icons.warning_amber_rounded,
        'This terminal could not be opened',
        'There may be no connection to the server.',
      );
    }
    if (watch?.phase == WatchPhase.ended) {
      return switch (watch!.end) {
        WatchEnd.over => message(
          Icons.terminal,
          '$name stopped sharing the terminal',
          'The text is gone. The call goes on.',
          mayTryAgain: false,
        ),
        WatchEnd.takenOut => message(
          Icons.visibility_off_outlined,
          "You can't see this terminal any more",
          '$name took you out of it. The call goes on.',
          mayTryAgain: false,
        ),
        WatchEnd.removed || WatchEnd.notInCall => message(
          Icons.visibility_off_outlined,
          "You can't see this terminal any more",
          'Only those in the call can.',
          mayTryAgain: false,
        ),
        WatchEnd.full => message(
          Icons.people_outline,
          'This terminal is full',
          'No more people can watch it right now.',
        ),
        WatchEnd.tooMany => message(
          Icons.terminal,
          'You watch too many terminals',
          'Stop watching another one first.',
        ),
        WatchEnd.notPrivate => message(
          Icons.warning_amber_rounded,
          'This terminal could not be checked',
          "What arrived was not from $name's device, so Null9 did not open it.",
        ),
        WatchEnd.notAvailable || WatchEnd.stopped || null => message(
          Icons.terminal,
          'This terminal is not available',
          '$name may have stopped sharing it, or their app did not let this device in.',
        ),
      };
    }
    if (watch?.phase == WatchPhase.asking) {
      final sharer = _terminals.sharerOf(_opened);
      return PictureMessage(
        icon: Icon(
          Icons.warning_amber_rounded,
          size: 36,
          color: palette.danger,
        ),
        title: 'Is this $name?',
        text: [
          if (sharer != null)
            trustWarning(
              _session.codeChecks,
              personOf(sharer),
              name: name,
            ).join(),
          'Nothing is shown until you decide.',
        ].join(' '),
        buttons: [
          OutlinedButton(
            onPressed: watch!.accept,
            child: const Text('Watch anyway'),
          ),
          FilledButton(
            onPressed: () => _terminals.close(_opened),
            child: const Text("Don't watch"),
          ),
        ],
      );
    }
    return null;
  }

  Widget _frame(Palette palette) {
    final name = _name;
    final terminal = _opened.terminal;
    final screen = terminal.screen;
    return LayoutBuilder(
      builder: (context, box) => Container(
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(
          border: Border.all(color: palette.muted, width: 2),
          borderRadius: widget.isFullScreen ? null : palette.corners,
        ),
        decoration: BoxDecoration(
          color: Color(0xff000000 | terminalNormal.$2),
          borderRadius: widget.isFullScreen ? null : palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: palette.panel,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                spacing: 10,
                children: [
                  PersonPicture(id: _opened.userId, name: name, size: 24),
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          terminalTitle(name),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: palette.text,
                          ),
                        ),
                        Text(
                          box.maxWidth < 560 ? 'You can only watch' : 'Everyone in the call can read this. You can only watch',
                          style: TextStyle(fontSize: 14, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: screen,
                builder: (context, _) => Stack(
                  fit: StackFit.expand,
                  children: [
                    _terminal(isDimmed: terminal.isPaused),
                    if (_over(name) case final over?) Center(child: over),
                    if (screen.isBehind && !terminal.isPaused)
                      const Align(
                        alignment: Alignment.bottomCenter,
                        child: _CatchingUp(),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _terminal({required bool isDimmed}) => LayoutBuilder(
    builder: (context, box) {
      _shown = _chosen ?? _fitting(box.maxWidth);
      return Listener(
        onPointerDown: (event) {
          _touched(event, isDown: true);
          if (!_focus.hasFocus) _focus.requestFocus();
        },
        onPointerMove: _moved,
        onPointerUp: (event) => _touched(event, isDown: false),
        onPointerCancel: (event) => _touched(event, isDown: false),
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Semantics(
            container: true,
            label: terminalTitle(_name),
            child: Opacity(
              opacity: isDimmed ? 0.4 : 1,
              child: TerminalText(
                key: _text,
                screen: _opened.terminal.screen,
                font: TerminalFont(_shown),
                padding: _padding,
                onSelected: (text) {
                  final had = _marked != null;
                  _marked = text;
                  if (had != (text != null)) setState(() {});
                },
              ),
            ),
          ),
        ),
      );
    },
  );

  /// What stands over the terminal, or null.
  Widget? _over(String name) {
    final terminal = _opened.terminal;
    if (terminal.isPaused) {
      return _Card(
        icon: const Icon(Icons.pause, size: 28),
        title: 'Paused',
        text: terminal.screen.isEmpty
            ? 'You see it when $name goes on'
            : '$name goes on when they are ready',
      );
    }
    if (terminal.watch?.phase == WatchPhase.reconnecting) {
      return _Card(
        icon: CheckingRing(colour: context.palette.text, size: 28),
        title: 'Reconnecting',
        text: '',
      );
    }
    if (terminal.screen.isEmpty) {
      return _Card(
        icon: CheckingRing(colour: context.palette.text, size: 28),
        title: 'Waiting for the picture',
        text: 'At most a few seconds',
      );
    }
    return null;
  }

  Widget _buttons(StreamWindows? windows) {
    final count = _terminals.viewersOf(_opened).length;
    final hasWindows = windows?.isSupported ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Smaller text',
                  onPressed: () => _change(1 / 1.2),
                  icon: const Icon(Icons.text_decrease),
                ),
                IconButton(
                  tooltip: 'Larger text',
                  onPressed: () => _change(1.2),
                  icon: const Icon(Icons.text_increase),
                ),
                OutlinedButton.icon(
                  onPressed: _marked == null ? null : _copy,
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copy'),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: () => unawaited(
              showCallWindow(
                context,
                _Viewers(session: _session, opened: _opened),
              ),
            ),
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: Text(viewersInWords(count)),
          ),
          if (hasWindows) ...[
            IconButton(
              tooltip: 'Open in its own window',
              onPressed: () => unawaited(_openWindow(windows!)),
              icon: const Icon(Icons.open_in_new),
            ),
            IconButton(
              tooltip: 'Full screen',
              onPressed: () =>
                  unawaited(_openWindow(windows!, isFullScreen: true)),
              icon: const Icon(Icons.fullscreen),
            ),
          ],
          if (widget.onFullScreen case final onFullScreen?)
            IconButton(
              tooltip: widget.isFullScreen
                  ? 'Leave full screen'
                  : 'Full screen',
              onPressed: () => onFullScreen(!widget.isFullScreen),
              icon: Icon(
                widget.isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
              ),
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.icon, required this.title, required this.text});

  final Widget icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              icon,
              Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: palette.text,
                ),
              ),
              if (text.isNotEmpty)
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Something did not arrive. The next whole picture comes within seconds.
class _CatchingUp extends StatelessWidget {
  const _CatchingUp();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      color: palette.panel,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        spacing: 10,
        children: [
          CheckingRing(colour: palette.text, size: 16),
          Text(
            'Catching up',
            style: TextStyle(fontSize: 14, color: palette.text),
          ),
        ],
      ),
    );
  }
}

class _Viewers extends StatelessWidget {
  const _Viewers({required this.session, required this.opened});

  final Session session;
  final OpenTerminal opened;

  @override
  Widget build(BuildContext context) {
    final terminals = session.calls.watching.terminals;
    return ListenableBuilder(
      listenable: terminals,
      builder: (context, _) => CallWindow(
        title: 'Who watches this terminal',
        close: 'Close',
        children: [
          ViewerRows(
            checks: session.codeChecks,
            viewers: terminals.viewersOf(opened),
          ),
        ],
      ),
    );
  }
}

/// Stands in the call panel while this person watches a terminal.
class WatchedTerminalPanel extends StatelessWidget {
  const WatchedTerminalPanel({
    super.key,
    required this.session,
    required this.opened,
  });

  final Session session;
  final OpenTerminal opened;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = session.nameIn(opened.channelId, opened.userId);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 2, 6, 2),
      decoration: BoxDecoration(
        border: Border.all(color: palette.listMuted),
        borderRadius: palette.corners,
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () =>
                  CallPlaces.of(context)
                      .watchTerminal(opened.channelId, opened.userId),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: Text(
                    "Watching $name's terminal",
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: palette.listText,
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: "Stop watching $name's terminal",
            color: palette.listText,
            onPressed: () => session.calls.watching.terminals.close(opened),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}
