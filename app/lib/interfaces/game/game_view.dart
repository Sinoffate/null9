import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../call/call_service.dart';
import '../../quick_switcher/call_spots.dart';
import '../../screens/caller_menu.dart';
import '../../screens/call_bar.dart' show callControls;
import '../../permissions/ranks.dart';
import '../../incidents/broken_now.dart' show brokenHeading;
import '../../screens/channel_list.dart' show channelSections;
import '../../soundboard/board_sound.dart';
import '../../soundboard/soundboard.dart';
import '../../soundboard/soundboard_scope.dart';
import '../../theme/reading.dart';
import '../interface_host.dart';
import '../scene_beat.dart';
import '../scene_fonts.dart';
import '../scene_theme.dart';
import 'game_colours.dart';
import 'game_parts.dart';
import 'game_party.dart';
import 'game_scroll.dart';
import 'pixel_art.dart';
import 'scenery.dart';

/// What the window in the middle has.
enum _Spot {
  /// Only on a phone. Elsewhere the party has a window of its own.
  party('Your party'),
  read('Read which channel?'),
  travel('Travel to which room?'),
  items('Use which sound?'),
  volume('How loud is each friend, for you?'),
  more('Go where?'),
  chat('');

  const _Spot(this.question);

  final String question;
}

/// The whole app as an old role-playing game. The people in the call are the party, and
/// unread messages are a monster that only reading makes weaker.
///
/// Every line that it says follows from what the app did, and never comes before that.
class GameView extends StatefulWidget {
  const GameView({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then channels open as pages in its place, and the app shows the call below it.
  final bool isPhone;

  @override
  State<GameView> createState() => _GameViewState();
}

/// How a call stands, apart from who talks in it.
typedef _Standing = ({
  CallPhase phase,
  String? channelId,
  bool isMuted,
  bool isDeafened,
  bool maySpeak,
  bool isSharing,
});

/// What stays while a page is open in place of the game.
typedef _Memory = ({_Spot spot, String? serverId, int unread, int strength});

class _GameViewState extends State<GameView> {
  late _Spot _spot = widget.isPhone ? _Spot.party : _Spot.read;

  /// Keeps the chat as it is while the windows move around it.
  final _middleKey = GlobalKey();

  /// The last thing that happened, for as long as nothing else did.
  String _line = '';
  late _Standing _standing = _standingNow;
  late int _unread = _unreadNow;

  /// Whose messages [_unread] counts.
  late String? _serverId = _host.session.serverId;

  /// The most that was unread since everything was read the last time.
  late int _strength = _unread;

  InterfaceHost get _host => widget.host;

  List<Channel> get _texts => [
    for (final channel in _host.session.server?.channels ?? const <Channel>[])
      if (channel.kind == ChannelKind.text) channel,
  ];
  int get _unreadNow =>
      _texts.fold(0, (total, channel) => total + channel.unread);

  _Standing get _standingNow {
    final state = _host.session.callState.value;
    return (
      phase: state.phase,
      channelId: _host.session.callChannel?.id,
      isMuted: state.isMuted,
      isDeafened: state.isDeafened,
      maySpeak: _host.call.maySpeak,
      isSharing: _host.call.isSharing,
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(SceneFont.pixelifySans.load());
    _host.session.callState.addListener(_onCall);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page of the normal view was in between, and the person comes back to their chat.
    final before = PageStorage.maybeOf(context)
        ?.readState(context, identifier: _Spot);
    if (before == _Spot.chat) _spot = _Spot.chat;
    if (widget.isPhone && !_isBack) {
      _isBack = true;
      _comeBack();
    }
  }

  bool _isBack = false;

  /// On a phone every open channel is a page in between. The monster has to remember how
  /// strong it was, or reading would never do anything to it.
  void _comeBack() {
    final storage = PageStorage.maybeOf(context);
    if (storage?.readState(context, identifier: _Memory)
        case final _Memory before) {
      _spot = before.spot;
      _serverId = before.serverId;
      _unread = before.unread;
      _strength = before.strength;
      _count();
    }
    _remember();
  }

  void _remember() {
    if (!widget.isPhone) return;
    PageStorage.maybeOf(context)?.writeState(context, (
      spot: _spot,
      serverId: _serverId,
      unread: _unread,
      strength: _strength,
    ), identifier: _Memory);
  }

  @override
  void didUpdateWidget(GameView old) {
    super.didUpdateWidget(old);
    final before = old.host.session, now = _host.session;
    if (before.calls.state != now.calls.state) {
      before.calls.state.removeListener(_onCall);
      now.calls.state.addListener(_onCall);
    }
    // Muted by a moderator, for one, comes with the session.
    _onCall();
    _count();
    _remember();
  }

  @override
  void dispose() {
    _host.session.callState.removeListener(_onCall);
    super.dispose();
  }

  void _count() {
    final unread = _unreadNow;
    final serverId = _host.session.serverId;
    if (serverId != _serverId) {
      // The other server has a monster of its own, and nothing was read by going there.
      _serverId = serverId;
      _unread = _strength = unread;
      _line = '';
      return;
    }
    final fall = _unread - unread;
    _unread = unread;
    if (unread == 0) {
      _strength = 0;
    } else {
      _strength = max(_strength, unread);
    }
    if (fall > 0) {
      _line =
          'The Backlog takes $fall damage.${unread == 0 ? ' It is defeated!' : ''}';
    }
  }

  /// Nothing may stand there that is no longer true.
  void _onCall() {
    final before = _standing, now = _standingNow;
    if (before == now) return;
    setState(() {
      _standing = now;
      _line = _news(before, now);
    });
  }

  String _news(_Standing before, _Standing now) {
    if (now.phase == CallPhase.idle) {
      return before.phase == CallPhase.inCall ||
              before.phase == CallPhase.reconnecting
          ? 'You left the party.'
          : '';
    }
    if (now.phase != CallPhase.inCall) return '';
    if (before.phase != CallPhase.inCall || before.channelId != now.channelId) {
      final room = _host.session.callChannel?.name;
      return room == null ? '' : 'You reach $room.';
    }
    if (before.maySpeak != now.maySpeak) return '';
    if (before.isDeafened != now.isDeafened) {
      return now.isDeafened
          ? 'You put wax in your ears. You are deafened and muted.'
          : 'You take the wax out. You hear the party again.';
    }
    if (before.isMuted != now.isMuted) {
      return now.isMuted
          ? 'You bite your tongue. You are muted.'
          : 'You are no longer muted.';
    }
    if (before.isSharing != now.isSharing) {
      return now.isSharing
          ? 'You hold up a crystal ball. The party can see your screen.'
          : 'The crystal ball goes dark. You no longer share.';
    }
    return _line;
  }

  void _say(String line) => setState(() => _line = line);

  void _go(_Spot spot) {
    setState(() {
      _spot = spot;
      _line = '';
    });
    if (widget.isPhone) return _remember();
    PageStorage.maybeOf(context)?.writeState(context, spot, identifier: _Spot);
  }

  void _read(Channel channel) {
    if (!widget.isPhone) _go(_Spot.chat);
    _host.open(channel);
  }

  Future<void> _travel(Channel channel) async {
    if (await _host.enter(channel) && mounted) {
      if (widget.isPhone) _go(_Spot.party);
      _say('You set out for ${channel.name}.');
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: SceneTheme.themeIn(context, GameColours.palette),
    child: Builder(
      builder: (context) => ColoredBox(
        color: GameColours.night,
        child: LayoutBuilder(builder: widget.isPhone ? _small : _layout),
      ),
    ),
  );

  /// One window below the other: the monster and the party on the meadow, what is open, and
  /// the menu close to the thumb.
  Widget _small(BuildContext context, BoxConstraints box) {
    const gap = 6.0;
    final text = ReadingScope.room(context);
    final isWide = box.maxWidth >= 640 * text && box.maxWidth > box.maxHeight;
    final across = isWide || box.maxWidth >= 340 * text
        ? 3
        : box.maxWidth >= 230 * text
        ? 2
        : 1;
    final foe = _foe();
    final menu = GameWindow(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: _Grid(_spotOptions(), across: across),
    );
    // The menu has to be in reach. With a warning about the call, or large text, first the
    // meadow goes for it, then the window about the monster, and in the end all of it scrolls.
    final menuHeight = 34 + (6 / across).ceil() * max(48.0, 28 * text);
    final foeHeight = 44 + 34 * text;
    final double least = isWide
        ? 150 * text
        : menuHeight + 130 * text + 2 * gap;
    final hasFoe =
        box.maxHeight >=
        (isWide ? foeHeight + menuHeight + 3 * gap : least + foeHeight + gap);
    final forScene =
        box.maxHeight - least - foeHeight - 2 * gap - (isWide ? 60 : 80) * text;
    final hasScene = hasFoe && forScene >= 120;
    final height = max(box.maxHeight, least);
    final middle = GameWindow(
      key: _middleKey,
      child: _middle(
        context,
        // Otherwise the words stand in the sky, or make room for the party.
        hasLine: !hasScene && height - menuHeight >= 280 * text,
      ),
    );
    final Widget windows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        if (hasScene) ...[
          foe,
          SizedBox(
            height: min(forScene, box.maxHeight * 0.27),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _scene(),
                if (_line.isNotEmpty)
                  Align(
                    alignment: Alignment.topCenter,
                    child: IgnorePointer(child: _sign()),
                  ),
              ],
            ),
          ),
        ],
        if (isWide)
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: gap,
              children: [
                Expanded(
                  child: SizedBox(height: double.infinity, child: middle),
                ),
                SizedBox(
                  width: 340 * text,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: gap,
                      children: [if (hasFoe && !hasScene) foe, menu],
                    ),
                  ),
                ),
              ],
            ),
          )
        else ...[
          if (hasFoe && !hasScene) foe,
          Expanded(child: middle),
          menu,
        ],
      ],
    );
    return SingleChildScrollView(
      physics: height > box.maxHeight
          ? null
          : const NeverScrollableScrollPhysics(),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            const Positioned.fill(child: Scenery(horizon: 0.3)),
            Center(
              child: SizedBox(
                width: min(box.maxWidth, 900),
                child: Padding(
                  padding: const EdgeInsets.all(gap),
                  child: windows,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _foe() => _FoeWindow(
    unread: _unread,
    strength: _strength,
    threads: _host.session.server?.unreadThreads ?? 0,
  );

  Widget _scene() => SceneBeatOf(
    host: _host,
    builder: (beat) => _Scene(
      host: _host,
      isWon: _unread == 0,
      beat: beat,
      isPhone: widget.isPhone,
    ),
  );

  Widget _layout(BuildContext context, BoxConstraints box) {
    const gap = 12.0;
    final text = ReadingScope.room(context);
    // On a very wide screen, windows further apart would only be harder to use.
    final width = min<double>(box.maxWidth, 1800), height = box.maxHeight;
    final isReading = _spot == _Spot.chat;
    // Warnings above can take half of a small window. The call and its buttons come first
    // then, and the scene goes.
    final isShort = height < 500 * (1 + max(0, text - 1) / 2);
    final left = min<double>(width * 0.36, 320.0 * max(1.0, text));
    final right = min<double>(width * 0.28, 340.0 * max(1.0, text));
    final bottom = min<double>(height * 0.5, 290.0 * max(1.0, text));
    final party = PartyWindow(host: _host);
    final foe = _foe();
    final middle = GameWindow(key: _middleKey, child: _middle(context));
    // More than one row needs a higher meadow.
    final isCrowd =
        _host.session.callChannel != null &&
        _host.session.callersInCall.length > 6;
    final scene = _scene();
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: isReading ? height : height - bottom + 40,
          // Everyone stands on the meadow, also beside an open channel.
          child: Scenery(
            horizon: isReading
                ? 0.2
                : isCrowd
                ? 0.36
                : 0.57,
          ),
        ),
        Center(
          child: SizedBox(
            width: width,
            child: Padding(
              padding: const EdgeInsets.all(gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: gap,
                children: [
                  SizedBox(
                    width: left,
                    child: isShort
                        ? _menu()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: gap,
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: _status(),
                                ),
                              ),
                              SizedBox(height: bottom, child: _menu()),
                            ],
                          ),
                  ),
                  if (isShort) ...[
                    Expanded(child: middle),
                    SizedBox(
                      width: left,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: gap,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: height * 0.7,
                            ),
                            child: _status(),
                          ),
                          Expanded(child: party),
                        ],
                      ),
                    ),
                  ] else if (isReading) ...[
                    Expanded(child: middle),
                    SizedBox(
                      width: right,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: gap,
                        children: [
                          foe,
                          Expanded(child: scene),
                          SizedBox(height: bottom, child: party),
                        ],
                      ),
                    ),
                  ] else
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: gap,
                        children: [
                          Align(
                            alignment: Alignment.topRight,
                            child: SizedBox(width: right, child: foe),
                          ),
                          Expanded(child: scene),
                          SizedBox(
                            height: bottom,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: gap,
                              children: [
                                Expanded(child: middle),
                                SizedBox(width: right, child: party),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Where they are, with everything that the normal view says about the call.
  Widget _status() => GameWindow(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_host.session.callChannel == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Open road', style: gameText(size: 33)),
                  Text(
                    'You are not in a call.',
                    style: gameText(color: GameColours.muted),
                  ),
                ],
              ),
            ),
          _host.callBar(hasButtons: false),
          const SizedBox(height: 4),
        ],
      ),
    ),
  );

  Widget _menu() => GameWindow(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: ListenableBuilder(
      listenable: _host.session.callState,
      builder: (context, _) => FocusTraversalGroup(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(child: _Grid(_spotOptions())),
            ),
            // Always there, however large the text is.
            Container(
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              color: GameColours.innerFrame,
            ),
            CallSpot(child: _Grid(_callOptions())),
          ],
        ),
      ),
    ),
  );

  List<Widget> _spotOptions() => [
    // On a phone, the menu of each person there has their volume.
    if (widget.isPhone) _spotOption('Party', _Spot.party),
    _spotOption('Read', _Spot.read, isFirst: !widget.isPhone),
    _spotOption('Travel', _Spot.travel),
    _spotOption('Items', _Spot.items, spoken: 'Items, your sounds'),
    if (!widget.isPhone) _spotOption('Volume', _Spot.volume),
    GameOption('People', onPressed: () => _host.openPage(InterfacePage.people)),
    // The panel about the call has a "More" of its own right below it.
    _spotOption(widget.isPhone ? 'Pages' : 'More', _Spot.more),
  ];

  Widget _spotOption(
    String text,
    _Spot spot, {
    String? spoken,
    bool isFirst = false,
  }) => GameOption(
    text,
    spoken: spoken,
    isOpen: _spot == spot || spot == _Spot.read && _spot == _Spot.chat,
    takesFocus: isFirst && _spot != _Spot.chat,
    onPressed: () => _go(spot),
  );

  /// The usual four. Outside a call they stand there too, dim, so that the menu keeps its
  /// shape.
  List<Widget> _callOptions() {
    final session = _host.session;
    final channel = session.callChannel;
    if (channel == null) {
      return const [
        GameOption('Mute', onPressed: null),
        GameOption('Deafen', onPressed: null),
        GameOption('Share', onPressed: null),
        GameOption(
          'Run',
          spoken: 'Leave call',
          colour: GameColours.danger,
          onPressed: null,
        ),
      ];
    }
    return [
      for (final one in callControls(_host.call, session, channel))
        GameOption(
          one.isLeave && one.text == 'Leave' ? 'Run' : one.text,
          spoken: one.label,
          colour: one.isLeave ? GameColours.danger : GameColours.text,
          onPressed: one.onTap,
        ),
    ];
  }

  /// The last thing that happened, in front of the sky.
  Widget _sign() => Semantics(
    liveRegion: true,
    child: ColoredBox(
      color: GameColours.night,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          _line,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: gameText(),
        ),
      ),
    ),
  );

  Widget _middle(BuildContext context, {bool hasLine = true}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_spot != _Spot.chat && _spot != _Spot.party)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
          child: Semantics(
            header: true,
            child: Text(
              _spot.question,
              style: gameText(color: GameColours.gold),
            ),
          ),
        ),
      Expanded(
        child: switch (_spot) {
          _Spot.party => PartyList(host: _host, isPhone: true),
          _Spot.chat => _chat(),
          _Spot.read => _list(_readOptions(), _noTexts),
          _Spot.travel => ListenableBuilder(
            listenable: Listenable.merge([
              _host.session.callState,
              _host.recordings,
            ]),
            builder: (_, _) => _list(_travelOptions(), _noRooms),
          ),
          _Spot.items => _items(context),
          _Spot.volume => ListenableBuilder(
            listenable: _host.session.callState,
            builder: (_, _) => _volumes(),
          ),
          _Spot.more => _list([(null, _moreOptions())], ''),
        },
      ),
      if (hasLine && _line.isNotEmpty)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Text(_line, style: gameText()),
          ),
        ),
    ],
  );

  static const _noTexts = 'There is no text channel here that you can see.';
  static const _noRooms = 'There is no voice channel here that you can see.';

  Widget _chat() => switch (_host.textChannel) {
    final channel? => _host.channelPart(
      channel,
      onClose: () => _go(_Spot.read),
    ),
    null => _list(const [], _noTexts),
  };

  /// Options below a line about what they have in common, if there is one.
  Widget _list(List<(String?, List<Widget>)> parts, String none) {
    if (parts.every((part) => part.$2.isEmpty)) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(none, style: gameText(color: GameColours.muted)),
      );
    }
    final names = [
      for (final (_, options) in parts)
        for (final one in options)
          if (one is GameOption && one.isName) one.text,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final across = _Grid.columns(context, box.maxWidth, names);
        return GameScroll(
          key: ValueKey(_spot),
          padding: const EdgeInsets.only(bottom: 4),
          children: [
            for (final (heading, options) in parts)
              for (var n = 0; n < options.length; n += across)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // With the first row, so that it never stands alone at the end.
                    if (heading != null && n == 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                        child: Text(
                          heading,
                          style: nameText(size: 15, color: GameColours.muted),
                        ),
                      ),
                    Row(
                      children: [
                        for (var m = n; m < n + across; m++)
                          Expanded(
                            child: m < options.length
                                ? options[m]
                                : const SizedBox.shrink(),
                          ),
                      ],
                    ),
                  ],
                ),
          ],
        );
      },
    );
  }

  /// In the order of the normal list, by group.
  List<(String?, List<Widget>)> _byGroup(
    bool Function(Channel channel) isHere,
    Widget Function(Channel channel) option,
  ) => [
    if (_host.session.server case final server?)
      for (final section in channelSections(_host.session, server))
        (
          switch (section.group) {
            final group? => _host.session.pathOf(group),
            null when section.title == brokenHeading => brokenHeading,
            null => null,
          },
          [
            for (final channel in section.channels)
              if (isHere(channel)) option(channel),
          ],
        ),
  ];

  List<(String?, List<Widget>)> _readOptions() {
    Widget option(Channel channel) => GameOption.named(
      channel.name,
      note: [
        if (channel.unread > 0) '${channel.unread} new',
        if (channel.mentions > 0) '${channel.mentions} for you',
      ].join(', '),
      onPressed: () => _read(channel),
    );
    final all = _texts;
    return [
      (
        'Unread',
        [
          for (final channel in all)
            if (channel.unread > 0) option(channel),
        ],
      ),
      ..._byGroup(
        (channel) => channel.kind == ChannelKind.text && channel.unread == 0,
        option,
      ),
    ];
  }

  List<(String?, List<Widget>)> _travelOptions() {
    final session = _host.session;
    return _byGroup((channel) => channel.kind == ChannelKind.voice, (channel) {
      final callers = session.callers(channel.id);
      final isHere = channel.id == session.callChannel?.id;
      final isRecorded =
          callers.values.any((caller) => caller.isRecording) ||
          isHere && _host.recordings.isRecorded;
      return GameOption.named(
        channel.name,
        note: [
          if (session.isJoining(channel)) 'joining' else if (isHere) 'here',
          if (callers.isNotEmpty)
            '${callers.length} inside'
          else if (!isHere)
            'empty',
        ].join(', '),
        sign: isRecorded ? 'being recorded' : null,
        onPressed: () => unawaited(_travel(channel)),
      );
    });
  }

  List<Widget> _moreOptions() {
    final threads = _host.session.server?.unreadThreads ?? 0;
    return [
      for (final (text, note, page) in [
        ('Search', '', InterfacePage.search),
        (
          'Threads',
          threads > 0 ? '$threads unread' : '',
          InterfacePage.threads,
        ),
        ('Streams', '', InterfacePage.streams),
        if (_host.session.hasEventsPage) ('Events', '', InterfacePage.events),
        if (_host.session.gamesPage case final title?)
          (title, '', InterfacePage.games),
        if (_host.session.seerrAddress != null)
          ('Requests on Plex', '', InterfacePage.requests),
        ('Server settings', '', InterfacePage.serverSettings),
        ('Settings', '', InterfacePage.settings),
      ])
        GameOption(text, note: note, onPressed: () => _host.openPage(page)),
    ];
  }

  Widget _items(BuildContext context) {
    final board = SoundboardScope.of(context);
    if (board == null) {
      return _list(const [], 'Null9 can play no sounds on this device.');
    }
    return ListenableBuilder(
      listenable: Listenable.merge([board, _host.session.callState]),
      builder: (_, _) => _bag(board),
    );
  }

  Widget _bag(Soundboard board) {
    final session = _host.session;
    final channel = session.callChannel;
    final play = _host.call.playOn(board);
    final whyNot = play != null
        ? null
        : channel == null
        ? 'You are not in a call, so nobody would hear a sound.'
        : _host.call.maySpeak
        ? 'You can play sounds once the call is connected.'
        : session.muteReason(channel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (whyNot != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(whyNot, style: gameText(color: GameColours.muted)),
          ),
        Expanded(
          child: _list([
            (
              null,
              [
                for (final sound in board.sounds)
                  GameOption.named(
                    sound.name,
                    note: board.playing?.id == sound.id
                        ? 'playing, press to stop'
                        : '',
                    onPressed: play == null
                        ? null
                        : () => unawaited(_use(board, sound, play)),
                  ),
                if (channel != null && _host.toggleSoundboard != null)
                  GameOption(
                    'Soundboard',
                    note: board.sounds.isEmpty ? 'your bag is empty' : '',
                    onPressed: _host.toggleSoundboard,
                  )
                else if (board.sounds.isEmpty)
                  GameOption(
                    'Settings',
                    note: 'your bag is empty',
                    onPressed: () => _host.openPage(InterfacePage.settings),
                  ),
              ],
            ),
          ], ''),
        ),
      ],
    );
  }

  Future<void> _use(
    Soundboard board,
    BoardSound sound,
    Future<void> Function(BoardSound sound) play,
  ) async {
    await play(sound);
    if (mounted && board.playing?.id == sound.id) {
      _say('You use ${sound.name}. The party hears it.');
    }
  }

  Widget _volumes() {
    final session = _host.session;
    final others = {
      for (final person in session.callState.value.people)
        if (!person.isMe) person.userId,
    };
    if (others.isEmpty) {
      return _list(const [], 'Nobody travels with you.');
    }
    final all = [
      for (final id in others)
        Column(
          key: ValueKey(id),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 0, 0),
              child: ExcludeSemantics(
                child: Text(
                  session.nameOf(id, serverId: session.callServerId),
                  style: nameText(),
                ),
              ),
            ),
            PersonVolume(
              volumes: _host.volumes,
              userId: id,
              name: session.nameOf(id, serverId: session.callServerId),
            ),
          ],
        ),
    ];
    return LayoutBuilder(
      builder: (_, box) {
        final across = max(1, (box.maxWidth - 24) ~/ 280);
        return GameScroll(
          padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
          children: [
            for (var n = 0; n < all.length; n += across)
              Row(spacing: 24, children: [...all.skip(n).take(across)]),
          ],
        );
      },
    );
  }
}

/// Two beside each other where there is room.
class _Grid extends StatelessWidget {
  const _Grid(this.options, {this.across});

  final List<Widget> options;

  /// Null for as many as fit.
  final int? across;

  /// How many fit beside each other in [width] without cutting one of [names].
  static int columns(BuildContext context, double width, List<String> names) {
    final scaler = MediaQuery.textScalerOf(context);
    var least = 138 * scaler.scale(1);
    if (names.isNotEmpty) {
      // Counting letters finds the widest one, or one close to it.
      final longest = names.reduce((a, b) => a.length >= b.length ? a : b);
      final painter = TextPainter(
        text: TextSpan(
          text: longest,
          style: ReadingScope.spaced(context, nameText()),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      least = max(least, painter.width * 1.1 + 44);
      painter.dispose();
    }
    return (width ~/ least).clamp(1, width > 900 * scaler.scale(1) ? 3 : 2);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final across = this.across ?? columns(context, box.maxWidth, const []);
      return Wrap(
        children: [
          for (final option in options)
            SizedBox(width: box.maxWidth / across, child: option),
        ],
      );
    },
  );
}

/// How much there is to read.
class _FoeWindow extends StatelessWidget {
  const _FoeWindow({
    required this.unread,
    required this.strength,
    required this.threads,
  });

  final int unread;
  final int strength;
  final int threads;

  @override
  Widget build(BuildContext context) => GameWindow(
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
    child: MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            children: [
              Text(
                unread > 0
                    ? 'The Backlog'
                    : threads > 0
                    ? 'Channels read'
                    : 'All read',
                style: gameText(),
              ),
              Text(
                unread > 0
                    ? '$unread unread'
                    : threads > 0
                    ? '$threads in threads'
                    : 'Victory',
                style: gameText(color: GameColours.muted),
              ),
            ],
          ),
          GameBar(
            strength == 0 ? 0 : unread / strength,
            colour: GameColours.foeBar,
          ),
        ],
      ),
    ),
  );
}

/// Moves the scene only while someone talks in a call with others in it.
class SceneBeatOf extends StatelessWidget {
  const SceneBeatOf({super.key, required this.host, required this.builder});

  final InterfaceHost host;
  final Widget Function(ValueNotifier<int> beat) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: host.session.callState,
    builder: (context, state, _) => SceneBeat(
      isMoving:
          state.phase == CallPhase.inCall &&
          state.people.any((person) => !person.isMe) &&
          state.people.any((person) => person.isTalking),
      every: const Duration(milliseconds: 850),
      builder: (_, beat) => builder(beat),
    ),
  );
}

/// The monster, or the chest it leaves behind, and the party that stands against it.
class _Scene extends StatelessWidget {
  const _Scene({
    required this.host,
    required this.isWon,
    required this.beat,
    required this.isPhone,
  });

  final InterfaceHost host;
  final bool isWon;
  final ValueNotifier<int> beat;
  final bool isPhone;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final isTall = !isPhone && box.maxWidth < 420;
      // In a crowd the monster makes room.
      final crowd = host.session.callChannel == null
          ? 0
          : host.session.callState.value.people.length;
      final share = crowd > 4 && box.maxWidth < 900 ? 0.22 : 0.32;
      const art = PixelArt.backlog;
      final most = isTall
          ? Size(box.maxWidth, box.maxHeight * 0.36)
          : Size(box.maxWidth * share, box.maxHeight);
      // Whole steps keep the squares sharp.
      final dot = min(
        15 * PartyFigures.scaleFor(box.maxHeight),
        min(most.width / (art.width + 1), most.height / art.height),
      ).floorToDouble();
      final foe = Align(
        alignment: isTall ? Alignment.center : const Alignment(0, 0.8),
        child: dot < 2
            ? null
            : isWon
            ? PixelPicture(PixelArt.chest, dot: dot)
            : ValueListenableBuilder(
                valueListenable: beat,
                builder: (_, count, child) => Transform.translate(
                  offset: Offset(count.isOdd ? dot / 3 : 0, 0),
                  child: child,
                ),
                child: PixelPicture(art, dot: dot),
              ),
      );
      final party = PartyFigures(host: host, beat: beat, isPhone: isPhone);
      return isTall
          ? Column(
              children: [
                SizedBox(height: most.height, child: foe),
                Expanded(child: party),
              ],
            )
          : Row(
              children: [
                SizedBox(width: most.width, child: foe),
                Expanded(child: party),
              ],
            );
    },
  );
}
