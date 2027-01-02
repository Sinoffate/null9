import 'dart:async';
import 'dart:math';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/keys/terminals.dart';
import '../call/watch_agreement.dart' show OwnShareEnd;
import '../call/watching.dart';
import '../profiles/person_picture.dart';
import '../screens/call_places.dart';
import '../screens/share_viewers.dart';
import '../screens/watch_parts.dart';
import '../state/session.dart';
import '../stream_windows/stream_source.dart';
import '../theme/palette.dart';
import 'own_terminal.dart';
import 'terminal_keyboard.dart';
import 'terminal_part.dart';
import 'terminal_screen.dart';
import 'terminal_text.dart';
import 'terminals.dart';

/// The window with the terminal of this person.
class OwnTerminalWindow implements WindowPage {
  /// [_places] puts a [CallPlaces] around its page.
  OwnTerminalWindow(this._session, this._places);

  final Session _session;
  final Widget Function(Widget child) _places;

  Terminals get _terminals => _session.calls.watching.terminals;

  /// There is only one.
  @override
  Object get id => OwnTerminalWindow;
  @override
  String get title => 'Terminal, Null9';
  @override
  Listenable get changes => _terminals;
  @override
  StreamEnd? get end => _terminals.own == null ? const StreamEnd.now() : null;

  final _asked = _Asked();

  @override
  bool askToClose() {
    _asked.hasPage ? _asked.ask() : _terminals.closeOwn();
    return false;
  }

  @override
  Widget page({
    required bool isFullScreen,
    required ValueChanged<bool> onFullScreen,
  }) => _places(
    ListenableBuilder(
      // The session says how many people are in the call.
      listenable: Listenable.merge([_terminals, _session]),
      builder: (_, _) => switch (_terminals.own) {
        final own? => OwnTerminalPage(
          key: ObjectKey(own),
          session: _session,
          terminal: own,
          asksToClose: _asked,
        ),
        null => const SizedBox.shrink(),
      },
    ),
  );
}

/// Fires when the person wants to close the window.
class _Asked extends ChangeNotifier {
  bool get hasPage => hasListeners;
  void ask() => notifyListeners();
}

String _peopleInWords(int count) => count == 1 ? '1 person' : '$count people';

/// A terminal of this person, with a bar and an edge that say who sees it. The bar and the edge
/// are drawn here, where nothing in the terminal can reach.
class OwnTerminalPage extends StatefulWidget {
  const OwnTerminalPage({
    super.key,
    required this.session,
    required this.terminal,
    this.asksToClose,
  });

  final Session session;
  final OwnTerminal terminal;
  final Listenable? asksToClose;

  /// How wide the edge is. It is always there, or going live would change the size.
  static const edge = 8.0;

  @override
  State<OwnTerminalPage> createState() => _OwnTerminalPageState();
}

class _OwnTerminalPageState extends State<OwnTerminalPage> {
  final _keyboard = FocusNode(debugLabel: 'terminal');
  final _bar = FocusScopeNode(debugLabel: 'terminal bar');
  final _question = FocusScopeNode(debugLabel: 'terminal question');
  final _text = GlobalKey<TerminalTextState>();
  String? _marked;
  Timer? _resize;
  (int, int)? _size;
  late var _phase = _own.phase;
  bool _isClosing = false;

  /// What the call would see.
  TerminalScreen? _asked;
  TerminalQuestion? _askedAbout;

  /// Whether something was printed since.
  bool _stillPrints = false;

  /// Whether the window has room for all of it, large enough to read.
  bool _isReadable = true;
  static const _smallest = 8.0;

  OwnTerminal get _own => widget.terminal;
  Terminals get _terminals => widget.session.calls.watching.terminals;

  @override
  void initState() {
    super.initState();
    _own.addListener(_changed);
    _own.screen.addListener(_printed);
    widget.asksToClose?.addListener(_close);
    _changed();
  }

  @override
  void dispose() {
    _own.removeListener(_changed);
    _own.screen.removeListener(_printed);
    widget.asksToClose?.removeListener(_close);
    _resize?.cancel();
    _keyboard.dispose();
    _bar.dispose();
    _question.dispose();
    super.dispose();
  }

  void _changed() {
    final question = _own.question;
    if (question != _askedAbout) {
      final hadQuestion = _askedAbout != null;
      _askedAbout = question;
      _stillPrints = false;
      _asked = question == null
          ? null
          : (TerminalScreen()..add(question.picture));
      // No button has the focus. Whoever still types must not agree with Enter.
      if (question != null) {
        _question.requestFocus();
      } else if (hadQuestion) {
        _keyboard.requestFocus();
      }
    }
    if (_own.phase != _phase) {
      _phase = _own.phase;
      if (_wordsFor(_phase) case final words?) _say(words);
    }
    if (mounted) setState(() {});
  }

  void _printed() {
    if (_asked == null || _stillPrints) return;
    setState(() => _stillPrints = true);
  }

  String? _wordsFor(OwnTerminalPhase phase) => switch (phase) {
    OwnTerminalPhase.live => 'Live. Everyone in the call can read all of this.',
    OwnTerminalPhase.paused =>
      _own.isOldTextBack
          ? 'Paused, because something from the last pause came back'
          : 'Paused',
    OwnTerminalPhase.private => 'Only you see this',
    OwnTerminalPhase.ended => 'The terminal has ended',
    OwnTerminalPhase.starting => null,
  };

  void _say(String words) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        words,
        TextDirection.ltr,
      ),
    );
  });

  // What the keyboard asks for

  void _readLine() => _say(_own.screen.lastRow);

  void _copy() {
    if (_marked case final text?) {
      unawaited(Clipboard.setData(ClipboardData(text: text)));
    }
  }

  Future<void> _paste(String text) async {
    final messenger = ScaffoldMessenger.of(context);
    // A line that ends runs, so one with an end asks too.
    if (text.contains(_lineEnd)) {
      final mayPaste = await showDialog<bool>(
        context: context,
        builder: (_) => _PasteQuestion(text: text),
      );
      if (mounted) _keyboard.requestFocus();
      if (mayPaste != true || !mounted) return;
    }
    if (!_own.paste(text)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('This is too long to paste')),
      );
    }
  }

  Future<void> _close() async {
    if (_isClosing) return;
    _isClosing = true;
    final isBusy = await _own.isBusy();
    if (!mounted) return;
    final mayClose =
        !isBusy ||
        await showDialog<bool>(
              context: context,
              builder: (_) => _CloseQuestion(isShared: _own.isShared),
            ) ==
            true;
    _isClosing = false;
    // It can have ended meanwhile, and another one be there.
    if (mayClose && _terminals.own == _own) _terminals.closeOwn();
  }

  void _resizeTo(int columns, int rows) {
    if (_size == (columns, rows)) return;
    final isFirst = _size == null;
    _size = (columns, rows);
    _resize?.cancel();
    // Programs draw everything anew each time, and dragging a window changes it often.
    _resize = Timer(Duration(milliseconds: isFirst ? 0 : 100), () {
      _own.resize(columns, rows);
      setState(() {});
    });
  }

  // How it looks

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isLive = _phase == OwnTerminalPhase.live;
    final isPaused = _phase == OwnTerminalPhase.paused;
    final font = TerminalFont(
      min(40, MediaQuery.textScalerOf(context).scale(14)).roundToDouble(),
    );
    final barHeight = max(
      54.0,
      MediaQuery.textScalerOf(context).scale(32) * 1.35 + 8,
    );
    return ColoredBox(
      color: isLive ? palette.accent : palette.panel,
      child: CustomPaint(
        painter: isPaused
            ? _BrokenEdge(palette.muted, OwnTerminalPage.edge)
            : null,
        child: Padding(
          padding: const EdgeInsets.all(OwnTerminalPage.edge),
          child: LayoutBuilder(
            builder: (context, box) {
              // Only the window gives the terminal its size. A note or a question takes room
              // from the view alone: another size makes Windows draw old text again, and that
              // is a pause.
              _resizeTo(
                (box.maxWidth - _padding.horizontal) ~/ font.width,
                (box.maxHeight - barHeight - _padding.vertical) ~/ font.height,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FocusScope(node: _bar, child: _barOf(palette, barHeight)),
                  ViewerQuestion.terminal(session: widget.session),
                  for (final note in _notes()) note,
                  Expanded(
                    child: switch (_asked) {
                      null => _terminal(font),
                      final asked => _wholePicture(asked, font, palette),
                    },
                  ),
                  if (_askedAbout != null) _questionBar(palette),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  static const _padding = EdgeInsets.all(8);

  /// What the call would see, smaller if it has to be. The person must not agree to rows that
  /// are out of view.
  Widget _wholePicture(
    TerminalScreen asked,
    TerminalFont font,
    Palette palette,
  ) => LayoutBuilder(
    builder: (context, box) {
      final whole = Size(
        max(1, asked.columns) * font.width + _padding.horizontal,
        max(1, asked.rows.length) * font.height + _padding.vertical,
      );
      final scale = min(
        1.0,
        min(box.maxWidth / whole.width, box.maxHeight / whole.height),
      );
      final isReadable = font.size * scale >= _smallest;
      if (isReadable != _isReadable) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _isReadable = isReadable);
        });
      }
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: isReadable ? Alignment.topLeft : Alignment.center,
        child: isReadable
            ? SizedBox.fromSize(
                size: whole,
                child: TerminalText(
                  key: ObjectKey(asked),
                  screen: asked,
                  font: font,
                  padding: _padding,
                ),
              )
            : Padding(
                padding: _padding,
                child: Text(
                  'Make the window larger to see all that the others would see.',
                  style: TextStyle(fontSize: 15, color: palette.text),
                ),
              ),
      );
    },
  );

  Widget _terminal(TerminalFont font) => Semantics(
    container: true,
    label: 'Terminal. Control Shift F6 leaves it.',
    child: TerminalKeyboard(
      terminal: _own,
      focus: _keyboard,
      text: _text,
      font: font,
      onLeave: _bar.requestFirst,
      onCopy: _copy,
      onPaste: (text) => unawaited(_paste(text)),
      onReadLine: _readLine,
      child: ListenableBuilder(
        listenable: _keyboard,
        builder: (_, _) => TerminalText(
          key: _text,
          screen: _own.screen,
          font: font,
          padding: _padding,
          hasKeyboard: _keyboard.hasFocus,
          onSelected: (text) => _marked = text,
        ),
      ),
    ),
  );

  Widget _barOf(Palette palette, double height) {
    final isLive = _phase == OwnTerminalPhase.live;
    final ink = isLive ? palette.onAccent : palette.text;
    final viewers = _terminals.ownViewers;
    final isAsked = _askedAbout != null;
    final (icon, title, more) = switch (_phase) {
      _ when isAsked => (
        Icons.visibility_outlined,
        'The others are about to see this',
        _phase == OwnTerminalPhase.paused ? 'Still paused' : 'Not shown yet',
      ),
      OwnTerminalPhase.starting => (Icons.terminal, 'Starting', ''),
      OwnTerminalPhase.private => (
        Icons.visibility_off_outlined,
        'Only you see this',
        '',
      ),
      OwnTerminalPhase.live when _own.isReconnecting => (
        Icons.sync,
        'Reconnecting',
        'Others see the last picture',
      ),
      OwnTerminalPhase.live => (
        Icons.sensors,
        viewers.isEmpty
            ? 'Live: nobody watches yet'
            : 'Live: ${_peopleInWords(viewers.length)} '
                  '${viewers.length == 1 ? 'watches' : 'watch'}',
        'Everyone in the call can read all of this',
      ),
      OwnTerminalPhase.paused => (
        Icons.pause,
        'Paused',
        _own.isOldTextBack
            ? 'Something from an earlier pause came back on the screen'
            : 'Others see "Paused" and nothing new',
      ),
      OwnTerminalPhase.ended => (
        Icons.info_outline,
        'The terminal has ended',
        '',
      ),
    };
    final heading = Text(
      title,
      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: ink),
    );
    final canSee =
        !isAsked && _own.isShared && viewers.isNotEmpty && !_own.isReconnecting;
    final outlined = OutlinedButton.styleFrom(
      foregroundColor: ink,
      side: BorderSide(color: ink),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 6, 8),
        child: Row(
          spacing: 10,
          children: [
            Icon(icon, color: ink, size: 20),
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                children: [
                  if (canSee)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: ink,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                      ),
                      onPressed: () => unawaited(
                        showCallWindow(
                          context,
                          TerminalViewers(session: widget.session),
                        ),
                      ),
                      iconAlignment: IconAlignment.end,
                      icon: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          for (final one in viewers.take(3))
                            PersonPicture(
                              id: one.userId,
                              name: one.name,
                              size: 24,
                            ),
                        ],
                      ),
                      label: heading,
                    )
                  else
                    heading,
                  if (more.isNotEmpty)
                    Text(
                      more,
                      style: TextStyle(
                        fontSize: 15,
                        color: isLive ? ink : palette.muted,
                      ),
                    ),
                ],
              ),
            ),
            if (_size case (final columns, final rows)
                when _phase == OwnTerminalPhase.private && !isAsked)
              Text(
                '$columns × $rows',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            if (!isAsked) ..._buttons(outlined),
          ],
        ),
      ),
    );
  }

  List<Widget> _buttons(ButtonStyle outlined) => switch (_phase) {
    OwnTerminalPhase.private => [
      FilledButton.icon(
        onPressed: widget.session.callChannel == null ? null : _own.ask,
        icon: const Icon(Icons.visibility_outlined, size: 18),
        label: const Text('Show it to the call'),
      ),
    ],
    OwnTerminalPhase.live => [
      Tooltip(
        message: 'Ctrl+Shift+F6 in the terminal leads here',
        child: OutlinedButton.icon(
          style: outlined,
          onPressed: _own.pause,
          icon: const Icon(Icons.pause, size: 18),
          label: const Text('Pause'),
        ),
      ),
      _stop(outlined),
    ],
    OwnTerminalPhase.paused => [
      FilledButton.icon(
        onPressed: _own.ask,
        icon: const Icon(Icons.play_arrow, size: 18),
        label: const Text('Go on…'),
      ),
      _stop(outlined),
    ],
    OwnTerminalPhase.starting || OwnTerminalPhase.ended => const [],
  };

  Widget _stop(ButtonStyle style) => OutlinedButton.icon(
    style: style,
    onPressed: _own.stopSharing,
    icon: const Icon(Icons.stop, size: 18),
    label: const Text('Stop', semanticsLabel: 'Stop showing it'),
  );

  Iterable<Widget> _notes() sync* {
    final channel = widget.session.callChannel?.name;
    switch (_own.end) {
      case null:
        break;
      case PartEnd.administrator:
        yield _Line(
          icon: Icons.lock_outline,
          title: 'Not while Null9 runs as an administrator',
          text: 'Start Null9 in the normal way to share a terminal.',
          buttons: [_closeButton()],
        );
      case final end:
        yield _Line(
          title: end == PartEnd.noShell
              ? 'The terminal could not start'
              : 'The terminal has ended',
          text: end == PartEnd.noShell
              ? 'Your usual shell did not start.'
              : 'Nobody sees it any more. The call goes on.',
          buttons: [
            OutlinedButton(
              onPressed: _terminals.openAnew,
              child: const Text('Open a new one'),
            ),
            _closeButton(),
          ],
        );
    }
    if (_own.left != TerminalLeft.nothing) {
      yield const _Line(
        title: 'Others see this with fewer colors',
        text:
            'There is too much on the screen at once. If fewer colors are not enough, '
            'rows are left out.',
      );
    }
    if (_askedAbout != null) return;
    final isPrivate = _phase == OwnTerminalPhase.private;
    if (_own.wasJustSeen && (isPrivate || _phase == OwnTerminalPhase.paused)) {
      yield _Line(
        icon: Icons.visibility_off_outlined,
        title: isPrivate
            ? 'Only you see this again'
            : 'Others see nothing new now',
        text: 'Was there a password or key? It was seen and could be copied, so change it now.',
      );
    }
    if (_own.isWithdrawn) {
      yield const _Line(
        icon: Icons.visibility_off_outlined,
        title: 'Nothing was shown',
        text: 'The call changed before others could see it.',
      );
    }
    if (!isPrivate) return;
    switch (_own.shareEnd) {
      case null || OwnShareEnd.stopped || OwnShareEnd.over:
        break;
      case OwnShareEnd.notInCall:
        yield const _Line(
          icon: Icons.visibility_off_outlined,
          title: 'Only you see this again',
          text: 'You are not in the call any more. Your terminal goes on.',
        );
      case OwnShareEnd.removed:
        yield _Line(
          icon: Icons.visibility_off_outlined,
          title: 'Only you see this again',
          text:
              'You may not share ${channel == null ? 'there' : 'in $channel'} any more. '
              'Your terminal goes on.',
        );
      case OwnShareEnd.noAnswer:
        yield const _Line(
          icon: Icons.warning_amber_rounded,
          title: 'Nobody sees it',
          text: 'This server is too old for terminals.',
        );
      case OwnShareEnd.notPrivate:
        yield const _Line(
          icon: Icons.warning_amber_rounded,
          title: 'Nobody sees it any more',
          text: 'The server did something that an honest one never does.',
        );
      case OwnShareEnd.failed:
        yield _Line(
          icon: Icons.warning_amber_rounded,
          title: 'Nobody sees it',
          text: 'The encryption for it did not start.',
          buttons: [
            FilledButton(onPressed: _own.ask, child: const Text('Try again')),
          ],
        );
    }
  }

  Widget _closeButton() => OutlinedButton(
    onPressed: _terminals.closeOwn,
    child: const Text('Close'),
  );

  Widget _questionBar(Palette palette) {
    final isFirst = _phase != OwnTerminalPhase.paused;
    final count = widget.session.callersInCall.length;
    final call = widget.session.callChannel;
    final channel = call?.name ?? 'the call';
    // The session can hear of another call first. Then the name here is of that one already.
    final isSameCall = call?.id == _askedAbout!.channelId;
    final lacksRows = _askedAbout!.lacksRows;
    final words = TextStyle(fontSize: 15, height: 1.4, color: palette.text);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _own.decline,
      },
      child: FocusScope(
        node: _question,
        child: Container(
          color: palette.panel,
          padding: const EdgeInsets.fromLTRB(8, 12, 6, 6),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 10,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    if (isFirst)
                      Text(
                        'Everyone in $channel sees all that this terminal prints from now on, also '
                        'passwords and keys that a program shows. They can copy it.',
                        style: words,
                      ),
                    Text(
                      '${_peopleInWords(count)} ${count == 1 ? 'is' : 'are'} in the call. '
                      '${isFirst ? 'What is on the screen now is sent too.' : 'What went by during the pause is never sent.'}',
                      style: words,
                    ),
                    if (lacksRows)
                      Text(
                        'There is more on the screen than fits into one picture, so rows are missing '
                        'here. Clear the screen first, or start with an empty one.',
                        style: words.copyWith(color: palette.warning),
                      ),
                    if (_askedAbout!.hasChanged || _stillPrints)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _askedAbout!.hasChanged
                              ? 'Something new was printed, so nothing was shown. Look again. If it '
                                    'goes on, start with an empty screen.'
                              : 'Something still prints here. You will be asked again, unless you '
                                    'start with an empty screen.',
                          style: words.copyWith(color: palette.warning),
                        ),
                      ),
                  ],
                ),
              ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _own.decline,
                    child: Text(isFirst ? 'Not yet' : 'Stay paused'),
                  ),
                  OutlinedButton(
                    onPressed: isSameCall ? _own.showEmpty : null,
                    child: const Text('Start with an empty screen'),
                  ),
                  FilledButton.icon(
                    onPressed: isSameCall && !lacksRows && _isReadable
                        ? _own.show
                        : null,
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('Show this'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

extension on FocusScopeNode {
  /// Gives the focus to the first button.
  void requestFirst() {
    final first = traversalDescendants.firstOrNull;
    (first ?? this).requestFocus();
  }
}

final _lineEnd = RegExp(r'\r\n|\r|\n');

/// What the person should know, between the bar and the terminal.
class _Line extends StatelessWidget {
  const _Line({
    this.icon = Icons.info_outline,
    required this.title,
    required this.text,
    this.buttons = const [],
  });

  final IconData icon;
  final String title;
  final String text;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        color: palette.panel,
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(icon, size: 20, color: palette.text),
            Expanded(
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$title. ',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        TextSpan(
                          text: text,
                          style: TextStyle(color: palette.muted),
                        ),
                      ],
                    ),
                    style: TextStyle(fontSize: 15, color: palette.text),
                  ),
                  ...buttons,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A gray edge with gaps, which differs from the yellow one by more than its color.
class _BrokenEdge extends CustomPainter {
  const _BrokenEdge(this.colour, this.width);

  final Color colour;
  final double width;
  static const _dash = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = colour;
    for (var x = 0.0; x < size.width; x += _dash * 1.5) {
      final long = min(_dash, size.width - x);
      canvas
        ..drawRect(Rect.fromLTWH(x, 0, long, width), paint)
        ..drawRect(Rect.fromLTWH(x, size.height - width, long, width), paint);
    }
    for (var y = 0.0; y < size.height; y += _dash * 1.5) {
      final long = min(_dash, size.height - y);
      canvas
        ..drawRect(Rect.fromLTWH(0, y, width, long), paint)
        ..drawRect(Rect.fromLTWH(size.width - width, y, width, long), paint);
    }
  }

  @override
  bool shouldRepaint(_BrokenEdge old) => old.colour != colour;
}

class _PasteQuestion extends StatelessWidget {
  const _PasteQuestion({required this.text});

  final String text;

  /// The text as it goes to the shell, without what can't be seen.
  static final _unseen = RegExp(
    r'[\x00-\x08\x0b-\x1f\x7f-\x9f\u00ad\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]',
  );

  @override
  Widget build(BuildContext context) {
    final lines = text.split(_lineEnd);
    // An end after the last line starts no new one.
    final isEnded = lines.last.isEmpty;
    final count = lines.length - (isEnded ? 1 : 0);
    final palette = context.palette;
    return AlertDialog(
      title: Text(count == 1 ? 'Paste and run it?' : 'Paste $count lines?'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Flexible(
              child: Container(
                constraints: const BoxConstraints(maxHeight: 240),
                padding: const EdgeInsets.all(12),
                color: Color(0xff000000 | terminalNormal.$2),
                child: SingleChildScrollView(
                  child: Text(
                    lines
                        .take(200)
                        .map((line) => line.replaceAll(_unseen, '\ufffd'))
                        .join('\n'),
                    style: TextStyle(
                      fontFamily: Palette.codeFont,
                      fontSize: 14,
                      color: Color(0xff000000 | terminalNormal.$1),
                    ),
                  ),
                ),
              ),
            ),
            if (count > 200)
              Text(
                'These are the first 200 lines.',
                style: TextStyle(color: palette.warning),
              ),
            const Text('Each line can run as soon as it is pasted.'),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Paste'),
        ),
      ],
    );
  }
}

class _CloseQuestion extends StatelessWidget {
  const _CloseQuestion({required this.isShared});

  final bool isShared;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: const Text('Close the terminal?'),
      content: Text(
        'A program still runs in it and is ended.'
        '${isShared ? ' Sharing stops.' : ''}',
      ),
      actions: [
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep it'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: palette.leave,
            foregroundColor: palette.onLeave,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Close it'),
        ),
      ],
    );
  }
}

/// Everyone who can see our terminal, with a way to take them out.
class TerminalViewers extends StatelessWidget {
  const TerminalViewers({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final terminals = session.calls.watching.terminals;
    return ListenableBuilder(
      listenable: terminals,
      builder: (context, _) {
        final viewers = terminals.ownViewers;
        final palette = context.palette;
        return CallWindow(
          title: 'Who watches your terminal',
          close: 'Close',
          children: [
            if (viewers.isEmpty)
              const Text('Nobody watches now.', style: TextStyle(fontSize: 16))
            else
              ViewerRows(
                checks: session.codeChecks,
                viewers: viewers,
                action: (device, name) => _action(context, device, name),
              ),
            Text(
              'Everyone who can read it now is in this list. Your app checks that, not the '
              'server. Any of them can keep what they see.',
              style: TextStyle(fontSize: 14, height: 1.5, color: palette.muted),
            ),
          ],
        );
      },
    );
  }

  Widget _action(BuildContext context, ShareDevice device, String name) {
    final terminals = session.calls.watching.terminals;
    return terminals.isTakingOut(device.userId)
        ? Text('Taking out', style: TextStyle(color: context.palette.muted))
        : OutlinedButton(
            onPressed: () => unawaited(
              showCallWindow(
                context,
                TakeOutWindow(
                  device: device,
                  onTakeOut: terminals.takeOut,
                  from: 'your terminal',
                  sees: 'your terminal',
                ),
              ),
            ),
            child: Text(
              'Take out',
              semanticsLabel: 'Take $name out of your terminal',
            ),
          );
  }
}
