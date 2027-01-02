import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart' show namesInWords;
import '../screens/join_call.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'knocks.dart';

const knockIcon = Icons.sensor_door_outlined;

/// Says that the page of a channel is about knocking, and not the usual way in.
bool hasDoor(Session session, Channel channel) =>
    session.knocks.reasonAt(channel) != null;

/// The page of a channel that this person can't just join, but can knock on.
class KnockDoor extends StatefulWidget {
  const KnockDoor({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<KnockDoor> createState() => _KnockDoorState();
}

class _KnockDoorState extends State<KnockDoor> {
  static const _longest = 100;

  final _words = TextEditingController();

  Session get _session => widget.session;
  Channel get _channel => widget.channel;
  Knocks get _knocks => _session.knocks;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _knock() async {
    final words = _words.text.trim();
    await _knocks.knock(_channel, words);
    if (mounted && _knocks.problemAt(_channel.id) == null) _words.clear();
  }

  Widget _knockButton({bool isEnabled = true}) => FilledButton.icon(
    onPressed: isEnabled && !_knocks.isAsking ? _knock : null,
    icon: const Icon(knockIcon),
    label: const Text('Knock'),
  );

  Widget _form(KnockReason reason, int inside) => _Card(
    icon: knockIcon,
    title: switch (reason) {
      KnockReason.mayNotJoin => 'You may not join ${_channel.name}',
      KnockReason.isFull => '${_channel.name} is full',
    },
    text: switch (reason) {
      _ when inside == 0 =>
        'Nobody is in there. You can knock when someone is.',
      KnockReason.mayNotJoin =>
        '${_whoIsInside()} in there. You can knock and ask to come in.',
      KnockReason.isFull =>
        '$inside of ${_channel.temporary!.maxPeople} people are in there. If '
            'someone lets you in, there is room for you too.',
    },
    actions: [_knockButton(isEnabled: inside > 0)],
    child: inside == 0
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              TextField(
                controller: _words,
                // The server counts characters in another way than people do.
                inputFormatters: [
                  LengthLimitingTextInputFormatter(_longest),
                  TextInputFormatter.withFunction(
                    (old, now) => now.text.runes.length > _longest ? old : now,
                  ),
                ],
                onSubmitted: (_) => unawaited(_knock()),
                decoration: const InputDecoration(
                  labelText: 'A few words, if you like',
                  helperText:
                      'The people inside can read this, and whoever runs this '
                      'server.',
                  helperMaxLines: 3,
                ),
              ),
              if (_knocks.problemAt(_channel.id) case final problem?)
                Problem(problem),
            ],
          ),
  );

  String _whoIsInside() {
    final ids = _session.callers(_channel.id).keys.toList();
    final names = [
      for (final id in ids.take(ids.length > 3 ? 2 : 3)) _session.nameOf(id),
      if (ids.length > 3) '${ids.length - 2} more',
    ];
    return '${namesInWords(names)} ${ids.length == 1 ? 'is' : 'are'}';
  }

  List<String> get _recorders => [
    for (final MapEntry(key: id, value: caller)
        in _session.callers(_channel.id).entries)
      if (caller.isRecording) _session.nameOf(id),
  ];

  Widget _letIn(OwnKnock own, KnockReason reason) {
    final other = _session.callChannel;
    final isJoining = _session.isJoining(_channel);
    final recorders = _recorders;
    return _Card(
      icon: knockIcon,
      title: '${own.by} let you in',
      text: [
        if (reason == KnockReason.mayNotJoin)
          'You can stay until you leave or the call ends.'
        else
          'There is room for you now.',
        'You have 2 minutes to join, and your microphone starts off.',
        if (other != null) 'You are in ${other.name} now, and would leave it.',
      ].join(' '),
      left: own.left,
      actions: [
        TextButton(
          onPressed: isJoining ? null : _knocks.takeBack,
          child: const Text('No, thanks'),
        ),
        FilledButton.icon(
          onPressed: isJoining
              ? null
              : () => joinCall(context, _session, _channel, isMuted: true),
          icon: const Icon(Icons.volume_up_outlined),
          label: Text(isJoining ? 'Joining…' : 'Join'),
        ),
      ],
      child: recorders.isEmpty
          ? null
          : Note(
              icon: Icons.radio_button_checked,
              text:
                  '${namesInWords(recorders)} '
                  '${recorders.length == 1 ? 'is' : 'are'} recording this call.',
            ),
    );
  }

  Widget _waiting(OwnKnock own) => ValueListenableBuilder(
    valueListenable: _session.liveStatus,
    builder: (context, live, _) => _Card(
      icon: knockIcon,
      title: live.isConnected
          ? 'You knocked on ${_channel.name}'
          : 'Reconnecting',
      text: live.isConnected
          ? 'The people inside can let you in for the next 2 minutes.'
          : 'Your knock still stands if this takes less than 2 minutes.',
      left: own.left,
      actions: [
        if (live.isConnected)
          OutlinedButton(
            onPressed: _knocks.takeBack,
            child: const Text('Take it back'),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _knocks]),
    builder: (context, _) {
      final reason = _knocks.reasonAt(_channel);
      if (reason == null) return const SizedBox.shrink();
      final own = _knocks.ownAt(_channel.id);
      final inside = _session.callers(_channel.id).length;
      final close = [
        OutlinedButton(onPressed: _knocks.takeBack, child: const Text('Close')),
      ];
      return switch (own?.phase) {
        null => _form(reason, inside),
        KnockPhase.waiting => _waiting(own!),
        KnockPhase.letIn => _letIn(own!, reason),
        KnockPhase.unanswered => ValueListenableBuilder(
          valueListenable: own!.left!,
          builder: (context, seconds, _) {
            final minutes = (seconds / 60).ceil();
            return _Card(
              icon: knockIcon,
              title: 'Nobody could let you in just now',
              text:
                  'You can knock again in '
                  '${minutes == 1 ? 'a minute' : '$minutes minutes'}.',
              actions: [_knockButton(isEnabled: false)],
            );
          },
        ),
        KnockPhase.tooLate => _Card(
          icon: Icons.info_outline,
          title: 'You can no longer join',
          text: 'You had 2 minutes to join. You can knock again.',
          actions: close,
        ),
        KnockPhase.callOver => _Card(
          icon: Icons.info_outline,
          title: 'You can no longer join',
          text: 'The call in ${_channel.name} is over.',
          actions: close,
        ),
        // Once the others are gone too, there is nobody to knock for.
        KnockPhase.left when inside == 0 => _form(reason, inside),
        KnockPhase.left => _Card(
          icon: knockIcon,
          title: 'You left ${_channel.name}',
          text: 'You were let in for that visit. Knock again to come back.',
          actions: [_knockButton()],
          child: switch (_knocks.problemAt(_channel.id)) {
            final problem? => Problem(problem),
            null => null,
          },
        ),
      };
    },
  );
}

/// What the page of a channel says about knocking, with what can be done.
class _Card extends StatelessWidget {
  const _Card({
    required this.icon,
    required this.title,
    required this.text,
    required this.actions,
    this.left,
    this.child,
  });

  final IconData icon;
  final String title;
  final String text;
  final List<Widget> actions;

  /// How much of [OwnKnock.seconds] is left.
  final Countdown? left;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Semantics(
            container: true,
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 14,
              children: [
                Icon(icon, size: 24, color: palette.text),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        text,
                        style: TextStyle(fontSize: 15, color: palette.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (left case final left?)
            // The words above say it once. Every second would be too much to listen to.
            ExcludeSemantics(
              child: ValueListenableBuilder(
                valueListenable: left,
                builder: (_, seconds, _) => LinearProgressIndicator(
                  value: seconds / OwnKnock.seconds,
                  color: palette.muted,
                  backgroundColor: palette.line,
                ),
              ),
            ),
          ?child,
          if (actions.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 12,
              runSpacing: 8,
              children: actions,
            ),
        ],
      ),
    );
  }
}

/// What this person may be told about a knock now. This builds [context] again when
/// streamer mode changes.
KnockTelling knockTelling(BuildContext context) =>
    StreamerScope.maybeOf(context)?.knocks ?? KnockTelling.everything;

/// Who knocks, above the people in the call. It has no height while there is nobody.
class KnocksInCall extends StatefulWidget {
  const KnocksInCall({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<KnocksInCall> createState() => _KnocksInCallState();
}

class _KnocksInCallState extends State<KnocksInCall> {
  static const _most = 3;

  bool _isListOpen = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session.knocks,
    builder: (context, _) {
      final knocks = widget.session.knocks;
      final heard = knocks.heard;
      // Only this page may say who it is while others can see the screen.
      final isHeld = knockTelling(context) == KnockTelling.nothing;
      if (isHeld || !knocks.hasNews) return const SizedBox.shrink();
      final palette = context.palette;
      final isMany = heard.length > _most;
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 760,
          // The people in the call stay in sight.
          maxHeight: MediaQuery.sizeOf(context).height * 0.4,
        ),
        child: Material(
          color: palette.panel,
          borderRadius: palette.corners,
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (knocks.note case final note?) _NoteLine(note),
                if (isMany)
                  _NoteLine(
                    '${heard.length} people knock',
                    action: TextButton(
                      onPressed: () =>
                          setState(() => _isListOpen = !_isListOpen),
                      child: Text(_isListOpen ? 'Hide' : 'Show who'),
                    ),
                  ),
                if (!isMany || _isListOpen)
                  for (final (index, one) in heard.indexed) ...[
                    if (index > 0 || isMany || knocks.note != null)
                      Divider(height: 1, color: palette.line),
                    _KnockRow(
                      key: ValueKey(one.knock.userId),
                      session: widget.session,
                      channel: widget.channel,
                      one: one,
                    ),
                  ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _NoteLine extends StatelessWidget {
  const _NoteLine(this.text, {this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    explicitChildNodes: action != null,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        spacing: 12,
        children: [
          Icon(knockIcon, size: 20, color: context.palette.text),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: context.palette.text,
              ),
            ),
          ),
          ?action,
        ],
      ),
    ),
  );
}

/// What letting someone in means. It says so each time, because in a private channel their
/// roles don't open it.
String _meaning(Session session, Channel channel) {
  final most = channel.temporary?.maxPeople;
  if (most == null) return 'They could stay until they leave or the call ends.';
  final inside = session.callersInCall.length;
  return inside < most
      ? 'They could join now.'
      : '${channel.name} is full, $inside of $most. This makes room for one more.';
}

/// Someone who knocks, in words.
class _KnockWords extends StatelessWidget {
  const _KnockWords({
    required this.session,
    required this.channel,
    required this.one,
    this.isTight = false,
  });

  final Session session;
  final Channel channel;
  final HeardKnock one;

  /// Whether there is little room, as on the panel of the call.
  final bool isTight;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final knock = one.knock;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Text(
            '${knock.name} knocks',
            style: TextStyle(fontWeight: FontWeight.bold, color: palette.text),
          ),
          // Someone could take the name of another person, but not their username.
          if (knock.username.toLowerCase() != knock.name.toLowerCase())
            Text('@${knock.username}', style: small),
          if (knock.message.isNotEmpty)
            Text(
              '“${StreamerScope.safeText(context, knock.message)}”',
              maxLines: isTight ? 3 : null,
              overflow: isTight ? TextOverflow.ellipsis : null,
              style: TextStyle(color: palette.text),
            ),
          if (one.hasFailed)
            Semantics(
              liveRegion: true,
              child: Text(
                'That did not work. Try again.',
                style: TextStyle(fontSize: 14, color: palette.danger),
              ),
            )
          else
            Text(_meaning(session, channel), style: small),
        ],
      ),
    );
  }
}

List<Widget> _answers(Session session, HeardKnock one) {
  final name = one.knock.name;
  final id = one.knock.userId;
  return [
    OutlinedButton(
      onPressed: one.isLetIn ? null : () => session.knocks.notNow(id),
      child: Text('Not now', semanticsLabel: 'Not now for $name'),
    ),
    FilledButton(
      onPressed: one.isLetIn ? null : () => session.knocks.letIn(id),
      child: Text('Let in', semanticsLabel: 'Let $name in'),
    ),
  ];
}

class _KnockRow extends StatelessWidget {
  const _KnockRow({
    super.key,
    required this.session,
    required this.channel,
    required this.one,
  });

  final Session session;
  final Channel channel;
  final HeardKnock one;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final person = Row(
        spacing: 12,
        children: [
          PersonPicture(id: one.knock.userId, name: one.knock.name, size: 38),
          Expanded(
            child: _KnockWords(session: session, channel: channel, one: one),
          ),
        ],
      );
      final answers = Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: _answers(session, one),
      );
      // The app has said that they knock already.
      return Semantics(
        container: true,
        explicitChildNodes: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: box.maxWidth < 480 || hasLargeText(context)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [person, answers],
                )
              : Row(
                  spacing: 16,
                  children: [
                    Expanded(child: person),
                    answers,
                  ],
                ),
        ),
      );
    },
  );
}

/// The first knock on the panel of the call, while its page is not on screen.
class KnockPanel extends StatelessWidget {
  const KnockPanel({
    super.key,
    required this.session,
    required this.channel,
    required this.onOpen,
  });

  final Session session;
  final Channel channel;

  /// Opens the page of the call.
  final VoidCallback onOpen;

  /// Whether there is anything to show.
  static bool isFor(BuildContext context, Session session) =>
      knockTelling(context) != KnockTelling.nothing && session.knocks.hasNews;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.knocks,
    builder: (context, _) {
      if (!isFor(context, session)) return const SizedBox.shrink();
      final palette = context.palette;
      final heard = session.knocks.heard;
      final isNameless = knockTelling(context) == KnockTelling.nameless;
      final hasRoom = heard.length <= 3;
      return Semantics(
        container: true,
        explicitChildNodes: true,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: palette.corners,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (isNameless)
                ..._link('Someone knocks', 'See who')
              else if (heard.isEmpty)
                Text(
                  session.knocks.note!,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: palette.text,
                  ),
                )
              else if (!hasRoom)
                ..._link('${heard.length} people knock', 'Show who')
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    PersonPicture(
                      id: heard.first.knock.userId,
                      name: heard.first.knock.name,
                      size: 32,
                    ),
                    Expanded(
                      child: _KnockWords(
                        session: session,
                        channel: channel,
                        one: heard.first,
                        isTight: true,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _answers(session, heard.first),
                ),
                if (heard.length > 1)
                  Text(
                    heard.length == 2
                        ? 'Someone else knocks too.'
                        : '${heard.length - 1} others knock too.',
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
              ],
            ],
          ),
        ),
      );
    },
  );

  List<Widget> _link(String text, String action) => [
    _NoteLine(text),
    OutlinedButton(onPressed: onOpen, child: Text(action)),
  ];
}
