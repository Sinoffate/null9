import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../newcomers/wait_note.dart';
import '../api/models.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../notifications/notification_settings.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart' show namesInWords;
import '../screens/channel_list.dart' show CountBadge;
import '../screens/channel_look.dart';
import '../screens/parts.dart' show phoneWidth;
import '../state/session.dart';
import '../status/status_look.dart';
import '../theme/palette.dart';
import '../voice_input/voice_settings.dart';
import 'call_spots.dart';
import 'folded.dart';
import 'places.dart';
import 'visited.dart';

/// What someone chose in the quick switcher.
sealed class SwitcherChoice {
  const SwitcherChoice();
}

/// To open [place], without joining anything.
class OpenPlace extends SwitcherChoice {
  const OpenPlace(this.place);

  final Place place;
}

/// To join the call of a voice channel, which took a second press.
class JoinPlace extends SwitcherChoice {
  const JoinPlace(this.place);

  final ChannelPlace place;
}

/// To search the messages on the server on screen for [words].
class SearchFor extends SwitcherChoice {
  const SearchFor(this.words);

  final String words;
}

/// The box that finds any channel, stream or person from a few letters. It asks the server
/// nothing, and does nothing by itself: it answers with what the person chose.
class QuickSwitcherRoute extends PopupRoute<SwitcherChoice> {
  QuickSwitcherRoute({
    required this.session,
    required this.visited,
    required this.levels,
    required this.spots,
    this.openChat,
  });

  final Session session;
  final VisitedPlaces visited;
  final NotificationSettings Function() levels;
  final CallSpots spots;

  /// The private messages on screen, in place of a channel.
  final DirectChat? openChat;

  /// Where the call is, which stays in reach.
  late final _free = ValueNotifier(spots.rects);

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Close';
  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildModalBarrier() => ValueListenableBuilder(
    valueListenable: _free,
    builder: (context, free, _) => ClipPath(
      clipper: _Around(free),
      child: ModalBarrier(
        color: _isPage(context) ? context.palette.main : Colors.black54,
        semanticsLabel: barrierLabel,
      ),
    ),
  );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _Switcher(route: this);

  @override
  void dispose() {
    _free.dispose();
    super.dispose();
  }
}

/// On a phone it takes the whole screen.
bool _isPage(BuildContext context) =>
    MediaQuery.sizeOf(context).width < phoneWidth;

/// Everything but [free]. What is cut out takes no presses either.
class _Around extends CustomClipper<Path> {
  const _Around(this.free);

  final List<Rect> free;

  @override
  Path getClip(Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final cut = Path();
    for (final rect in free) {
      cut.addRect(rect);
    }
    return Path.combine(PathOperation.difference, path, cut);
  }

  @override
  bool shouldReclip(_Around oldClipper) => oldClipper.free != free;
}

/// Something that the mark can stand on, and Enter presses.
typedef _Stop = ({
  /// The same as long as it is about the same thing.
  String key,
  String words,
  VoidCallback onPressed,
});

class _Switcher extends StatefulWidget {
  const _Switcher({required this.route});

  final QuickSwitcherRoute route;

  @override
  State<_Switcher> createState() => _SwitcherState();
}

class _SwitcherState extends State<_Switcher> {
  static const _mostVisited = 5;
  static const _mostUnread = 10;

  /// Nobody reads more than this, and typing one more letter is faster.
  static const _mostFound = 50;

  static const _searchKey = 'search';
  static const _joinKey = 'join';
  static const _openKey = 'open';

  /// A double press must not join a call.
  static const _leastPause = Duration(milliseconds: 300);

  final _field = TextEditingController();
  final _focus = FocusNode();
  final _finder = PlaceFinder();
  final _markedRow = GlobalKey();

  /// The [_Stop.key] of what Enter presses. Null for the first one.
  String? _marked;

  /// The [Place.key] of the voice channel that shows the way in.
  String? _expanded;
  Timer? _pause;
  Timer? _still;
  late bool _showsMark;
  String _textBefore = '';

  Session get _session => widget.route.session;

  /// Only once, because the session can be over while the box still closes.
  late final _changes = Listenable.merge([
    _session,
    _session.liveStatus,
    _session.calls.state,
    _session.voice,
    ?_direct,
  ]);

  /// Only once too. Asking for it again after the session is over would be too late.
  late final DirectMessages? _direct = _session.direct;

  @override
  void initState() {
    super.initState();
    // On a touchscreen it would only look like a choice that is made already.
    _showsMark = defaultTargetPlatform != TargetPlatform.android;
    _field.addListener(_onText);
    _session.addListener(_onSession);
    _direct?.addListener(_onSession);
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  @override
  void dispose() {
    _pause?.cancel();
    _still?.cancel();
    _session.removeListener(_onSession);
    _direct?.removeListener(_onSession);
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Looks after every frame, because the panel changes with the call.
  void _measure(Duration _) {
    if (!mounted) return;
    final free = widget.route._free;
    final now = widget.route.spots.rects;
    if (!listEquals(now, free.value)) free.value = now;
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  /// Kept until the session or the text changes, because a call changes all the time.
  List<Place>? _all;
  List<FoundPlace>? _found;

  void _onSession() => _all = _found = null;

  void _onText() {
    // Also tells about the cursor.
    if (_field.text == _textBefore) return;
    _textBefore = _field.text;
    _found = null;
    setState(() {
      _marked = null;
      _expanded = null;
    });
    _still?.cancel();
    _still = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      final stops = _stops;
      final count = stops.where((stop) => stop.key != _searchKey).length;
      _say(
        [
          count == 0
              ? 'No results'
              : count == 1
              ? '1 result'
              : '$count results',
          if (stops.isNotEmpty) stops[_markedIn(stops)].words,
        ].join('. '),
      );
    });
  }

  void _say(String words) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      words,
      TextDirection.ltr,
    ),
  );

  /// Everything on screen that can be pressed, from the top.
  List<_Stop> _stops = const [];

  int _markedIn(List<_Stop> stops) =>
      max(0, stops.indexWhere((stop) => stop.key == _marked));

  void _choose(SwitcherChoice choice) => Navigator.pop(context, choice);

  void _press(Place place) {
    if (place case ChannelPlace(:final channel)
        when channel.kind == ChannelKind.voice &&
            channel.id != _session.callChannel?.id &&
            !_session.isJoining(channel)) {
      if (_expanded == place.key) return;
      _pause?.cancel();
      _pause = Timer(_leastPause, () {});
      setState(() {
        _expanded = place.key;
        _marked = _session.canJoin(channel) ? _joinKey : _openKey;
      });
      _afterMove();
      return;
    }
    _choose(OpenPlace(place));
  }

  void _join(ChannelPlace place) {
    if (_pause?.isActive ?? false) return;
    _choose(JoinPlace(place));
  }

  void _openOnly(ChannelPlace place) {
    if (_pause?.isActive ?? false) return;
    _choose(OpenPlace(place));
  }

  void _move(int step) {
    final stops = _stops;
    if (stops.isEmpty) return;
    setState(() {
      _showsMark = true;
      _marked = stops[(_markedIn(stops) + step) % stops.length].key;
    });
    _afterMove();
  }

  /// Once the new mark is on screen.
  void _afterMove() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _stops.isEmpty) return;
    _say(_stops[_markedIn(_stops)].words);
    if (_markedRow.currentContext case final row?) {
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    }
  });

  void _enter() {
    if (_stops.isNotEmpty) _stops[_markedIn(_stops)].onPressed();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // The keys belong to whoever writes with an input method, until the word is done.
    if (_field.value.isComposingRangeValid &&
        !_field.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final isDown = event is KeyDownEvent;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        if (event is! KeyUpEvent) _move(1);
      case LogicalKeyboardKey.arrowUp:
        if (event is! KeyUpEvent) _move(-1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        // Not while it is held down.
        if (isDown) _enter();
      case LogicalKeyboardKey.escape:
        if (isDown) Navigator.pop(context);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Whether [place] is on screen now, which needs no way there.
  bool _isHere(Place place) {
    if (widget.route.openChat case final open?) {
      return switch (place) {
        ChatPlace(:final chat) => chat == open,
        PersonPlace(:final person) =>
          !open.isGroup && open.others.firstOrNull?.id == person.id,
        _ => false,
      };
    }
    return place is ChannelPlace &&
        place.serverId == _session.serverId &&
        place.channel.id == _session.channel?.id;
  }

  static DirectChat? _chatOf(Place place) => switch (place) {
    PersonPlace(:final chat) => chat,
    ChatPlace(:final chat) => chat,
    _ => null,
  };

  static int _unreadIn(Place place) => place is ChannelPlace
      ? place.channel.unread
      : _chatOf(place)?.unread ?? 0;

  List<Place> _visited(List<Place> all) {
    final byKey = {for (final place in all) place.key: place};
    return [
      for (final key in widget.route.visited.keys)
        if (byKey[key] case final place? when !_isHere(place)) place,
    ].take(_mostVisited).toList();
  }

  List<Place> _unread(List<Place> all, List<Place> visited) {
    final levels = widget.route.levels();
    bool isWanted(Place place) => switch (place) {
      ChannelPlace(:final channel) =>
        channel.mentions > 0 ||
            levels.levelFor(serverId: place.serverId, channelId: channel.id) !=
                NotifyLevel.nothing,
      // Someone new waits on the page of requests.
      _ => switch (_chatOf(place)) {
        final chat? => chat.notifies && chat.state != DirectState.request,
        null => false,
      },
    };
    // Someone on two servers has a row for each, and one is enough here.
    final chats = {for (final place in visited) ?_chatOf(place)};
    final unread = [
      for (final place in all)
        if (_unreadIn(place) > 0 &&
            !_isHere(place) &&
            !visited.contains(place) &&
            isWanted(place))
          if (_chatOf(place) case final chat
              when chat == null || chats.add(chat))
            place,
    ];
    final times = {
      for (final place in unread)
        place: place is ChannelPlace
            ? widget.route.visited.newsAt(place.channel.id)
            : _chatOf(place)?.lastAt,
    };
    // Those without a time stay last, in the order of their lists.
    final order = {for (final (n, place) in unread.indexed) place: n};
    final never = DateTime.utc(1970);
    unread.sort((a, b) {
      final byTime = (times[b] ?? never).compareTo(times[a] ?? never);
      return byTime != 0 ? byTime : order[a]!.compareTo(order[b]!);
    });
    return unread.take(_mostUnread).toList();
  }

  bool get _isOnline => _session.liveStatus.value.isConnected;

  /// What stands behind the name.
  String _detailOf(Place place) {
    final server = [place.serverName, if (!_isOnline) ', not reachable'].join();
    switch (place) {
      case ChannelPlace(:final channel):
        final people = channel.kind == ChannelKind.voice
            ? _session.callers(channel.id, serverId: place.serverId).length
            : 0;
        return switch (people) {
          0 => server,
          1 => '$server. 1 person',
          _ => '$server. $people people',
        };
      case StreamPlace(:final channelName):
        return '$server. In $channelName';
      case PersonPlace(:final person, :final chat):
        return opensChat(_session, person.id, chat)
            ? 'Private messages, $server'
            : 'Profile, $server';
      case ChatPlace(:final chat):
        return [
          if (chat.isGroup) 'Private group' else 'Private messages',
          if (!_isOnline) ', not reachable',
        ].join();
    }
  }

  String _wordsOf(Place place) => [
    place.name,
    switch (place) {
      ChannelPlace(:final channel) =>
        channel.kind == ChannelKind.voice ? 'voice channel' : 'text channel',
      StreamPlace() => 'stream',
      PersonPlace() => 'person',
      ChatPlace(:final chat) => chat.isGroup ? 'group' : 'person',
    },
    _detailOf(place),
    if (place case ChannelPlace(:final channel) when channel.mentions > 0)
      '${channel.mentions} mentions',
    if (_unreadIn(place) case final unread when unread > 0) '$unread unread',
  ].join(', ');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changes,
    builder: (context, _) => ValueListenableBuilder(
      valueListenable: widget.route._free,
      builder: (context, free, _) => _build(context, free),
    ),
  );

  Widget _build(BuildContext context, List<Rect> free) {
    final palette = context.palette;
    final size = MediaQuery.sizeOf(context);
    final isPage = _isPage(context);
    final screen = Rect.fromLTRB(
      0,
      MediaQuery.paddingOf(context).top,
      size.width,
      size.height -
          max(
            MediaQuery.viewInsetsOf(context).bottom,
            MediaQuery.paddingOf(context).bottom,
          ),
    );
    final parts = _parts(context);
    final list = Flexible(
      child: SingleChildScrollView(
        child: ExcludeFocus(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: parts,
          ),
        ),
      ),
    );
    final field = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: TextField(
        controller: _field,
        focusNode: _focus,
        autofocus: true,
        textInputAction: TextInputAction.go,
        autocorrect: false,
        enableSuggestions: false,
        // Without this, the keyboard of a phone would close.
        onEditingComplete: () {},
        // It keeps the keyboard, whatever is pressed.
        onTapOutside: (_) {},
        onSubmitted: (_) => _enter(),
        style: const TextStyle(fontSize: 17),
        decoration: InputDecoration(
          hintText: 'Channel, stream or person',
          prefixIcon: isPage ? null : const Icon(Icons.search, size: 20),
          isDense: true,
        ),
      ),
    );
    final box = Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Quick switcher',
      child: Material(
        color: isPage ? palette.main : palette.panel,
        shape: isPage
            ? null
            : RoundedRectangleBorder(
                borderRadius: palette.corners,
                side: BorderSide(color: palette.line),
              ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.all(isPage ? 8 : 14),
          child: Column(
            mainAxisSize: isPage ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isPage)
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    Expanded(child: field),
                  ],
                )
              else
                field,
              const SizedBox(height: 10),
              list,
              if (!isPage) ...[Divider(color: palette.line), const _Keys()],
            ],
          ),
        ),
      ),
    );
    if (isPage) return _At(rect: roomBeside(screen, free), child: box);
    // It moves out of the middle only if it would cover the call there.
    var rect = _boxIn(screen);
    if (free.any(rect.overlaps)) rect = _boxIn(roomBeside(screen, free));
    return _At(
      rect: rect,
      child: Align(alignment: Alignment.topCenter, child: box),
    );
  }

  /// The most that the box takes of [room].
  static Rect _boxIn(Rect room) {
    final width = min(560.0, max(0.0, room.width - 32));
    final top = room.top + min(90.0, room.height * 0.1);
    return Rect.fromLTRB(
      room.center.dx - width / 2,
      top,
      room.center.dx + width / 2,
      max(top, min(room.bottom - 12, top + 560)),
    );
  }

  /// The rows below the field. Also finds out what can be pressed in them.
  List<Widget> _parts(BuildContext context) {
    final palette = context.palette;
    final query = PlaceFinder.queryOf(_field.text);
    final all = _all ??= placesOf(_session);
    final stops = <_Stop>[];
    final parts = <Widget>[];
    // What Enter presses must be known before the rows are made.
    final rows = <Widget Function(int marked)>[];

    void row(Place place, [FoldedMatch? match]) {
      final expanded = place is ChannelPlace && place.key == _expanded
          ? place
          : null;
      if (expanded == null) {
        final at = stops.length;
        stops.add((
          key: place.key,
          words: _wordsOf(place),
          onPressed: () => _press(place),
        ));
        rows.add(
          (marked) => _Row(
            key: marked == at ? _markedRow : ValueKey(place.key),
            icon: _iconOf(place),
            name: place.name,
            match: match,
            detail: _detailOf(place),
            isMarked: _showsMark && marked == at,
            isBold: _unreadIn(place) > 0,
            words: stops[at].words,
            // Whatever is written in private is for the person, as a mention is.
            count: place is ChannelPlace
                ? place.channel.mentions
                : _unreadIn(place),
            showsEnter: match != null,
            onPressed: () => _press(place),
          ),
        );
        return;
      }
      final canJoin = _session.canJoin(expanded.channel);
      final joinWords = _session.callChannel == null
          ? 'Join ${place.name}'
          : 'Move to ${place.name}';
      final about = _aboutCall(expanded);
      final at = stops.length;
      if (canJoin) {
        stops.add((
          key: _joinKey,
          words: '$joinWords. ${about.join('. ')}',
          onPressed: () => _join(expanded),
        ));
      }
      stops.add((
        key: _openKey,
        words: ['Open without joining', if (!canJoin) ...about].join('. '),
        onPressed: () => _openOnly(expanded),
      ));
      rows.add(
        (marked) => _VoiceWay(
          key: marked >= at && marked < stops.length && _isOfWay(marked)
              ? _markedRow
              : ValueKey(place.key),
          icon: _iconOf(place),
          place: expanded,
          people: _session
              .callers(expanded.channel.id, serverId: place.serverId)
              .keys
              .toList(),
          nameOf: (id) => _session.nameOf(id, serverId: place.serverId),
          detail: _detailOf(place),
          note: about.last,
          hasMicrophone: canJoin && _microphone(expanded).isOn,
          joinWords: canJoin ? joinWords : null,
          onJoin: () => _join(expanded),
          onOpen: () => _openOnly(expanded),
          marked: !_showsMark
              ? null
              : marked == at + (canJoin ? 1 : 0)
              ? 'open'
              : canJoin && marked == at
              ? 'join'
              : null,
        ),
      );
    }

    void words(Widget part) => rows.add((_) => part);

    if (query.isEmpty) {
      final visited = _visited(all);
      final unread = _unread(all, visited);
      for (final (title, places) in [
        ('Visited last', visited),
        ('Unread', unread),
      ]) {
        if (places.isEmpty) continue;
        words(_Heading(title));
        places.forEach(row);
      }
      if (visited.isEmpty && unread.isEmpty) {
        words(const _Words('Type a few letters of a name.'));
      }
    } else {
      final found = _found ??= _finder.find(
        query,
        all,
        visited: widget.route.visited.keys,
      );
      for (final (:place, :match) in found.take(_mostFound)) {
        row(place, match);
      }
      if (found.isEmpty) {
        words(const _Words('No channel, stream or person has this name.'));
      } else if (found.length > _mostFound) {
        words(
          _Words('Keep typing to find the other ${found.length - _mostFound}.'),
        );
      }
      if (_session.server case final server?) {
        if (found.isNotEmpty) words(Divider(color: palette.line));
        final typed = _field.text.trim();
        final at = stops.length;
        void search() => _choose(SearchFor(typed));
        stops.add((
          key: _searchKey,
          words: 'Search messages for "$typed" in ${server.name}',
          onPressed: search,
        ));
        rows.add(
          (marked) => _Row(
            key: marked == at ? _markedRow : const ValueKey(_searchKey),
            icon: Icon(Icons.search, size: 20, color: palette.muted),
            name: 'Search messages for "$typed"',
            detail: 'in ${server.name}',
            isMarked: _showsMark && marked == at,
            words: stops[at].words,
            onPressed: search,
          ),
        );
      }
    }
    // "1 of 5" helps nobody who can see it.
    final count = stops.where((stop) => stop.key != _searchKey).length;
    _stops = [
      for (final (n, stop) in stops.indexed)
        stop.key == _searchKey || stop.key == _joinKey || stop.key == _openKey
            ? stop
            : (
                key: stop.key,
                words: '${stop.words}, ${n + 1} of $count',
                onPressed: stop.onPressed,
              ),
    ];
    final marked = _markedIn(_stops);
    for (final make in rows) {
      parts.add(make(marked));
    }
    return parts;
  }

  bool _isOfWay(int at) =>
      _stops[at].key == _joinKey || _stops[at].key == _openKey;

  Widget _iconOf(Place place) {
    final palette = context.palette;
    return switch (place) {
      ChannelPlace(:final channel) => ChannelIcon(
        kind: channel.kind,
        emoji: channel.emoji,
        colour: channel.color,
      ),
      StreamPlace() => Icon(Icons.podcasts, size: 20, color: palette.muted),
      PersonPlace(:final person) => WithStatusSign(
        availability: _session
            .statusOf(person.id, serverId: place.serverId)
            .availability,
        size: 24,
        back: palette.panel,
        child: PersonPicture(
          id: person.id,
          name: person.displayName,
          size: 24,
          takesFocus: false,
        ),
      ),
      ChatPlace(:final chat) => ChatPicture(chat, size: 24),
    };
  }

  /// Who is in the call, and last what matters most before joining.
  List<String> _aboutCall(ChannelPlace place) {
    final people = _session.callers(place.channel.id, serverId: place.serverId);
    return [
      if (people.isEmpty)
        'Nobody is there'
      else
        '${namesInWords([for (final id in people.keys) _session.nameOf(id, serverId: place.serverId)])} '
            '${people.length == 1 ? 'is' : 'are'} there',
      _session.canJoin(place.channel)
          ? _microphone(place).words
          : _whyNot(place),
    ];
  }

  String _whyNot(ChannelPlace place) {
    final server = _session.loadedServer(place.serverId);
    if (server?.timedOutUntil == null && server?.writesAt != null) {
      return 'You are new on ${place.serverName}. You can join calls there in '
          '${waitText(server!.writesAt!)}';
    }
    if (server?.timedOutUntil != null) {
      return 'You are timed out on ${place.serverName}, so you may not join '
          'calls there yet';
    }
    return place.channel.isTakenOut
        ? 'A moderator took you out of this call'
        : 'You may not join calls here';
  }

  ({bool isOn, String words}) _microphone(ChannelPlace place) {
    final channel = place.channel;
    if (channel.isMutedHere || !channel.may('speak')) {
      return (isOn: false, words: _session.muteReason(channel));
    }
    if (_session.staysClosed) {
      return (isOn: false, words: 'Your microphone stays muted');
    }
    final isRecorded = _session
        .callers(channel.id, serverId: place.serverId)
        .values
        .any((caller) => caller.isRecording);
    if (isRecorded) {
      return (
        isOn: false,
        words: 'This call is being recorded, so you join muted',
      );
    }
    final voice = _session.voice;
    if (voice.settings.mode == VoiceMode.pushToTalk) {
      final key = voice.settings.talkKey?.label;
      return (
        isOn: false,
        words: voice.usesButton || key == null
            ? 'Your microphone will be on while you hold to talk'
            : 'Your microphone will be on while you hold $key',
      );
    }
    if (voice.startsMuted) {
      return (
        isOn: false,
        words: 'A game changed your microphone, so you join muted',
      );
    }
    return (isOn: true, words: 'Your microphone will be on');
  }
}

/// Fills [rect] of the screen, and leaves the rest to what is below.
class _At extends StatelessWidget {
  const _At({required this.rect, required this.child});

  final Rect rect;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [Positioned.fromRect(rect: rect, child: child)],
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
    ),
  );
}

class _Words extends StatelessWidget {
  const _Words(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    child: Text(
      text,
      style: TextStyle(fontSize: 15, color: context.palette.muted),
    ),
  );
}

/// Behind what Enter presses.
Color _markOf(Palette palette) =>
    Color.alphaBlend(palette.text.withValues(alpha: 0.1), palette.panel);

bool get _isTouch => defaultTargetPlatform == TargetPlatform.android;

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.name,
    required this.detail,
    required this.words,
    required this.isMarked,
    required this.onPressed,
    this.match,
    this.isBold = false,
    this.count = 0,
    this.showsEnter = false,
  });

  final Widget icon;
  final String name;

  /// The part of the name that was typed.
  final FoldedMatch? match;
  final String detail;

  /// For a screen reader.
  final String words;
  final bool isMarked;
  final bool isBold;
  final int count;
  final bool showsEnter;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final back = isMarked ? _markOf(palette) : palette.panel;
    final (start, end) = (match?.start ?? 0, match?.end ?? 0);
    return Semantics(
      button: true,
      selected: isMarked,
      label: words,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        color: isMarked ? back : Colors.transparent,
        borderRadius: palette.corners,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onPressed,
          child: Container(
            constraints: BoxConstraints(minHeight: _isTouch ? 52 : 42),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              spacing: 12,
              children: [
                SizedBox(width: 26, child: Center(child: _Fitted(icon))),
                Expanded(
                  child: Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: name.substring(0, start)),
                            TextSpan(
                              text: name.substring(start, end),
                              style: TextStyle(
                                color: Palette.signOn(back, palette.accent),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            TextSpan(text: name.substring(end)),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: isBold ? FontWeight.bold : null,
                        ),
                      ),
                      Text(
                        detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                if (count > 0) CountBadge(count),
                if (isMarked && showsEnter && !_isTouch)
                  const KeySign(name: 'Enter'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Voice channels with an emoji have two signs, which must not push the names away.
class _Fitted extends StatelessWidget {
  const _Fitted(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, clipBehavior: Clip.none, child: child);
}

/// A voice channel after the first press: who is there, and the two ways to go on.
class _VoiceWay extends StatelessWidget {
  const _VoiceWay({
    super.key,
    required this.icon,
    required this.place,
    required this.people,
    required this.nameOf,
    required this.detail,
    required this.note,
    required this.hasMicrophone,
    required this.joinWords,
    required this.onJoin,
    required this.onOpen,
    required this.marked,
  });

  final Widget icon;
  final ChannelPlace place;
  final List<String> people;
  final String Function(String userId) nameOf;
  final String detail;

  /// About the microphone, or why this person can't join.
  final String note;
  final bool hasMicrophone;

  /// Null for someone who may not join.
  final String? joinWords;
  final VoidCallback onJoin;
  final VoidCallback onOpen;

  /// The button that Enter presses: "join", "open" or neither.
  final String? marked;

  static const _mostPictures = 6;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    final names = [for (final id in people) nameOf(id)];
    Widget ring(String button, Widget child) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: palette.corners,
        border: marked == button
            ? Border.all(
                color: palette.text,
                width: 2,
                strokeAlign: BorderSide.strokeAlignOutside,
              )
            : null,
      ),
      child: child,
    );
    final buttons = [
      if (joinWords case final words?)
        ring(
          'join',
          FilledButton.icon(
            onPressed: onJoin,
            icon: const Icon(Icons.volume_up_outlined, size: 18),
            label: Text(words, overflow: TextOverflow.ellipsis),
          ),
        ),
      ring(
        'open',
        OutlinedButton(
          onPressed: onOpen,
          child: const Text('Open without joining'),
        ),
      ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: _markOf(palette),
        borderRadius: palette.corners,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          SizedBox(width: 26, child: Center(child: _Fitted(icon))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      place.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      detail,
                      style: TextStyle(fontSize: 14, color: palette.muted),
                    ),
                  ],
                ),
                if (people.isEmpty)
                  Text('Nobody is there', style: muted)
                else
                  Semantics(
                    label:
                        '${namesInWords(names)} '
                        '${names.length == 1 ? 'is' : 'are'} there',
                    excludeSemantics: true,
                    child: Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final (n, id)
                            in people.take(_mostPictures).indexed)
                          Tooltip(
                            message: names[n],
                            child: PersonPicture(
                              id: id,
                              name: names[n],
                              size: 24,
                              takesFocus: false,
                            ),
                          ),
                        Text(
                          [
                            if (people.length > _mostPictures)
                              'and ${people.length - _mostPictures} more',
                            people.length == 1 ? 'is there' : 'are there',
                          ].join(' '),
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Icon(
                      joinWords == null
                          ? Icons.info_outline
                          : hasMicrophone
                          ? Icons.mic_none
                          : Icons.mic_off_outlined,
                      size: 18,
                    ),
                    Expanded(
                      child: Text(note, style: const TextStyle(fontSize: 15)),
                    ),
                  ],
                ),
                if (_isPage(context))
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: buttons,
                  )
                else
                  Wrap(spacing: 10, runSpacing: 10, children: buttons),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What the keyboard does here.
class _Keys extends StatelessWidget {
  const _Keys();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        for (final (keys, words) in const [
          (
            [
              KeySign(icon: Icons.arrow_upward),
              KeySign(icon: Icons.arrow_downward),
            ],
            'choose',
          ),
          ([KeySign(name: 'Enter')], 'go there'),
          ([KeySign(name: 'Esc')], 'close'),
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              ...keys,
              Text(
                words,
                style: TextStyle(fontSize: 13, color: context.palette.muted),
              ),
            ],
          ),
      ],
    ),
  );
}

/// A key of the keyboard, as it stands in a hint.
class KeySign extends StatelessWidget {
  const KeySign({super.key, this.name, this.icon});

  final String? name;

  /// In place of a name.
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      border: Border.all(color: context.palette.muted),
      borderRadius: BorderRadius.circular(5),
    ),
    child: icon == null
        ? Text(name!, style: const TextStyle(fontSize: 12))
        : Icon(icon, size: 15),
  );
}
