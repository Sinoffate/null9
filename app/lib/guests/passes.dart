import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/names.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../two_factor/qr_picture.dart';
import 'guest_mark.dart';
import 'models.dart';

/// Which calls this person may bring guests into.
extension InvitingGuests on Session {
  bool mayInviteGuests(Channel channel) =>
      triesLater &&
      channel.kind == ChannelKind.voice &&
      channel.may('invite_guests') &&
      channel.may('connect');

  List<Channel> get channelsForGuests => [
    for (final channel in server?.channels ?? const <Channel>[])
      if (mayInviteGuests(channel)) channel,
  ];
}

String _people(int count) => count == 1 ? '1 person' : '$count people';

/// "today at 23:20", "tomorrow at 9:00".
String _momentInWords(BuildContext context, DateTime time) {
  final clock = TimeOfDay.fromDateTime(time).format(context);
  return DateUtils.isSameDay(time, DateTime.now())
      ? 'today at $clock'
      : 'tomorrow at $clock';
}

String _capital(String text) => text[0].toUpperCase() + text.substring(1);

/// How long a new pass lasts.
sealed class _End {
  const _End();
  DateTime from(DateTime now);
}

class _After extends _End {
  const _After(this.hours);
  final int hours;
  @override
  DateTime from(DateTime now) => now.add(Duration(hours: hours));
}

/// The next time that a clock shows this, which is less than a day away.
class _AtTime extends _End {
  const _AtTime(this.time);
  final TimeOfDay time;
  @override
  DateTime from(DateTime now) {
    final today = DateTime(
      now.year,
      now.month,
      now.day,
      time.hour,
      time.minute,
    );
    return today.isAfter(now)
        ? today
        : DateTime(now.year, now.month, now.day + 1, time.hour, time.minute);
  }
}

/// Makes a guest pass, and then shows it.
class PassMaker extends StatefulWidget {
  const PassMaker({
    super.key,
    required this.session,
    this.channel,
    this.above = const [],
    this.onCancel,
    this.onShowOpen,
  });

  final Session session;

  /// The channel to choose at first. Otherwise that of the person's own call.
  final Channel? channel;

  /// Stands above the choices, and goes away with them.
  final List<Widget> above;
  final VoidCallback? onCancel;

  /// Leads to the list of open passes. Null if this stands beside it already.
  final VoidCallback? onShowOpen;

  @override
  State<PassMaker> createState() => _PassMakerState();
}

class _PassMakerState extends State<PassMaker> {
  late final _serverId = widget.session.serverId;
  late String? _channelId = _first();
  _End _end = const _After(4);
  int _uses = 1;
  bool _maySpeak = true;
  bool _isBusy = false;
  ApiException? _problem;
  ({Channel channel, NewGuestPass pass})? _made;

  Session get _session => widget.session;

  String? _first() {
    final all = _session.channelsForGuests;
    for (final wanted in [widget.channel?.id, _session.callChannel?.id]) {
      if (all.any((one) => one.id == wanted)) return wanted;
    }
    return all.firstOrNull?.id;
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_end.from(now)),
      helpText: 'The pass ends at',
    );
    if (time != null && mounted) setState(() => _end = _AtTime(time));
  }

  Future<void> _make(Channel channel) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final now = DateTime.now();
    final minutes = (_end.from(now).difference(now).inSeconds / 60).round();
    try {
      final pass = await _session.api.permissions.makeGuestPass(
        channel.id,
        minutes: minutes.clamp(1, GuestPass.longest.inMinutes),
        maxUses: _uses,
        maySpeak: _maySpeak,
      );
      _made = (channel: channel, pass: pass);
    } on ApiException catch (error) {
      _problem = error;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) => switch (_made) {
      final made? => _PassCard(
        key: ValueKey(made.pass.pass.id),
        session: _session,
        channel: made.channel,
        made: made.pass,
        onAnother: () => setState(() => _made = null),
        onDone: widget.onCancel,
      ),
      null => _form(context),
    },
  );

  Widget _form(BuildContext context) {
    final palette = context.palette;
    final channels = _session.serverId == _serverId
        ? _session.channelsForGuests
        : const <Channel>[];
    final channel =
        channels.where((one) => one.id == _channelId).firstOrNull ??
        channels.firstOrNull;
    if (channel == null) {
      return const Text("You can't bring guests into a call here now.");
    }
    final ends = _end.from(DateTime.now());
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    const bold = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        ...widget.above,
        DropdownButtonFormField<String>(
          key: ValueKey((channel.id, channels.length)),
          initialValue: channel.id,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Voice channel'),
          items: [
            for (final one in channels)
              DropdownMenuItem(
                value: one.id,
                child: Text(one.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) => setState(() => _channelId = id),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            const Text('The pass ends'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final hours in const [1, 4, 24])
                  _Choice(
                    text: hours == 1 ? 'In 1 hour' : 'In $hours hours',
                    isChosen: switch (_end) {
                      _After(hours: final chosen) => chosen == hours,
                      _AtTime() => false,
                    },
                    onPressed: () => setState(() => _end = _After(hours)),
                  ),
                _Choice(
                  text: 'At a time…',
                  isChosen: _end is _AtTime,
                  onPressed: () => unawaited(_pickTime()),
                ),
              ],
            ),
            Text(
              '${_capital(_momentInWords(context, ends))}. 24 hours is the most',
              style: muted,
            ),
          ],
        ),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('For how many people', style: bold),
                  Text(
                    'Up to ${GuestPass.mostUses}. Whoever opens the link first '
                    'gets in',
                    style: muted,
                  ),
                ],
              ),
            ),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: palette.muted),
                borderRadius: palette.corners,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'One less',
                    onPressed: _uses == 1
                        ? null
                        : () => setState(() => _uses--),
                    icon: const Icon(Icons.remove),
                  ),
                  Semantics(
                    liveRegion: true,
                    label: _people(_uses),
                    excludeSemantics: true,
                    child: SizedBox(
                      width: MediaQuery.textScalerOf(context).scale(24),
                      child: Text(
                        '$_uses',
                        textAlign: TextAlign.center,
                        style: bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'One more',
                    onPressed: _uses == GuestPass.mostUses
                        ? null
                        : () => setState(() => _uses++),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
          ],
        ),
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('They may speak', style: bold),
            subtitle: Text(
              'Only while you may speak there yourself',
              style: muted,
            ),
            value: _maySpeak,
            onChanged: (may) => setState(() => _maySpeak = may),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(guestIcon, size: 20, color: palette.muted),
            Expanded(
              child: Text(
                'They hear this call and see what is shared in it, and nothing '
                'else on ${_session.server?.name ?? 'the server'}. Everyone in '
                'the call sees that they are your guest.',
                style: TextStyle(color: palette.muted),
              ),
            ),
          ],
        ),
        if (_problem case final problem?) _note(problem, channel),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 10,
          children: [
            if (widget.onCancel case final cancel?)
              OutlinedButton(onPressed: cancel, child: const Text('Cancel')),
            FilledButton(
              onPressed: _isBusy ? null : () => _make(channel),
              child: const Text('Make the pass'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _note(
    ApiException problem,
    Channel channel,
  ) => switch (problem.problem) {
    ApiProblem.guestsOff => const Note(
      icon: Icons.info_outline,
      title: 'No guests here.',
      text: 'The host of this machine turned guests off.',
    ),
    ApiProblem.conflict => Note(
      title: 'No more passes for now.',
      text:
          '50 are open on ${_session.server?.name ?? 'this server'}. End one '
          'that nobody needs.',
      isBelow: true,
      action: switch (widget.onShowOpen) {
        final show? => OutlinedButton(
          onPressed: show,
          child: const Text('Show the open ones'),
        ),
        null => null,
      },
    ),
    ApiProblem.offline => Note(
      title: 'The pass was not made.',
      text: 'Check your connection.',
      action: OutlinedButton(
        onPressed: _isBusy ? null : () => _make(channel),
        child: const Text('Try again'),
      ),
    ),
    _ => Problem(problemText(_session, problem)),
  };
}

/// One of a few things to choose from, side by side.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.text,
    required this.isChosen,
    required this.onPressed,
  });

  final String text;
  final bool isChosen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: isChosen,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          side: isChosen ? BorderSide(width: 2, color: palette.warning) : null,
        ),
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (isChosen) const Icon(Icons.check, size: 18),
            Flexible(child: Text(text)),
          ],
        ),
      ),
    );
  }
}

enum _Fate { works, used, ended }

/// A new pass, as a picture for the camera of a phone and as a link. It goes away once the
/// pass is used up or has ended.
class _PassCard extends StatefulWidget {
  const _PassCard({
    super.key,
    required this.session,
    required this.channel,
    required this.made,
    required this.onAnother,
    this.onDone,
  });

  final Session session;
  final Channel channel;
  final NewGuestPass made;
  final VoidCallback onAnother;
  final VoidCallback? onDone;

  @override
  State<_PassCard> createState() => _PassCardState();
}

class _PassCardState extends State<_PassCard> {
  late GuestPass _pass = widget.made.pass;
  _Fate _fate = _Fate.works;
  Timer? _end;
  late Set<String> _seen;

  Session get _session => widget.session;
  String get _link => GuestLink(_session.address, widget.made.code).link;

  /// Changes when a guest comes or goes.
  Set<String> get _guests => {
    for (final id in _session.callers(widget.channel.id).keys)
      if (_session.guestSignOf(id) != null) id,
  };

  @override
  void initState() {
    super.initState();
    _seen = _guests;
    _session.addListener(_follow);
    _end = Timer(_pass.expiresAt.difference(DateTime.now()), () {
      setState(() => _fate = _Fate.ended);
    });
  }

  @override
  void dispose() {
    _session.removeListener(_follow);
    _end?.cancel();
    super.dispose();
  }

  void _follow() {
    final now = _guests;
    if (now.length == _seen.length && now.containsAll(_seen)) return;
    _seen = now;
    unawaited(_look());
  }

  Future<void> _look() async {
    final List<GuestPass> passes;
    try {
      passes = await _session.api.permissions.guestPasses(widget.channel.id);
    } on ApiException {
      // It is asked again with the next guest.
      return;
    }
    if (!mounted || _fate == _Fate.ended) return;
    final pass = passes.where((one) => one.id == _pass.id).firstOrNull;
    setState(() {
      if (pass == null) {
        // One that was used up is gone once its guests are.
        _fate = _pass.isUsedUp ? _Fate.used : _Fate.ended;
        _pass = GuestPass(
          id: _pass.id,
          madeBy: _pass.madeBy,
          expiresAt: _pass.expiresAt,
          maxUses: _pass.maxUses,
          uses: _pass.uses,
        );
      } else {
        _pass = pass;
        if (pass.isUsedUp) _fate = _Fate.used;
      }
    });
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: _link));
    messenger?.showSnackBar(const SnackBar(content: Text('Link copied.')));
  }

  Future<void> _endIt() async {
    if (await endPass(context, _session, widget.channel, _pass) && mounted) {
      setState(() => _fate = _Fate.ended);
    }
  }

  Widget _over(BuildContext context) {
    final isUsed = _fate == _Fate.used;
    final (title, text) = !isUsed
        ? ('This pass has ended', 'Nobody can come in with it any more.')
        : _pass.guests.isEmpty
        ? ('This pass was used', 'Nobody can come in with it any more.')
        : (
            _pass.guests.length == 1
                ? 'Your guest is in the call'
                : 'Your guests are in the call',
            'The pass was for ${_pass.maxUses == 1 ? 'one person' : _people(_pass.maxUses)}.',
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Icon(
          isUsed ? Icons.check_circle_outline : Icons.schedule,
          size: 48,
          color: context.palette.muted,
        ),
        Semantics(
          liveRegion: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.palette.muted),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(
              onPressed: widget.onAnother,
              child: const Text('Make another'),
            ),
            if (widget.onDone case final done?)
              FilledButton(onPressed: done, child: const Text('Done')),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_fate != _Fate.works) return _over(context);
    final palette = context.palette;
    final server = _session.server?.name ?? 'the server';
    final uses = _pass.maxUses;
    final channel = _session.loadedChannel(widget.channel.id) ?? widget.channel;
    final older = [for (final id in widget.made.olderApps) _session.nameOf(id)];
    Widget line(IconData icon, String text) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Icon(icon, size: 20, color: palette.text),
        Expanded(child: Text(text)),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Text(
          'For ${uses == 1 ? 'one guest' : '$uses guests'} in ${channel.name}',
          style: palette.heading(18),
        ),
        Text(
          'They need Null9, but no account. The link shows where to get it.',
          style: TextStyle(color: palette.muted),
        ),
        Covered(
          what: 'Your guest pass',
          child: Column(
            key: ValueKey(_link),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              QrPicture(
                _link,
                label: 'Picture code of the guest pass',
                size: 224,
              ),
              SelectableText(
                _link,
                style: const TextStyle(
                  fontFamily: Palette.codeFont,
                  fontSize: 16,
                ),
              ),
            ],
          ),
        ),
        if (StreamerScope.hidesDetails(context))
          Text(
            'Whoever sees it first gets in. That includes everyone watching your '
            'stream.',
            style: TextStyle(color: palette.muted),
          ),
        line(
          Icons.schedule,
          'Ends ${_momentInWords(context, _pass.expiresAt)}, for you and for them',
        ),
        line(
          Icons.people_outline,
          'They get in only while someone from $server is in the call',
        ),
        line(
          Icons.info_outline,
          'Send it now. The server keeps no copy of the link, so it cannot be '
          'shown again',
        ),
        if (older.isNotEmpty)
          Note(
            icon: Icons.info_outline,
            title:
                '${listed(older)} ${older.length == 1 ? 'has' : 'have'} an older '
                'Null9.',
            text:
                'There, your guest shows as "Someone", without the mark. An '
                'update helps.',
          ),
        if (_pass.maySpeak && (channel.isMutedHere || !channel.may('speak')))
          const Note(
            icon: Icons.mic_off_outlined,
            title: "Your guests can't speak either.",
            text: 'They speak only while you may.',
          ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(
              onPressed: _endIt,
              child: const Text('End this pass'),
            ),
            OutlinedButton.icon(
              onPressed: _copy,
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy link'),
            ),
            if (widget.onDone case final done?)
              FilledButton(onPressed: done, child: const Text('Done')),
          ],
        ),
      ],
    );
  }
}

/// Ends [pass]. Asks first if someone came with it. Answers whether it ended.
Future<bool> endPass(
  BuildContext context,
  Session session,
  Channel channel,
  GuestPass pass,
) {
  Future<void> end() =>
      session.api.permissions.endGuestPass(channel.id, pass.id);
  final names = [for (final guest in pass.guests) guest.name];
  if (names.isEmpty) return attempt(context, session, end);
  return askFirst(
    context,
    session,
    title: 'End this pass?',
    text:
        '${listed(names)} came with it. ${switch (names.length) {
          1 => '${names.single} is',
          2 => 'Both are',
          _ => 'All of them are',
        }} taken out of ${channel.name}.',
    action: 'End it',
    onAction: end,
  );
}

/// The open passes of the server on screen, on the page of the invites.
class OpenPasses extends StatelessWidget {
  const OpenPasses({super.key, required this.session});

  final Session session;

  static bool isFor(Session session) => _channelsOf(session).isNotEmpty;

  /// Null if the channel or everything about guests is unknown to the server.
  Future<List<GuestPass>?> _of(Channel channel) async {
    try {
      return await session.api.permissions.guestPasses(channel.id);
    } on ApiException catch (error) {
      // An older server has none, and a channel can go away.
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  /// Someone who may manage invites sees those of others, also where they may make none.
  static List<Channel> _channelsOf(Session session) {
    final server = session.server;
    if (server == null || !session.triesLater) return const [];
    final seesAll = server.permissions.contains('manage_invites');
    return [
      for (final channel in server.channels)
        if (session.mayInviteGuests(channel) ||
            seesAll && channel.kind == ChannelKind.voice)
          channel,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final channels = _channelsOf(session);
    final muted = TextStyle(color: palette.muted);
    return Loaded(
      key: ValueKey(session.serverId),
      load: () async {
        final all = await Future.wait([
          for (final channel in channels) _of(channel),
        ]);
        if (all.every((passes) => passes == null)) return null;
        return [
          for (final (index, passes) in all.indexed)
            for (final pass in passes ?? const <GuestPass>[])
              (channels[index], pass),
        ];
      },
      // With each guest who comes or goes, and not with every message on the server.
      version: [
        for (final channel in channels) ...[
          channel.id,
          for (final id in session.callers(channel.id).keys)
            if (session.guestSignOf(id) != null) id,
        ],
      ].join(' '),
      builder: (context, passes, reload) => passes == null
          // An older server.
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Guest passes', style: palette.heading(20)),
                Text(
                  'Each is for one call and at most 24 hours. Ending one takes its '
                  'guests out.',
                  style: muted,
                ),
                const SizedBox(height: 12),
                if (passes.isEmpty) const Text('No pass is open.'),
                for (final (channel, pass) in passes)
                  PermissionRow(
                    title: '${channel.name}, for ${_people(pass.maxUses)}',
                    detail: [
                      'Open until ${clockText(context, pass.expiresAt)}',
                      switch (pass.uses) {
                        0 => 'Nobody has used it yet',
                        _ when pass.guests.isEmpty =>
                          'Used by ${_people(pass.uses)}, who left',
                        _ =>
                          '${listed([for (final one in pass.guests) one.name])} came '
                              'with it',
                      },
                      pass.madeBy == session.account.id
                          ? 'You made it'
                          : 'Made by ${session.nameOf(pass.madeBy)}',
                    ].join('. '),
                    control: OutlinedButton(
                      onPressed: () async {
                        if (await endPass(context, session, channel, pass)) {
                          await reload();
                        }
                      },
                      child: Text(
                        'End',
                        semanticsLabel: 'End the pass for ${channel.name}',
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  'The log says who made a pass, when it was used and when it ended. It '
                  'never has the name of a guest.',
                  style: muted,
                ),
              ],
            ),
    );
  }
}
