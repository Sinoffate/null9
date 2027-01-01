import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../invites/invite_question.dart';
import '../screens/parts.dart';
import '../screens/bar_tab.dart';
import '../screens/voice_pages.dart';
import '../state/app_model.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../ui/phone_sheet.dart';
import 'guest_layer.dart';
import 'guest_mark.dart';
import 'guest_room.dart';
import 'guest_visit.dart';
import 'guest_words.dart';

/// Everything that someone sees of a guest pass, from its link until its end.
class GuestScreen extends StatefulWidget {
  const GuestScreen({
    super.key,
    required this.app,
    required this.visit,
    required this.call,
    required this.settings,
    required this.sheet,
  });

  final AppModel app;
  final GuestVisit visit;

  /// Null while they are not in the call.
  final GuestCall? call;
  final Settings settings;

  /// Of the call below this page. "Back" closes that first.
  final PhoneSheet sheet;

  @override
  State<GuestScreen> createState() => _GuestScreenState();
}

class _GuestScreenState extends State<GuestScreen> {
  /// It stays while the server is asked again.
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  late VisitProblem? _problem = visit.problem;

  AppModel get app => widget.app;
  GuestVisit get visit => widget.visit;
  Settings get settings => widget.settings;

  @override
  void initState() {
    super.initState();
    visit.addListener(_onVisit);
    _name.addListener(_onName);
  }

  @override
  void dispose() {
    visit.removeListener(_onVisit);
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _onVisit() {
    final before = _problem;
    final now = _problem = visit.problem;
    if (now == before || now != VisitProblem.nameTaken) return;
    // Once the field can be used again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  String _named = '';

  void _onName() {
    if (_name.text == _named) return;
    _named = _name.text;
    visit.changedName();
    setState(() {});
  }

  bool get _mayJoin =>
      _name.text.trim().isNotEmpty && visit.step == VisitStep.offered;

  void _join() {
    if (_mayJoin) unawaited(visit.join(_name.text));
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
    final isIn = visit.step == VisitStep.inCall && call != null;
    return Scaffold(
      body: Column(
        children: [
          // A phone keeps the room, and has nothing here without servers.
          if (!isPhone || app.session != null)
            _TopBar(
              app: app,
              visit: visit,
              settings: settings,
              isPhone: isPhone,
            )
          else
            SizedBox(height: MediaQuery.paddingOf(context).top),
          Expanded(
            child: isIn
                ? GuestRoom(
                    key: ObjectKey(call),
                    visit: visit,
                    call: call,
                    settings: settings,
                    isPhone: isPhone,
                  )
                : _page(context, isPhone: isPhone),
          ),
        ],
      ),
    );
  }

  Widget _page(BuildContext context, {required bool isPhone}) {
    final (child, buttons) = _content(context);
    // Leaving a page that only asks changes nothing.
    final mayGoBack = visit.stay == null;
    return PopScope(
      canPop: !mayGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (widget.sheet.isOpen) return widget.sheet.close();
        if (visit.step != VisitStep.joining) app.closeVisit();
      },
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: isPhone && !hasLargeText(context)
                        ? child
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 20,
                            children: [
                              child,
                              Wrap(
                                alignment: visit.isOver
                                    ? WrapAlignment.center
                                    : WrapAlignment.end,
                                spacing: 10,
                                runSpacing: 10,
                                children: buttons,
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
            // In reach of a thumb, also while the keyboard is open.
            if (isPhone && !hasLargeText(context))
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: context.palette.line)),
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    for (final button in buttons) Expanded(child: button),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// What the page says, and its buttons.
  (Widget, List<Widget>) _content(BuildContext context) {
    final close = OutlinedButton(
      onPressed: app.closeVisit,
      child: const Text('Close'),
    );
    // Using a pass can't be taken back, and the answer is a moment away.
    final notNow = OutlinedButton(
      onPressed: visit.step == VisitStep.joining ? null : app.closeVisit,
      child: const Text('Not now'),
    );
    final tryAgain = FilledButton(
      onPressed: () => unawaited(visit.goOn()),
      child: const Text('Try again'),
    );
    final offer = visit.offer;
    final address = StreamerScope.hidesDetails(context)
        ? 'The server'
        : '${visit.address}';
    if (visit.isOver) {
      final (:title, :text) = wordsAfter(context, visit);
      return (
        _Message(title: title, text: text, takesFocus: true),
        [FilledButton(onPressed: app.closeVisit, child: const Text('Close'))],
      );
    }
    switch (visit.problem) {
      case VisitProblem.notValid:
        return (
          const _Message(
            title: "This guest pass doesn't work",
            text:
                'It was used, it has ended, or the link is not complete. Ask '
                'whoever sent it for a new one.',
          ),
          [close],
        );
      case VisitProblem.noGuests:
        return (
          const _Message(
            icon: Icons.dns_outlined,
            title: "This server can't take guests",
            text: 'Ask whoever sent the link for an invite.',
          ),
          [close],
        );
      case VisitProblem.tooOften:
        return (
          const _Message(
            icon: Icons.schedule,
            title: 'Too many tries',
            text: 'Wait a few minutes. Then try your link again.',
          ),
          [close],
        );
      case VisitProblem.notReached:
        return (
          _Message(
            icon: Icons.warning_amber_rounded,
            title: '$address does not answer',
            text: 'The link is kept here until you close this.',
          ),
          [close, tryAgain],
        );
      case VisitProblem.refused when offer == null:
        return (
          _Message(
            icon: Icons.warning_amber_rounded,
            title: '$address does not let you in',
            text: visit.problemText ?? '',
          ),
          [close, tryAgain],
        );
      case VisitProblem.isFull:
        return (
          _Message(
            icon: Icons.people_outline,
            title: 'The call has no room for more guests',
            text:
                'Try again when one of them has left. Your pass still works '
                'until ${clockText(context, offer!.expiresAt)}.',
          ),
          [close, tryAgain],
        );
      case VisitProblem.nobodyThere ||
          VisitProblem.nameTaken ||
          VisitProblem.refused ||
          null:
        break;
    }
    if (visit.step == VisitStep.waiting) {
      final (:title, :text) = wordsAfter(context, visit);
      return (
        _Message(title: title, text: text),
        [
          OutlinedButton(
            onPressed: () => unawaited(visit.leave()),
            child: const Text('Leave it'),
          ),
          FilledButton(
            onPressed: () => unawaited(visit.goBack()),
            child: const Text('Go back'),
          ),
        ],
      );
    }
    if (offer == null) {
      final isAsking = visit.step == VisitStep.asking;
      return (
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 20,
          children: [
            const PageHeading(
              'Join a call as a guest?',
              size: 26,
              takesFocus: true,
            ),
            InviteAddress(
              StreamerScope.hidesDetails(context)
                  ? visit.address == app.session?.address
                        ? 'Your own address'
                        : 'Another address'
                  : '${visit.address}',
              about: 'The address in the guest pass',
            ),
            const Text(
              'Null9 contacts this server once you go on. It then sees your '
              'internet address. Only go on if you know who sent you the link.',
              style: TextStyle(fontSize: 16, height: 1.5),
            ),
          ],
        ),
        [
          notNow,
          FilledButton(
            onPressed: isAsking ? () => unawaited(visit.goOn()) : null,
            child: Text(isAsking ? 'Go on' : 'Looking for the server…'),
          ),
        ],
      );
    }
    if (_ownChannel case final channel?) {
      return (
        _Message(
          icon: Icons.check_circle_outline,
          title: 'You are on ${offer.serverName} already',
          text:
              'You need no guest pass. Join ${offer.channelName} as yourself.',
        ),
        [
          close,
          FilledButton.icon(
            onPressed: () {
              final session = app.session!;
              app.closeVisit();
              session
                ..selectServer(channel.serverId)
                ..selectChannel(channel.channelId);
            },
            icon: const Icon(Icons.volume_up_outlined),
            label: Text('Open ${offer.channelName}'),
          ),
        ],
      );
    }
    if (visit.problem == VisitProblem.nobodyThere) {
      return (
        _Message(
          icon: Icons.people_outline,
          title: 'Nobody is there yet',
          text:
              'You can come in once someone from ${offer.serverName} is in '
              '${offer.channelName}. Null9 looks again every few seconds.',
        ),
        [close],
      );
    }
    final leaves = _leaves;
    return (
      _JoinPage(
        visit: visit,
        name: _name,
        focus: _nameFocus,
        leaves: leaves,
        onJoin: _join,
      ),
      [
        notNow,
        FilledButton.icon(
          onPressed: _mayJoin ? _join : null,
          icon: const Icon(Icons.volume_up_outlined),
          label: Text(
            visit.step != VisitStep.offered
                ? 'Joining…'
                : leaves == null
                ? 'Join the call'
                : 'Leave it and join',
          ),
        ),
      ],
    );
  }

  /// What this person is in the middle of, and what joining does to it. Null for nothing.
  (String, String)? get _leaves {
    final other = app.visit;
    if (other != null && other != visit && other.step == VisitStep.inCall) {
      return (
        'You are a guest in ${other.stay!.channelName}.',
        'Joining leaves that call, and your pass for it is used up.',
      );
    }
    final session = app.session;
    if (session?.callChannel case final channel?) {
      final server = session!.servers
          .where((one) => one.id == session.callServerId)
          .firstOrNull;
      return (
        'You are in ${channel.name}'
            '${server == null ? '' : ' on ${server.name}'}.',
        'Joining as a guest leaves that call.',
      );
    }
    return app.voice.calls.streaming.state.value.isOn
        ? ('You are streaming.', 'Joining as a guest ends your stream.')
        : null;
  }

  /// The channel of the pass, where this person is on the server themselves.
  ({String serverId, String channelId})? get _ownChannel {
    final session = app.session;
    final offer = visit.offer;
    if (session == null || offer == null || session.address != visit.address) {
      return null;
    }
    final server = session.server;
    if (server == null || server.name != offer.serverName) return null;
    final channel = server.channels
        .where(
          (one) =>
              one.kind == ChannelKind.voice && one.name == offer.channelName,
        )
        .firstOrNull;
    return channel == null
        ? null
        : (serverId: server.id, channelId: channel.id);
  }
}

/// One thing to say, in the middle of the page.
class _Message extends StatelessWidget {
  const _Message({
    required this.title,
    required this.text,
    this.icon = guestIcon,
    this.takesFocus = false,
  });

  final IconData icon;
  final String title;
  final String text;
  final bool takesFocus;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: takesFocus,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Icon(icon, size: 32, color: palette.text),
          PageHeading(title, key: ValueKey(title), takesFocus: takesFocus),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, height: 1.5, color: palette.muted),
          ),
        ],
      ),
    );
  }
}

/// What the pass is for, and the name of whoever uses it.
class _JoinPage extends StatelessWidget {
  const _JoinPage({
    required this.visit,
    required this.name,
    required this.focus,
    required this.leaves,
    required this.onJoin,
  });

  final GuestVisit visit;
  final TextEditingController name;
  final FocusNode focus;
  final (String, String)? leaves;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final offer = visit.offer!;
    final hidesHost = StreamerScope.hidesDetails(context);
    final host = offer.host;
    final day = DateUtils.isSameDay(offer.expiresAt, DateTime.now())
        ? 'today'
        : 'tomorrow';
    final at = TimeOfDay.fromDateTime(offer.expiresAt).format(context);
    final refusal = switch (visit.problem) {
      VisitProblem.nameTaken => 'This name is in use here. Choose another one.',
      VisitProblem.refused => visit.problemText,
      _ => null,
    };
    Widget line(IconData icon, InlineSpan title, String detail) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        Icon(icon, size: 20, color: palette.muted),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text.rich(title, style: const TextStyle(fontSize: 16)),
              Text(
                detail,
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ],
          ),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        const PageHeading('Join a call as a guest', size: 26, takesFocus: true),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: palette.corners,
          ),
          child: Column(
            spacing: 14,
            children: [
              line(
                Icons.volume_up_outlined,
                TextSpan(
                  children: [
                    TextSpan(
                      text: offer.channelName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    TextSpan(text: ' on ${offer.serverName}'),
                  ],
                ),
                '${offer.madeBy} invites you. You need no account',
              ),
              line(
                Icons.schedule,
                TextSpan(text: 'Until $at $day'),
                'Then you are out, and the server forgets your name',
              ),
              line(
                Icons.headset_outlined,
                TextSpan(
                  text: offer.maySpeak
                      ? 'You hear the call, can speak, and see what is shared'
                      : 'You hear the call and see what is shared',
                ),
                'No messages, no other channels.'
                '${offer.maySpeak ? ' Your microphone is off at first' : ''}',
              ),
              line(
                Icons.circle_outlined,
                const TextSpan(text: 'People in the call can record it'),
                'A sign shows when someone does',
              ),
              line(
                Icons.home_outlined,
                TextSpan(
                  text: switch ((host.name, hidesHost ? null : host.contact)) {
                    (null, null) => 'This server does not say who runs it',
                    (final name?, null) => 'Run by $name',
                    (null, final contact?) => 'Contact: $contact',
                    (final name?, final contact?) => 'Run by $name, $contact',
                  },
                ),
                '${switch (host.youngestAge) {
                  final age? => 'For people from $age years on',
                  null => 'It does not give a youngest age',
                }}. They can\'t hear calls',
              ),
              if (host.privacy case final address? when !hidesHost)
                line(
                  Icons.privacy_tip_outlined,
                  const TextSpan(text: 'Privacy notice'),
                  '$address',
                ),
            ],
          ),
        ),
        LabelledField(
          label: 'Your name in this call',
          help: 'Everyone sees "Guest of ${offer.madeBy}" beside it',
          controller: name,
          focusNode: focus,
          isEnabled: visit.step == VisitStep.offered,
          onSubmitted: onJoin,
        ),
        if (refusal != null) Problem(refusal),
        if (offer.isRecorded)
          Semantics(
            container: true,
            liveRegion: true,
            child: Row(
              spacing: 10,
              children: [
                Icon(Icons.stop, size: 20, color: palette.danger),
                Expanded(
                  child: Text(
                    'Someone in the call is recording now',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: palette.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (leaves case (final what, final loses)?)
          Note(icon: guestIcon, title: what, text: loses),
      ],
    );
  }
}

/// The servers of this person, the pass, and the settings that a guest needs.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.app,
    required this.visit,
    required this.settings,
    required this.isPhone,
  });

  final AppModel app;
  final GuestVisit visit;
  final Settings settings;
  final bool isPhone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final session = app.session;
    final channelName = visit.stay?.channelName ?? visit.offer?.channelName;
    return Material(
      color: palette.bar,
      child: Padding(
        padding: EdgeInsets.only(
          top: palette.barTop + MediaQuery.paddingOf(context).top,
          left: 18,
          right: 8,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: palette.tabHeight),
          child: Row(
            children: [
              if (!isPhone) ...[
                const Mark(width: 44),
                const SizedBox(width: 20),
              ],
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final server
                          in session?.servers ?? const <ServerSummary>[])
                        BarTab(
                          text: server.name,
                          label: '${server.name}, server',
                          hasUnread: session!.hasUnread(server.id),
                          onTap: () {
                            session.selectServer(server.id);
                            app.showVisit(isOpen: false);
                          },
                        ),
                      if (session != null || visit.stay != null)
                        BarTab(
                          icon: guestIcon,
                          text: channelName ?? 'Guest pass',
                          label: channelName == null
                              ? 'Guest pass'
                              : '$channelName, as a guest',
                          isOpen: true,
                          onTap: () {},
                        ),
                    ],
                  ),
                ),
              ),
              // Whoever is signed in has all of the settings beside their servers.
              if (session == null && visit.step == VisitStep.inCall)
                IconButton(
                  tooltip: 'Voice and sound',
                  color: palette.listText,
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Voice and sound'),
                      content: SizedBox(
                        width: 640,
                        child: SoundPage(settings: settings),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                  icon: const Icon(Icons.settings_outlined),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
