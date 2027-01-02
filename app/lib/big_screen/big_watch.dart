import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/encryption_status.dart';
import '../call/watching.dart';
import '../interfaces/interface_host.dart';
import '../interfaces/party.dart';
import '../recording/recording_parts.dart';
import '../screens/call_bar.dart';
import '../screens/watching_view.dart';
import '../state/call_volumes.dart';
import '../theme/palette.dart';
import 'big_screen.dart';
import 'big_shell.dart';
import 'big_side.dart';
import 'pads.dart';
import 'pick.dart';

/// Whether there is a picture to fill the screen with. Otherwise there is something to read
/// or to answer.
bool isPlaying(WatchedShare share) =>
    share.hasPicture &&
    !share.isResting &&
    (share.phase == WatchPhase.watching ||
        share.phase == WatchPhase.reconnecting);

/// Someone's screen, as large as there is room. Any press shows the controls.
class BigWatch extends StatefulWidget {
  const BigWatch({
    super.key,
    required this.host,
    required this.screen,
    required this.share,
    required this.onSay,
    required this.onClose,
    required this.onOther,
  });

  final InterfaceHost host;
  final BigScreen screen;
  final WatchedShare share;

  /// Null where the person may not write in the chat.
  final VoidCallback? onSay;
  final VoidCallback onClose;

  /// Goes to the share before or after this one.
  final void Function(int step) onOther;

  @override
  State<BigWatch> createState() => BigWatchState();
}

class BigWatchState extends State<BigWatch> {
  static const _shownFor = Duration(seconds: 5);
  static const _newsFor = Duration(seconds: 3);

  final _controls = FocusScopeNode(debugLabel: 'Controls of the stream');
  Timer? _hide;
  Timer? _forget;
  var _areShown = true;
  String? _news;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(BigWatch oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    if (old.share.id != widget.share.id) {
      tell(screenOf(widget.share));
      show();
    } else if (!isPlaying(old.share) && isPlaying(widget.share)) {
      show();
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _forget?.cancel();
    _controls.dispose();
    super.dispose();
  }

  void _wait() {
    _hide?.cancel();
    _hide = Timer(_shownFor, () {
      // Someone who listens to a screen reader can't see when they go.
      if (!mounted || MediaQuery.accessibleNavigationOf(context)) return;
      setState(() => _areShown = false);
    });
  }

  void show() {
    if (!mounted) return;
    _wait();
    if (!_areShown) setState(() => _areShown = true);
  }

  /// Says something above the picture for a moment.
  void tell(String news) {
    _forget?.cancel();
    _forget = Timer(_newsFor, () {
      if (mounted) setState(() => _news = null);
    });
    setState(() => _news = news);
  }

  /// The first press only shows the controls, and "back" hides them.
  bool takes(PadButton button) {
    final wereShown = _areShown;
    if (wereShown && button == PadButton.back) {
      _hide?.cancel();
      setState(() => _areShown = false);
      return true;
    }
    if (!wereShown && button == PadButton.back) return false;
    show();
    return !wereShown;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.host.session;
    final share = widget.share;
    if (!isPlaying(share)) {
      // The buttons in it have the size of the app's windows.
      final data = MediaQuery.of(context);
      return MediaQuery(
        data: data.copyWith(
          textScaler: LargerText(data.textScaler, BigShell.textScale),
        ),
        child: Column(
          children: [
            Expanded(
              child: WatchedPicture(session: session, share: share),
            ),
            if (share.phase != WatchPhase.ended)
              Careful(
                child: OutlinedButton(
                  onPressed: widget.onClose,
                  child: const Text('Stop watching'),
                ),
              ),
          ],
        ),
      );
    }
    return MouseRegion(
      onHover: (_) => show(),
      child: Listener(
        onPointerDown: (_) => show(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            WatchedPicture(session: session, share: share),
            ListenableBuilder(
              listenable: Listenable.merge([
                partyNews(widget.host),
                session.voice,
                session.talking,
                session.calls.streaming.state,
                session.calls.viewerVoice.state,
              ]),
              builder: (context, _) => Stack(
                fit: StackFit.expand,
                children: [
                  _signs(context),
                  Offstage(offstage: !_areShown, child: _bar(context)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// What must never go out of sight, whatever the picture shows.
  Widget _signs(BuildContext context) {
    final palette = context.palette;
    final host = widget.host;
    final session = host.session;
    final state = session.calls.state.value;
    final isInCall = session.callChannel != null;
    final status = EncryptionStatus.of(state);
    final isWrong =
        isInCall &&
        const {
          EncryptionStep.failing,
          EncryptionStep.reconnecting,
          EncryptionStep.testKey,
        }.contains(status.step);
    final microphone = MicrophoneSign(voice: session.voice, state: state);
    final isHeard =
        (state.isMicrophoneOpen || (state.aside?.isOpen ?? false)) &&
        !state.isMuted;
    final talking = [
      for (final one in partyOf(host))
        if (one.isTalking && !one.person.isMe) one.person.name,
    ];
    final recorders = [
      if (host.recordings.own != null) 'You',
      ...host.recordings.names,
    ];
    return Positioned.fill(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BigShell.edge,
          vertical: BigShell.top,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 24,
          children: [
            Expanded(
              child: Wrap(
                spacing: 14,
                runSpacing: 12,
                children: [
                  if (_areShown) ...[
                    _Sign(Icons.monitor, screenOf(widget.share)),
                    _Sign(Icons.lock_outline, watchStatus(widget.share)),
                    if (widget.share.viewers.isNotEmpty)
                      _Sign(
                        Icons.group_outlined,
                        '${widget.share.viewers.length}',
                        label: '${widget.share.viewers.length} watching',
                      ),
                  ],
                  if (_news case final news?)
                    Semantics(
                      liveRegion: true,
                      child: _Sign(Icons.info_outline, news),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 14,
                runSpacing: 12,
                children: [
                  if (talking.isNotEmpty)
                    _Sign(
                      Icons.graphic_eq,
                      namesInWords(talking),
                      colour: palette.listAccent,
                      label: '${namesInWords(talking)} talking',
                    ),
                  if (isWrong)
                    _Sign(
                      Icons.warning_amber_rounded,
                      status.words,
                      colour: palette.listDanger,
                    ),
                  if (isInCall && session.codeChecks.hasWarning)
                    _Sign(
                      Icons.warning_amber_rounded,
                      'Check who is here',
                      colour: palette.listDanger,
                    ),
                  if (recorders.isNotEmpty)
                    _Sign(
                      recordingIcon,
                      recorders.length == 1 && recorders.first != 'You'
                          ? '${recorders.single} records'
                          : '${namesInWords(recorders)} record',
                    ),
                  if (session.calls.streaming.state.value.isOn)
                    const _Sign(Icons.podcasts, 'You are streaming'),
                  if (session.calls.viewerVoice.state.value.isOn)
                    const _Sign(Icons.mic, 'Viewers can hear you'),
                  if (isInCall)
                    _Sign(
                      isHeard ? Icons.mic : Icons.mic_off_outlined,
                      _areShown ? microphone.words : null,
                      label: microphone.words,
                      colour: isHeard ? palette.listAccent : null,
                    ),
                  if (isInCall && state.isDeafened)
                    _Sign(
                      Icons.headset_off_outlined,
                      _areShown ? 'You are deafened' : null,
                      label: 'You are deafened',
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bar(BuildContext context) {
    final palette = context.palette;
    final host = widget.host;
    final channel = host.session.callChannel;
    final share = widget.share;
    final all = host.session.calls.watching.state.value.watched;
    final volume = share.volume;
    Widget small(
      IconData icon,
      String text,
      VoidCallback onSelect, {
      bool isFirst = false,
    }) => Pick(
      label: text,
      hint: text,
      minHeight: 64,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      colour: palette.selection,
      ink: palette.listText,
      isFirst: isFirst,
      onSelect: onSelect,
      child: _label(icon, text),
    );
    void change(int way) => host.session.calls.watching.setVolume(
      share,
      (((volume + way * 0.05) * 20).round() / 20).clamp(0, CallVolumes.loudest),
    );
    final hasOthers = all.length > 1;
    return Align(
      alignment: Alignment.bottomCenter,
      child: ColoredBox(
        color: palette.list,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            BigShell.edge,
            22,
            BigShell.edge,
            BigShell.top,
          ),
          child: FocusScope(
            node: _controls,
            autofocus: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                if (hasOthers)
                  Pick(
                    label: 'Which screen',
                    value:
                        '${screenOf(share)}, '
                        '${all.indexWhere((one) => one.id == share.id) + 1} of '
                        '${all.length}',
                    minHeight: 60,
                    colour: palette.selection,
                    ink: palette.listText,
                    onTurn: widget.onOther,
                    child: _label(
                      Icons.unfold_more,
                      '${screenOf(share)}, '
                      '${all.indexWhere((one) => one.id == share.id) + 1} of '
                      '${all.length}',
                      turns: 1,
                    ),
                  ),
                // Large text needs more than one line.
                Wrap(
                  spacing: 14,
                  runSpacing: 14,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Wrap(
                      spacing: 14,
                      runSpacing: 14,
                      children: [
                        if (share.hasSound)
                          Pick(
                            label: 'Volume of ${screenOf(share)}',
                            value: '${(volume * 100).round()}%',
                            minHeight: 64,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 8,
                            ),
                            colour: palette.selection,
                            ink: palette.listText,
                            isFirst: true,
                            isUpright: true,
                            onTurn: change,
                            child: _label(
                              volume == 0
                                  ? Icons.volume_off_outlined
                                  : Icons.volume_up_outlined,
                              'Volume ${(volume * 100).round()}%',
                            ),
                          ),
                        if (widget.onSay case final onSay?)
                          small(Icons.chat_bubble_outline, 'Say', onSay),
                        small(
                          Icons.chevron_left,
                          'Close',
                          widget.onClose,
                          isFirst: !share.hasSound,
                        ),
                      ],
                    ),
                    if (channel != null)
                      Wrap(
                        spacing: 14,
                        runSpacing: 14,
                        children: [
                          for (final one in bigControls(
                            host,
                            widget.screen,
                            channel,
                          ))
                            BigControl(
                              control: one,
                              screen: widget.screen,
                              isShort: true,
                            ),
                        ],
                      ),
                  ],
                ),
                SizedBox(
                  height: 34,
                  child: BottomLine(screen: widget.screen, back: 'Hide this'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(IconData icon, String text, {int turns = 0}) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      RotatedBox(quarterTurns: turns, child: Icon(icon)),
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    ],
  );
}

/// A few words on the picture that can be read on any of them.
class _Sign extends StatelessWidget {
  const _Sign(this.icon, this.text, {this.colour, this.label});

  final IconData icon;
  final String? text;
  final String? label;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = colour ?? palette.listText;
    return Semantics(
      label: label ?? text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: palette.list,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            Icon(icon, size: 26, color: ink),
            if (text case final text?)
              Flexible(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: ink,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
