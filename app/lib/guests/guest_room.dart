import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../profiles/person_picture.dart';
import '../screens/call_bar.dart';
import '../screens/call_errors.dart';
import '../screens/call_places.dart';
import '../screens/who_is_here.dart';
import '../screens/more_below.dart';
import '../screens/page_header.dart';
import '../screens/parts.dart';
import '../screens/voice_view.dart';
import '../screens/watched_tiles.dart';
import '../screens/watching_view.dart';
import '../recording/recording_parts.dart';
import '../state/settings.dart';
import '../theme/backdrop.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../ui/phone_sheet.dart';
import '../terminal/terminals.dart';
import '../terminal/watched_terminal_view.dart';
import 'guest_layer.dart';
import 'guest_mark.dart';
import 'guest_session.dart';
import 'guest_visit.dart';
import 'models.dart';

/// The call as a guest has it, with nothing around it.
class GuestRoom extends StatefulWidget {
  const GuestRoom({
    super.key,
    required this.visit,
    required this.call,
    required this.settings,
    required this.isPhone,
  });

  final GuestVisit visit;
  final GuestCall call;
  final Settings settings;
  final bool isPhone;

  @override
  State<GuestRoom> createState() => _GuestRoomState();
}

class _GuestRoomState extends State<GuestRoom> {
  final _sheet = PhoneSheet();

  /// Whether what they watch is on screen, and not the call.
  bool _isWatching = false;

  /// The share that is large. Null for none of them.
  int? _watchedId;

  GuestVisit get _visit => widget.visit;
  GuestCall get _call => widget.call;
  GuestSession get _session => _call.session;
  Watching get _watching => _session.calls.watching;

  @override
  void initState() {
    super.initState();
    _watching.state.addListener(_onWatching);
    _watching.terminals.addListener(_onWatching);
  }

  @override
  void dispose() {
    _watching.state.removeListener(_onWatching);
    _watching.terminals.removeListener(_onWatching);
    _sheet.dispose();
    super.dispose();
  }

  void _onWatching() {
    if (!mounted) return;
    setState(() {
      if (_watching.state.value.watched.isEmpty && _terminal == null) {
        _isWatching = false;
      }
    });
  }

  void _watch(String channelId, String userId) {
    final open = _watching.state.value.watched
        .where(
          (one) =>
              one.channelId == channelId &&
              one.userId == userId &&
              one.phase != WatchPhase.ended,
        )
        .firstOrNull;
    if (open == null) {
      _terminalOf = null;
      _watching.watch(channelId, userId);
    } else {
      _enlarge(open);
    }
    setState(() => _isWatching = true);
  }

  /// Whose terminal is on screen in place of a share.
  (String, String)? _terminalOf;

  OpenTerminal? get _terminal => _watching.terminals.watched
      .where((one) => (one.channelId, one.userId) == _terminalOf)
      .firstOrNull;

  void _watchTerminal(String channelId, String userId) {
    _watching.terminals.watch(channelId, userId);
    setState(() {
      _terminalOf = (channelId, userId);
      _isWatching = true;
    });
  }

  void _enlarge(WatchedShare? share) {
    setState(() {
      _terminalOf = null;
      _watchedId = share?.id;
    });
    _watching.prefer(share);
  }

  void _openWatched() {
    _enlarge(null);
    setState(() => _isWatching = true);
  }

  void _openCall() => setState(() => _isWatching = false);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ProfileScope(
      session: _session,
      motion: widget.settings.pictureMotion,
      child: ListenableBuilder(
        listenable: Listenable.merge([_session, _visit, widget.settings]),
        builder: (context, _) => CallPlaces(
          session: _session,
          priority: _call.priority,
          recordings: _call.recordings,
          whispers: null,
          settings: widget.settings,
          sheet: _sheet,
          openCall: _openCall,
          openVerified: _openCall,
          sleepTimer: _call.sleepTimer,
          openRun: null,
          hotkeys: null,
          table: _call.table,
          watch: _watch,
          openWatched: _openWatched,
          watchTerminal: _watchTerminal,
          // All of these are for members.
          openStream: (_) {},
          openSummary: (_) {},
          openEvent: (_) {},
          openTable: () {},
          openSound: () {},
          child: widget.isPhone ? _phone(context) : _desktop(context, palette),
        ),
      ),
    );
  }

  Widget _bar({bool isTyping = false}) => CallBar(
    session: _session,
    settings: widget.settings,
    priority: _call.priority,
    recordings: _call.recordings,
    onOpen: _openCall,
    onWatch: _openWatched,
    isPhone: widget.isPhone,
    isCallOpen: !_isWatching,
    isTyping: isTyping,
    isLow: widget.isPhone && MediaQuery.sizeOf(context).height < 480,
    above: _visit.notice == null ? null : PassNote(visit: _visit),
  );

  Widget _desktop(BuildContext context, Palette palette) {
    final stay = _visit.stay!;
    final list = SizedBox(
      width: palette.listWidth,
      child: ColoredBox(
        color: palette.list,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'You are a guest',
                          style: palette.heading(18, colour: palette.listText),
                        ),
                      ),
                      GuestMark(GuestSign(host: stay.madeBy), isOnList: true),
                      for (final text in [
                        'On ${stay.serverName} until '
                            '${clockText(context, stay.expiresAt)}. You see '
                            'this call, and nothing else here.',
                        'If you leave, your pass is used up.',
                      ])
                        Text(
                          text,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.4,
                            color: palette.listMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            _bar(),
          ],
        ),
      ),
    );
    final main = Expanded(
      child: Column(
        children: [
          _notices(),
          Expanded(child: Backdrop(child: _main())),
        ],
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: palette.look.side == ListSide.left
          ? [list, main]
          : [main, list],
    );
  }

  Widget _phone(BuildContext context) => ListenableBuilder(
    listenable: _sheet,
    builder: (context, child) => PopScope(
      canPop: !_sheet.isOpen && !_isWatching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _sheet.isOpen ? _sheet.close() : _openCall();
      },
      child: child!,
    ),
    child: Column(
      children: [
        Expanded(
          child: PhoneSheetPlace(
            sheet: _sheet,
            child: Column(
              children: [
                _notices(),
                Expanded(child: Backdrop(child: _main())),
              ],
            ),
          ),
        ),
        _bar(isTyping: MediaQuery.viewInsetsOf(context).bottom > 0),
      ],
    ),
  );

  /// The call, or what they watch of it.
  Widget _main() {
    final watched = _watching.state.value.watched;
    if (_terminal case final terminal? when _isWatching) {
      return WatchedTerminalView(
        key: ObjectKey(terminal),
        session: _session,
        opened: terminal,
        onBack: _openCall,
      );
    }
    if (_isWatching && watched.isNotEmpty) {
      final share =
          watched.where((one) => one.id == _watchedId).firstOrNull ??
          watched.singleOrNull;
      return share == null
          ? WatchedTiles(
              session: _session,
              shares: watched,
              onLarge: _enlarge,
              onBack: _openCall,
            )
          : WatchingView(
              key: ValueKey(share.id),
              session: _session,
              settings: widget.settings,
              share: share,
              onSelected: _enlarge,
              onShowAll: () => _enlarge(null),
              onBack: _openCall,
            );
    }
    final stay = _visit.stay!;
    final channel = _session.voiceChannels.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(title: stay.channelName, detail: ''),
        // Large text would leave no room for the people.
        if (widget.isPhone && !hasLargeText(context)) _about(stay),
        Expanded(
          child: channel == null || _session.callChannel == null
              ? _outside(channel != null)
              : VoiceView(
                  session: _session,
                  channel: channel,
                  volumes: _call.volumes,
                  priority: _call.priority,
                  recordings: _call.recordings,
                  onShowCameras: _call.cameraChoices.show,
                  isPhone: widget.isPhone,
                ),
        ),
      ],
    );
  }

  /// What a phone says in place of the list on a wide screen.
  Widget _about(GuestStay stay) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Note(
      icon: guestIcon,
      title: 'You are a guest of ${stay.madeBy}',
      text:
          'until ${clockText(context, stay.expiresAt)}. You see this call, and '
          'nothing else on ${stay.serverName}. If you leave, your pass is used '
          'up.',
    ),
  );

  /// The pass is used, but the call did not begin or broke off.
  Widget _outside(bool isKnown) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 448),
        child: !isKnown || _session.callNotice == null
            ? const CallMessage(
                isError: false,
                title: 'Joining the call',
                text: 'Your microphone is off until you turn it on.',
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: Column(
                      spacing: 8,
                      children: [
                        const PageHeading('You are not in the call'),
                        Text(
                          '${_session.callNotice} Your pass still works.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            height: 1.5,
                            color: context.palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton(
                        onPressed: () => unawaited(_visit.leave()),
                        child: const Text('Leave'),
                      ),
                      FilledButton(
                        onPressed: () => unawaited(_session.enter()),
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    ),
  );

  Widget _notices() => ListenableBuilder(
    listenable: Listenable.merge([
      _session.liveStatus,
      _session.voice,
      _watching.state,
    ]),
    builder: (context, _) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.35,
      ),
      child: MoreBelow(
        background: context.palette.main,
        hasButton: true,
        builder: (scroll) => SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              // The first one, so that no other message can push it out of sight.
              RecordingNotes(
                recordings: _call.recordings,
                calls: _session.calls,
                onMute: () => _call.actions(context, widget.settings).mute,
                onLeave: () =>
                    unawaited(_call.actions(context, widget.settings).leave()),
              ),
              if (_session.voice.notice case final notice?)
                Padding(
                  padding: context.palette.notice,
                  child: Note(
                    text: notice,
                    action: OutlinedButton(
                      onPressed: _session.voice.dismissNotice,
                      child: const Text('OK'),
                    ),
                  ),
                ),
              // Beside the picture it says so in place of it.
              if (!_isWatching)
                for (final share in _watching.state.value.watched)
                  if (share.phase == WatchPhase.ended)
                    if (noteOf(share, isInCall: true) case final note?)
                      Padding(
                        padding: context.palette.notice,
                        child: Note(
                          icon: Icons.monitor,
                          text: note.title,
                          action: OutlinedButton(
                            onPressed: () => _watching.close(share),
                            child: const Text('Close'),
                          ),
                        ),
                      ),
              BlockedNotes(session: _session),
              TrustNote(checks: _session.codeChecks),
              if (widget.isPhone && hasLargeText(context)) _about(_visit.stay!),
              if (!_session.liveStatus.value.isConnected &&
                  _session.liveStatus.value.retryAt != null)
                Padding(
                  padding: context.palette.notice,
                  child: Note(
                    text:
                        'The connection is gone. Null9 tries again by itself. '
                        'Your pass ends at '
                        '${clockText(context, _visit.stay!.expiresAt)}.',
                    action: OutlinedButton(
                      onPressed: _session.tryNow,
                      child: const Text('Try now'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
