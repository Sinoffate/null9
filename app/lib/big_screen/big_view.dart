import 'dart:async';
import 'dart:math';
import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_key_link.dart';
import '../call/watching.dart';
import '../interfaces/interface_host.dart';
import '../interfaces/party.dart';
import '../interfaces/scene_people.dart';
import '../interfaces/scene_rooms.dart';
import '../permissions/ranks.dart';
import '../screens/channel_list.dart';
import '../screens/parts.dart';
import '../screens/person_in_call.dart';
import '../screens/trust_sign.dart';
import '../screens/who_is_here.dart';
import '../state/call_volumes.dart';
import '../state/streams.dart';
import '../theme/palette.dart';
import 'big_notices.dart';
import '../ui/tv.dart';
import '../updates/update_checks.dart';
import 'big_field.dart';
import 'big_parts.dart';
import 'big_screen.dart';
import 'big_shell.dart';
import 'big_side.dart';
import 'big_start.dart';
import 'big_watch.dart';
import 'pads.dart';
import 'pick.dart';
import 'ready_answers.dart';

/// A page of the big screen. Those before it stay as they are, with their selection.
sealed class BigPage {
  /// Remembers what was selected on it.
  final scope = FocusScopeNode();

  @mustCallSuper
  void dispose() => scope.dispose();

  /// Whether it is a card over the page before it.
  bool get isCard => true;
}

class ChannelsPage extends BigPage {
  @override
  bool get isCard => false;
}

class CallPage extends BigPage {
  @override
  bool get isCard => false;
}

class PersonPage extends BigPage {
  PersonPage(this.personId);

  /// One device of someone in the call.
  final String personId;
}

class WatchPage extends BigPage {
  WatchPage(this.shareId);

  int shareId;

  @override
  bool get isCard => false;
}

class SayPage extends BigPage {
  SayPage(this.streamId);

  final String streamId;
}

/// Typing into the chat of a stream, with the keyboard of a TV.
class WritePage extends BigPage {
  WritePage(this.streamId);

  final String streamId;
  final text = TextEditingController();

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }
}

class MorePage extends BigPage {}

class ServersPage extends BigPage {}

/// The question in Steam's gaming mode.
class StartPage extends BigPage {}

/// Null9 from the couch: the channels, the call, a stream, and what little more is needed
/// for them.
class BigScreenView extends StatefulWidget {
  const BigScreenView({super.key, required this.host});

  final InterfaceHost host;

  @override
  State<BigScreenView> createState() => _BigScreenViewState();
}

class _BigScreenViewState extends State<BigScreenView> implements BigView {
  InterfaceHost get _host => widget.host;
  late final BigScreen _screen = BigScreen.maybeOf(context)!;
  final _pages = <BigPage>[ChannelsPage()];
  BigPage get _page => _pages.last;

  /// The channel that the right side is about while the person is in no call.
  String? _lookedAt;
  var _wasInCall = false;
  Timer? _goBack;

  @override
  void initState() {
    super.initState();
    _wasInCall = _host.session.callChannel != null;
    if (_wasInCall) _pages.add(CallPage());
    if (_screen.asksToStart) _pages.add(StartPage());
    _watching.state.addListener(_onWatching);
    _followPicture();
    _screen.addListener(_onScreen);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_screen.view != this) _screen.show(this);
  }

  @override
  void didUpdateWidget(BigScreenView old) {
    super.didUpdateWidget(old);
    final isInCall = _host.session.callChannel != null;
    if (_wasInCall && !isInCall) {
      _drop((page) => page is CallPage || page is PersonPage);
    }
    _wasInCall = isInCall;
    _screen.tell();
  }

  @override
  void dispose() {
    if (_keepsOn) unawaited(keepScreenOn(false));
    _goBack?.cancel();
    _watching.state.removeListener(_onWatching);
    _screen
      ..removeListener(_onScreen)
      ..hide(this);
    for (final page in _pages) {
      page.dispose();
    }
    super.dispose();
  }

  void _onScreen() {
    if (mounted) setState(() {});
  }

  // Pages

  void _open(BigPage page) {
    setState(() => _pages.add(page));
    _screen.tell();
  }

  void _drop(bool Function(BigPage page) isGone) {
    for (final page in _pages.where(isGone).toList()) {
      _pages.remove(page);
      // It is still on screen until the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => page.dispose());
    }
  }

  void _close() {
    setState(() => _drop((page) => page == _page && _pages.length > 1));
    // Pages keep their selection, and it has to come back with them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_screen.hasWindow && !isAsking) {
        _page.scope.requestFocus();
      }
    });
    _screen.tell();
  }

  void _openMore() {
    if (_page is! MorePage && !isAsking && !_screen.hasWindow) {
      _open(MorePage());
    }
  }

  // Watching

  Watching get _watching => _host.session.calls.watching;

  WatchedShare? _shareOf(WatchPage page) => _watching.state.value.watched
      .where((one) => one.id == page.shareId)
      .firstOrNull;

  WatchPage? get _watchPage => _pages.whereType<WatchPage>().lastOrNull;

  void _onWatching() {
    if (!mounted) return;
    _followPicture();
    _openWanted();
    final page = _watchPage;
    setState(() {});
    if (page == null) return;
    final share = _shareOf(page);
    if (share == null) {
      final next = _watching.state.value.watched.lastOrNull;
      if (next == null) {
        _drop((one) => one is WatchPage || one is SayPage || one is WritePage);
      } else {
        page.shareId = next.id;
      }
    }
    final isOver = share?.phase == WatchPhase.ended;
    if (!isOver) {
      _goBack?.cancel();
      _goBack = null;
    } else {
      _goBack ??= Timer(const Duration(seconds: 10), () {
        _goBack = null;
        if (_shareOf(page) case final share?
            when share.phase == WatchPhase.ended) {
          _watching.close(share);
        }
      });
    }
    _screen.tell();
  }

  /// What the person asked to watch, until it is there.
  bool Function(WatchedShare share)? _wanted;

  @override
  void watch(String channelId, String userId, {String? streamId}) {
    bool isIt(WatchedShare one) =>
        one.phase != WatchPhase.ended &&
        (streamId == null
            ? one.channelId == channelId && one.userId == userId
            : one.streamId == streamId);
    _wanted = isIt;
    if (!_openWanted()) {
      _watching.watch(channelId, userId, streamId: streamId);
      _openWanted();
    }
  }

  bool _openWanted() {
    final wanted = _wanted;
    if (wanted == null) return false;
    final share = _watching.state.value.watched.where(wanted).lastOrNull;
    if (share == null) return false;
    _wanted = null;
    openWatching(share.id);
    return true;
  }

  @override
  void openWatching([int? shareId]) {
    final all = _watching.state.value.watched;
    final share =
        all.where((one) => one.id == shareId).firstOrNull ?? all.lastOrNull;
    if (share == null) return;
    _watching.prefer(share);
    if (_watchPage case final page?) {
      page.shareId = share.id;
      setState(() => _drop((one) => one is SayPage || one is WritePage));
      return;
    }
    _open(WatchPage(share.id));
  }

  @override
  void openCall() {
    if (_pages.any((page) => page is CallPage)) {
      setState(
        () => _drop((page) => page != _pages.first && page is! CallPage),
      );
      _screen.tell();
    } else {
      setState(() => _drop((page) => page != _pages.first));
      _open(CallPage());
    }
  }

  Future<void> _choose(Channel channel) async {
    final session = _host.session;
    if (channel.id == session.callChannel?.id) return openCall();
    if (!session.canJoin(channel)) return;
    if (await _host.join(channel) && mounted) openCall();
  }

  // What stands around it

  final _watchKey = GlobalKey<BigWatchState>();

  bool get _isPlaying {
    final page = _page;
    if (page is! WatchPage) return false;
    final share = _shareOf(page);
    return share != null && isPlaying(share);
  }

  /// A call alone lets a TV go dark, because nobody looks at it.
  void _followPicture() {
    if (!_host.settings.isTv) return;
    final isOn = _watching.state.value.watched.any(isPlaying);
    if (isOn == _keepsOn) return;
    _keepsOn = isOn;
    unawaited(keepScreenOn(isOn));
  }

  var _keepsOn = false;

  @override
  bool get isFull => _isPlaying;

  /// The messages that have something to say, by their place in the list.
  final _notices = NoticeShelf();

  @override
  bool get isAsking => _notices.current != null || _screen.isPadGone;

  @override
  bool get canGoBack => _pages.length > 1 || isAsking;

  @override
  String? get backHint => switch (_page) {
    ChannelsPage() => _host.settings.isTv ? 'TV menu' : 'More',
    CallPage() => 'All channels',
    _ => null,
  };

  @override
  void back() {
    if (_screen.isPadGone) return _screen.dismissPadGone();
    if (_notices.current != null) return _notices.back();
    switch (_page) {
      case ChannelsPage():
        _openMore();
      case StartPage():
        _startHere(starts: true);
      case final WatchPage page:
        if (_shareOf(page) case final share?) _watching.close(share);
        _close();
      default:
        _close();
    }
  }

  @override
  bool takes(PadButton button) =>
      _isPlaying && (_watchKey.currentState?.takes(button) ?? false);

  @override
  Widget side(BuildContext context) => BigSide(
    host: _host,
    screen: _screen,
    lookedAt: _host.session.channelHere(_lookedAt),
    onMore: _openMore,
    onWho: () => unawaited(showWhoIsHere(this.context)),
    onNormal: _toNormal,
  );

  void _toNormal() => _host.settings.interface = null;

  void _startHere({required bool starts}) {
    _screen.asksToStart = false;
    _host.settings.startsInBigScreen = starts;
    starts ? _close() : _toNormal();
  }

  // Drawing

  @override
  Widget build(BuildContext context) {
    // For a moment before the shell stands around it.
    if (!LargeForm.of(context)) return const SizedBox.shrink();
    final isAsking = this.isAsking;
    final data = MediaQuery.of(context);
    // Everything here has the sizes of the drawings. The windows of the app don't.
    Widget exact(Widget child) => MediaQuery(
      data: data.copyWith(
        textScaler: LargerText(data.textScaler, 1 / BigShell.textScale),
      ),
      child: child,
    );
    final lowest = _pages.lastIndexWhere((page) => !page.isCard);
    final pages = Stack(
      fit: StackFit.expand,
      children: [
        for (final (index, page) in _pages.indexed)
          Offstage(
            key: ObjectKey(page),
            offstage: index < lowest,
            child: TickerMode(
              enabled: index == _pages.length - 1 && !isAsking,
              child: ExcludeSemantics(
                excluding: index < _pages.length - 1 || isAsking,
                child: _Dim(
                  isDim: index < _pages.length - 1 || isAsking,
                  child: FocusScope(
                    node: page.scope,
                    autofocus: index == _pages.length - 1 && !isAsking,
                    child: exact(_draw(page)),
                  ),
                ),
              ),
            ),
          ),
        BigNotices(
          key: const ValueKey('notices'),
          screen: _screen,
          shelf: _notices,
          notices: _host.noticeList(),
          host: _host,
          onChanged: () {
            setState(() {});
            _screen.tell();
            // A window that the answer opened keeps the selection.
            if (!this.isAsking && !_screen.hasWindow) {
              _page.scope.requestFocus();
            }
          },
        ),
      ],
    );
    if (!_host.settings.isTv) return pages;
    return PopScope(
      canPop: !canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _screen.stepBack();
      },
      child: pages,
    );
  }

  Widget _draw(BigPage page) => switch (page) {
    ChannelsPage() => _channels(),
    CallPage() => _call(),
    PersonPage(:final personId) => _person(personId),
    final WatchPage page => _picture(page),
    SayPage(:final streamId) => _say(streamId),
    final WritePage page => _write(page),
    MorePage() => _more(),
    ServersPage() => _servers(),
    StartPage() => BigCard(
      title: 'Use the big screen mode here?',
      about:
          'It is for a gamepad and a screen that is far away. You can change it '
          'under "More" at any time.',
      children: [
        BigRow(
          name: 'Use it on this device',
          icon: Icons.sports_esports_outlined,
          isFirst: true,
          onSelect: () => _startHere(starts: true),
        ),
        BigRow(
          name: 'Normal view',
          icon: Icons.web_asset,
          onSelect: () => _startHere(starts: false),
        ),
      ],
    ),
  };

  Widget _frame({
    required Widget title,
    required List<Widget> children,
    int Function(double left)? moreBelow,
  }) => Padding(
    padding: const EdgeInsets.only(
      left: BigShell.edge - 10,
      right: BigShell.gap / 2 - 10,
      top: BigShell.top,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Row(
              spacing: 24,
              children: [
                Expanded(child: title),
                if (_notices.aside > 0)
                  Pick(
                    label: _asideWords,
                    minHeight: 52,
                    colour: context.palette.selection,
                    ink: context.palette.listText,
                    onSelect: () => setState(_notices.showAgain),
                    child: Text(_asideWords),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: _BigList(moreBelow: moreBelow, children: children),
        ),
      ],
    ),
  );

  String get _asideWords =>
      _notices.aside == 1 ? '1 message' : '${_notices.aside} messages';

  Widget _title(String text) => Semantics(
    header: true,
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.palette.heading(38),
    ),
  );

  // The channels

  Widget _channels() {
    final session = _host.session;
    return ListenableBuilder(
      listenable: Listenable.merge([
        session.streams,
        session.talking,
        session.liveStatus,
        _watching.state,
      ]),
      builder: (context, _) {
        final server = session.server;
        final name =
            server?.name ??
            session.servers
                .where((one) => one.id == session.serverId)
                .firstOrNull
                ?.name ??
            'Null9';
        final title = Row(
          spacing: 24,
          children: [
            const Mark(width: 54),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.palette.heading(26),
              ),
            ),
          ],
        );
        final isLost =
            session.problem != null ||
            session.liveStatus.value.retryAt != null &&
                !session.liveStatus.value.isConnected;
        if (isLost) {
          return _frame(
            title: title,
            children: [
              _text(
                "Can't reach $name. Null9 keeps trying."
                '${session.callChannel == null ? '' : ' Your call is still going.'}',
              ),
              BigRow(
                name: 'Try now',
                icon: Icons.refresh,
                isFirst: true,
                onSelect: session.tryNow,
              ),
            ],
          );
        }
        if (server == null) {
          return _frame(
            title: title,
            children: [
              if (session.isLoaded && session.servers.isEmpty) ...[
                _text('You are not in a server yet.'),
                BigRow(
                  name: 'Add one in the normal view',
                  icon: Icons.web_asset,
                  isFirst: true,
                  onSelect: _toNormal,
                ),
              ] else
                _text('Loading…'),
            ],
          );
        }
        final live = _live(server);
        final sections = [
          for (final section in channelSections(server))
            (
              section.group?.name ?? 'Voice channels',
              [
                for (final channel in section.channels)
                  if (channel.kind == ChannelKind.voice) channel,
              ],
            ),
        ].where((section) => section.$2.isNotEmpty).toList();
        if (live.isEmpty && sections.isEmpty) {
          return _frame(
            title: title,
            children: [
              _text(
                'No voice channels yet. Someone who may make channels can add '
                'one from a computer or a phone.',
              ),
              BigRow(
                name: 'Look again',
                icon: Icons.refresh,
                isFirst: true,
                onSelect: session.tryNow,
              ),
            ],
          );
        }
        final all = [for (final section in sections) ...section.$2];
        final last = _host.settings.choice<String>(_lastKey(server.id));
        final first =
            session.callChannel?.id ??
            (all.any((one) => one.id == last) ? last : all.firstOrNull?.id);
        return _frame(
          title: title,
          children: [
            if (live.isNotEmpty) ...[const BigHeading('Live now'), ...live],
            for (final (heading, channels) in sections) ...[
              BigHeading(heading),
              for (final channel in channels)
                _channel(server, channel, isFirst: channel.id == first),
            ],
          ],
        );
      },
    );
  }

  static String _lastKey(String serverId) => 'big_screen.last.$serverId';

  List<Widget> _live(ServerDetails server) {
    final session = _host.session;
    return [
      for (final stream
          in session.streams.of(server.id)?.running ?? const <Message>[])
        if (session.loadedChannel(stream.channelId) case final channel?
            when stream.authorId != session.account.id &&
                session.mayWatchIn(channel) &&
                _watching.canWatchStream(channel.id, stream.id))
          BigRow(
            key: ValueKey('live ${stream.id}'),
            name: streamTitle(stream),
            about: '${stream.authorName}, in ${channel.name}',
            icon: Icons.monitor,
            hint: 'Watch',
            label:
                '${streamTitle(stream)}, live, by ${stream.authorName}. Watch '
                'without joining voice',
            end: const _Live(),
            onSelect: () =>
                watch(channel.id, stream.authorId, streamId: stream.id),
          ),
    ];
  }

  /// Why nobody can join [channel] from here now. Null if they can.
  String? _whyNot(ServerDetails server, Channel channel) {
    if (server.timedOutUntil != null) return 'You are in a timeout here';
    if (channel.isTakenOut) return 'A moderator took you out of this one';
    if (!channel.may('connect')) return 'You may not join this one';
    return null;
  }

  Widget _channel(
    ServerDetails server,
    Channel channel, {
    required bool isFirst,
  }) {
    final session = _host.session;
    final isHere = channel.id == session.callChannel?.id;
    final why = _whyNot(server, channel);
    final callers = sceneCallers(_host, channel);
    final about = why ?? (session.isJoining(channel) ? 'Joining…' : null);
    return BigRow(
      key: ValueKey('channel ${channel.id}'),
      name: channel.name,
      icon: why != null ? Icons.lock_outline : Icons.volume_up_outlined,
      about: about ?? (isHere ? 'You are here' : null),
      hint: isHere ? 'Show the call' : 'Join',
      isFirst: isFirst,
      label: [
        channel.name,
        'voice channel',
        ?about,
        if (isHere) 'you are here',
        countInWords(_host, channel),
        ?recordersInWords(_host, channel, callers),
      ].join(', '),
      onSelect: why == null ? () => unawaited(_choose(channel)) : null,
      onSelected: () {
        if (_lookedAt == channel.id) return;
        _lookedAt = channel.id;
        _host.settings.setChoice(_lastKey(server.id), channel.id);
        _screen.tell();
      },
      end: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (callers.any((one) => one.isRecording))
            const Icon(Icons.radio_button_checked, size: 24),
          for (final one in callers.take(5))
            Avatar(id: one.id, name: one.name, size: 36),
          if (callers.length > 5)
            Text(
              '+${callers.length - 5}',
              style: const TextStyle(fontSize: 20),
            ),
        ],
      ),
    );
  }

  Widget _text(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(text, style: const TextStyle(fontSize: 26, height: 1.4)),
  );

  // The call

  Widget _call() {
    final session = _host.session;
    return ListenableBuilder(
      listenable: Listenable.merge([
        partyNews(_host),
        session.talking,
        session.streams,
        _watching.state,
      ]),
      builder: (context, _) {
        final channel = session.callChannel;
        if (channel == null) return const SizedBox.shrink();
        final party = partyOf(_host);
        final shares = [
          for (final MapEntry(key: id, value: caller)
              in session.callers(channel.id).entries)
            if (id != session.account.id &&
                caller.isSharing &&
                session.mayWatchIn(channel) &&
                _watching.canWatch(channel.id, id))
              BigRow(
                key: ValueKey('share $id'),
                name: "${session.nameOf(id)}'s screen",
                icon: Icons.monitor,
                hint: 'Watch',
                end: const Text(
                  'Watch',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                onSelect: () => watch(channel.id, id),
              ),
        ];
        final rows = <Widget>[];
        for (var at = 0; at < party.length; at += 2) {
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  for (var n = at; n < at + 2; n++)
                    Expanded(
                      child: n < party.length
                          ? _personRow(
                              party[n],
                              isFirst: n == 0 && shares.isEmpty,
                            )
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
          );
        }
        return _frame(
          title: _title(channel.name),
          moreBelow: (left) => min(
            party.length,
            max(0, (left / 116).ceil() * 2 - party.length % 2),
          ),
          children: [...shares, ...rows, if (party.isEmpty) _text('Joining…')],
        );
      },
    );
  }

  Widget _personRow(PersonInCall one, {required bool isFirst}) {
    final palette = context.palette;
    final person = one.person;
    final words = [
      if (one.isRecording) 'Recording this call',
      if (one.isBlocked) soundBlocked,
      if (one.about.isNotEmpty) one.about else if (!person.isMe) 'Listening',
    ].join('. ');
    final role = palette.roleOnMain(
      _host.session.colourRoleOf(person.userId)?.color,
    );
    return Pick(
      key: ValueKey('person ${person.id}'),
      label: '${one.name}, $words',
      hint: 'Volume and more',
      isFirst: isFirst,
      minHeight: 104,
      onSelect: person.isMe ? null : () => _open(PersonPage(person.id)),
      child: Builder(
        builder: (context) => Row(
          spacing: 16,
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  width: 3,
                  color: one.isTalking
                      ? PickInk.of(context, palette.warning)
                      : Colors.transparent,
                ),
              ),
              child: Avatar(id: person.userId, name: person.name, size: 54),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    one.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: PickInk.of(context, role ?? palette.text),
                    ),
                  ),
                  if (words.isNotEmpty)
                    Text(
                      words,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 20,
                        height: 1.25,
                        color: PickInk.of(
                          context,
                          one.isBlocked || one.isRecording
                              ? palette.danger
                              : palette.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (one.isTalking)
              Icon(
                Icons.graphic_eq,
                color: PickInk.of(context, palette.warning),
              )
            else if (one.isDeafened)
              const Icon(Icons.headset_off_outlined)
            else if (one.isMuted)
              const Icon(Icons.mic_off_outlined),
            if (one.hasTrustSign && one.trust.isWarning)
              Icon(
                Icons.warning_amber_rounded,
                color: PickInk.of(context, palette.danger),
              ),
          ],
        ),
      ),
    );
  }

  // Someone in it

  /// What someone's volume was before it was turned off.
  final _before = <String, double>{};

  Widget _person(String personId) => ListenableBuilder(
    listenable: Listenable.merge([partyNews(_host), _host.settings]),
    builder: (context, _) {
      final one = partyOf(_host)
          .where((one) => one.person.id == personId)
          .firstOrNull;
      if (one == null) {
        return BigCard(
          title: 'They left the call',
          children: [BigRow(name: 'Close', isFirst: true, onSelect: _close)],
        );
      }
      final person = one.person;
      final name = person.name;
      final volumes = _host.volumes;
      final id = person.userId;
      final volume = volumes.of(id);
      void change(double to) {
        volumes
          ..change(id, (to * 20).round() / 20)
          ..keep(id);
        setState(() {});
      }

      final checks = _host.session.codeChecks;
      final canCheck = one.trust.isWarning || checks.checkOf(person) != null;
      return BigCard(
        title: one.name,
        children: [
          BigVolume(
            label: 'Volume for you',
            spoken: 'Volume of $name for you',
            volume: volume,
            most: CallVolumes.loudest,
            isFirst: true,
            onChanged: change,
          ),
          BigRow(
            name: volume == 0 ? 'Hear $name again' : "Don't hear $name",
            about: "$name isn't told",
            icon: volume == 0
                ? Icons.volume_up_outlined
                : Icons.volume_off_outlined,
            colour: context.palette.panel,
            onSelect: () {
              if (volume == 0) return change(_before.remove(id) ?? 1);
              _before[id] = volume;
              change(0);
            },
          ),
          if (checks.code != null && person.deviceKey != null)
            BigRow(
              name: trustWords(checks, person),
              about: one.trust == DeviceTrust.verified
                  ? 'You compared codes with $name before'
                  : one.trust.isWarning
                  ? 'Look closer'
                  : 'Compare codes, to be sure that it is $name',
              icon: one.trust.isWarning
                  ? Icons.warning_amber_rounded
                  : one.trust == DeviceTrust.verified
                  ? Icons.verified_user_outlined
                  : Icons.shield_outlined,
              onSelect: canCheck
                  ? () => unawaited(lookAt(this.context, person))
                  : null,
            ),
        ],
      );
    },
  );

  // A stream

  Widget _picture(WatchPage page) {
    final share = _shareOf(page);
    if (share == null) return const SizedBox.shrink();
    final stream = _host.session.streams.find(share.streamId ?? '');
    return BigWatch(
      key: _watchKey,
      host: _host,
      screen: _screen,
      share: share,
      onSay: stream != null && maySay(_host.session, stream)
          ? () => _open(SayPage(stream.id))
          : null,
      onClose: () {
        _watching.close(share);
        if (_page == page) _close();
      },
      onOther: (step) {
        final all = _watching.state.value.watched;
        if (all.length < 2) return;
        final at = all.indexWhere((one) => one.id == share.id) + step;
        if (at < 0 || at >= all.length) return;
        _watching.prefer(all[at]);
        setState(() => page.shareId = all[at].id);
        _screen.tell();
      },
    );
  }

  String? _sayProblem;

  Widget _say(String streamId) {
    final stream = _host.session.streams.find(streamId);
    Future<void> answer(String words) async {
      final problem = await say(_host.session, stream!, words);
      if (!mounted) return;
      _sayProblem = problem;
      if (problem != null) return setState(() {});
      _watchKey.currentState?.tell('You wrote "$words"');
      if (_page is SayPage) _close();
    }

    return BigCard(
      title: 'Say',
      about: 'It goes into the chat of the stream. Your server can read that.',
      children: [
        if (_sayProblem case final problem?)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: TextStyle(fontSize: 22, color: context.palette.danger),
            ),
          ),
        for (final (index, words) in readyAnswers.indexed)
          BigRow(
            name: words,
            isFirst: index == 0,
            hint: 'Send',
            minHeight: 60,
            onSelect: stream == null ? null : () => unawaited(answer(words)),
          ),
        if (_host.settings.isTv && stream != null)
          BigRow(
            name: 'Write…',
            icon: Icons.edit_outlined,
            hint: 'Type',
            minHeight: 60,
            onSelect: () => _open(WritePage(streamId)),
          ),
      ],
    );
  }

  Widget _write(WritePage page) {
    final stream = _host.session.streams.find(page.streamId);
    Future<void> send() async {
      final words = page.text.text.trim();
      if (words.isEmpty || stream == null) return;
      final problem = await say(_host.session, stream, words);
      if (!mounted) return;
      _sayProblem = problem;
      if (problem != null) return setState(() {});
      _watchKey.currentState?.tell('You wrote "$words"');
      setState(() => _drop((one) => one is SayPage || one == page));
      _screen.tell();
    }

    return BigCard(
      title: 'Write',
      isAtTop: true,
      children: [
        BigField(
          label:
              'It goes into the chat of the stream. Your server can read that.',
          controller: page.text,
          writesAtOnce: true,
          onDone: () => unawaited(send()),
        ),
        if (_sayProblem case final problem?)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: TextStyle(fontSize: 22, color: context.palette.danger),
            ),
          ),
      ],
    );
  }

  // More

  Widget _more() {
    final session = _host.session;
    final settings = _host.settings;
    final call = session.callChannel;
    return BigCard(
      title: 'More',
      children: [
        BigRow(
          name: 'Normal view',
          about: call == null
              ? 'For everything else'
              : 'For everything else. Your call goes on',
          icon: Icons.web_asset,
          isFirst: true,
          onSelect: _toNormal,
        ),
        if (session.servers.length > 1)
          BigRow(
            name: 'Another server',
            about: 'You are on ${session.server?.name ?? 'none'}',
            icon: Icons.grid_view_outlined,
            onSelect: () => _open(ServersPage()),
          ),
        BigRow(
          name: 'Start in big screen mode',
          about: 'On this device, whenever Null9 opens',
          icon: Icons.sports_esports_outlined,
          label:
              'Start in big screen mode, on this device, '
              '${settings.startsInBigScreen ? 'on' : 'off'}',
          hint: 'Change',
          end: Text(
            settings.startsInBigScreen ? 'On' : 'Off',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          onSelect: () {
            settings.startsInBigScreen = !settings.startsInBigScreen;
            setState(() {});
          },
        ),
        if (settings.isTv)
          BigRow(
            name: 'Sign out',
            about: 'You are ${session.account.displayName}',
            icon: Icons.logout,
            onSelect: _host.signOut,
          )
        else
          BigRow(
            name: 'Close Null9',
            about: call == null ? null : 'This also leaves ${call.name}',
            icon: Icons.logout,
            onSelect: () => unawaited(
              ServicesBinding.instance.exitApplication(AppExitType.cancelable),
            ),
          ),
        if (settings.isTv) const _Version(),
      ],
    );
  }

  Widget _servers() {
    final session = _host.session;
    return BigCard(
      title: 'Another server',
      children: [
        for (final server in session.servers)
          BigRow(
            name: server.name,
            about: server.id == session.serverId ? 'You are here' : null,
            icon: Icons.dns_outlined,
            isFirst: server.id == session.serverId,
            onSelect: () {
              setState(() => _drop((page) => page != _pages.first));
              _lookedAt = null;
              session.selectServer(server.id);
              _screen.tell();
            },
          ),
      ],
    );
  }
}

/// Which Null9 this is.
class _Version extends StatefulWidget {
  const _Version();

  @override
  State<_Version> createState() => _VersionState();
}

class _VersionState extends State<_Version> {
  final _notes = loadPatchNotes();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _notes,
    builder: (context, notes) => Text(
      'Null9 ${notes.data?.first.version ?? ''}',
      style: TextStyle(fontSize: 20, color: context.palette.muted),
    ),
  );
}

class _Live extends StatelessWidget {
  const _Live();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(
      color: context.palette.accent,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      'Live',
      style: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.bold,
        color: context.palette.onAccent,
      ),
    ),
  );
}

/// Dark over a page that a card or a message stands on.
class _Dim extends StatelessWidget {
  const _Dim({required this.isDim, required this.child});

  final bool isDim;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (isDim)
        ModalBarrier(
          dismissible: false,
          color: Colors.black.withValues(alpha: 0.6),
        ),
    ],
  );
}

/// Rows that scroll with the selection, and say how many are below.
class _BigList extends StatefulWidget {
  const _BigList({required this.children, this.moreBelow});

  final List<Widget> children;

  /// How many of what the page is about are in the height that is left. Null says only that
  /// there is more.
  final int Function(double left)? moreBelow;

  @override
  State<_BigList> createState() => _BigListState();
}

class _BigListState extends State<_BigList> {
  double _left = 0;

  bool _look(ScrollMetrics metrics) {
    if (metrics.extentAfter != _left) {
      setState(() => _left = metrics.extentAfter);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final hasMore = _left > 30;
    final count = widget.moreBelow?.call(_left);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (news) => _look(news.metrics),
            child: NotificationListener<ScrollNotification>(
              onNotification: (news) => _look(news.metrics),
              child: SingleChildScrollView(
                // Room for the second line around the selection.
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: widget.children,
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: 28,
          child: hasMore
              ? Center(
                  child: Text(
                    count == null ? 'More below' : '$count more below',
                    style: TextStyle(
                      fontSize: 20,
                      color: context.palette.muted,
                    ),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

/// How loud something is. Left and right change it.
class BigVolume extends StatelessWidget {
  const BigVolume({
    super.key,
    required this.label,
    required this.spoken,
    required this.volume,
    required this.most,
    required this.onChanged,
    this.isFirst = false,
  });

  static const step = 0.05;

  final String label;
  final String spoken;
  final double volume;
  final double most;
  final ValueChanged<double> onChanged;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final percent = '${(volume * 100).round()}%';
    return Pick(
      label: spoken,
      value: percent,
      isFirst: isFirst,
      onTurn: (way) => onChanged((volume + way * step).clamp(0, most)),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
      child: Builder(
        builder: (context) {
          final ink = PickInk.of(context, context.palette.text);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text(percent),
                ],
              ),
              Container(
                height: 14,
                decoration: BoxDecoration(
                  border: Border.all(color: ink, width: 2),
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: (volume / most).clamp(0, 1).toDouble(),
                  child: ColoredBox(color: ink, child: const SizedBox.expand()),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
