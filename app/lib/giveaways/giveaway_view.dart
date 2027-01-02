import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../permissions/parts.dart';
import '../permissions/timeouts.dart' show minutesText;
import '../polls/poll_times.dart' show endingText;
import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'giveaway.dart';
import 'giveaway_words.dart';
import 'key_notes.dart';
import 'own_giveaways.dart';

/// Lets a card open the place where private messages are set up.
class GiveawayScope extends InheritedWidget {
  const GiveawayScope({super.key, required this.setUp, required super.child});

  final VoidCallback setUp;

  static VoidCallback? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<GiveawayScope>()?.setUp;

  @override
  bool updateShouldNotify(GiveawayScope old) => false;
}

/// The frame of everything that is about something given away.
class GiveawayFrame extends StatelessWidget {
  const GiveawayFrame({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    child: Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.textScalerOf(context).scale(16) * 27,
      ),
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: context.palette.line),
        borderRadius: context.palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: children,
      ),
    ),
  );
}

/// Says that something is given away.
class GiveawaySign extends StatelessWidget {
  const GiveawaySign(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      QuietLine(icon: Icons.key_outlined, text: text);
}

/// The name of the game, as whoever gives it away typed it.
class GameName extends StatelessWidget {
  const GameName(this.game, {super.key});

  final String game;

  @override
  Widget build(BuildContext context) => Text(
    StreamerScope.safeText(context, game),
    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
  );
}

class QuietLine extends StatelessWidget {
  const QuietLine({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 7,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: muted),
        ),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 14, color: muted)),
        ),
      ],
    );
  }
}

/// A giveaway in a list of messages, where nobody enters.
class GiveawayName extends StatelessWidget {
  const GiveawayName(this.giveaway, {super.key});

  final Giveaway giveaway;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      GiveawaySign(giveawaySign(giveaway)),
      Text(StreamerScope.safeText(context, giveaway.game)),
    ],
  );
}

/// A key or a gift that people can enter for.
class GiveawayView extends StatefulWidget {
  const GiveawayView({
    super.key,
    required this.session,
    required this.message,
    required this.giveaway,
  });

  final Session session;
  final Message message;

  /// The one in [message].
  final Giveaway giveaway;

  @override
  State<GiveawayView> createState() => _GiveawayViewState();
}

class _GiveawayViewState extends State<GiveawayView> {
  bool _isBusy = false;

  /// Whether the last press did not reach the server, and what it was for.
  ({bool isIn, String text})? _failed;

  /// For midnight, when "tomorrow" becomes "today".
  Timer? _midnight;

  /// The message with the key, once this device has it.
  ({DirectChat chat, String messageId})? _won;
  bool _isLooking = false;

  Session get _session => widget.session;
  Message get _message => widget.message;
  Giveaway get _giveaway => widget.giveaway;
  bool get _isMine => _message.authorId == _session.account.id;

  DirectMessages? _direct;

  @override
  void initState() {
    super.initState();
    _waitForMidnight();
    _session.addListener(_look);
    _look();
  }

  @override
  void didUpdateWidget(GiveawayView old) {
    super.didUpdateWidget(old);
    if (old.giveaway == _giveaway) return;
    _look();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _session.removeListener(_look);
    _direct?.removeListener(_look);
    super.dispose();
  }

  void _waitForMidnight() {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(next.difference(now), () {
      setState(() {});
      _waitForMidnight();
    });
  }

  /// Looks whether the key came to this device, and says so to the server.
  void _look() {
    if (!_giveaway.hasWon || _won != null) return;
    if (_giveaway.byHand) return _saw(hasKey: false);
    final direct = _session.readyDirect;
    if (direct != _direct) {
      _direct?.removeListener(_look);
      _direct = direct?..addListener(_look);
    }
    if (direct == null || _isLooking) return;
    _isLooking = true;
    unawaited(_find(direct));
  }

  /// The card can be on screen behind another app. Then the person did not see it yet.
  void _saw({required bool hasKey}) {
    if (!hasKey &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _session.giveaways.saw(_message.id, hasKey: hasKey);
  }

  Future<void> _find(DirectMessages direct) async {
    try {
      final found = await direct.gifts.find(_message.id);
      if (!mounted) return;
      _saw(hasKey: found != null);
      if (found == null) return;
      setState(() => _won = found);
    } on ApiException {
      // The next message looks again.
    } finally {
      _isLooking = false;
    }
  }

  Future<void> _change(Future<Message> Function() change) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      await _session.giveawayChange(change());
    } on ApiException catch (error) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(problemText(_session, error))),
        );
      }
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _enter({required bool isIn}) async {
    setState(() {
      _isBusy = true;
      _failed = null;
    });
    try {
      await _session.giveawayChange(
        _session.api.giveaways.enter(_message.id, isIn: isIn),
      );
    } on ApiException catch (error) {
      _failed = (
        isIn: isIn,
        text: error.problem == ApiProblem.offline
            ? 'Null9 has lost the connection.'
            : problemText(_session, error),
      );
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Widget _person(String id, String name, String text, {bool isBold = false}) =>
      Row(
        spacing: 8,
        children: [
          PersonPicture(id: id, name: name, size: 24, takesFocus: false),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 15,
                fontWeight: isBold ? FontWeight.bold : null,
              ),
            ),
          ),
        ],
      );

  /// Whether a key could reach this device.
  bool get _hasDirect => switch (_session.direct?.access) {
    DirectAccess.ready || DirectAccess.loading || DirectAccess.waiting => true,
    _ => false,
  };

  List<Widget> _open(String giver) {
    final palette = context.palette;
    if (_isMine) {
      return [
        _buttons([
          OutlinedButton(
            onPressed: _isBusy ? null : () => unawaited(_drawNow()),
            child: const Text('Draw now'),
          ),
          OutlinedButton(
            onPressed: _isBusy ? null : () => unawaited(_callOff()),
            child: const Text('Call it off'),
          ),
        ]),
        if (_kept case final kept?) KeptKeyNotes(_session, kept),
      ];
    }
    if (_giveaway.isIn) {
      return [
        _buttons([
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              Icon(Icons.check_circle_outline, size: 18, color: palette.accent),
              Text(
                "You're in",
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: palette.accent,
                ),
              ),
            ],
          ),
          OutlinedButton(
            onPressed: _isBusy ? null : () => unawaited(_enter(isIn: false)),
            child: const Text('Take me out'),
          ),
        ]),
      ];
    }
    final mayWrite =
        _session.loadedChannel(_message.channelId)?.may('send_messages') ??
        false;
    final needsDirect = mayWrite && !_giveaway.byHand && !_hasDirect;
    final setUp = GiveawayScope.of(context);
    return [
      _buttons([
        FilledButton(
          onPressed: _isBusy || !mayWrite || needsDirect
              ? null
              : () => unawaited(_enter(isIn: true)),
          child: Text(_giveaway.keys == 1 ? "I'd like it" : "I'd like one"),
        ),
        if (!mayWrite)
          Text(
            'You may not write here',
            style: TextStyle(fontSize: 14, color: palette.muted),
          )
        else if (needsDirect && setUp != null)
          TextButton(
            onPressed: setUp,
            child: const Text(
              'Set up private messages',
              style: TextStyle(decoration: TextDecoration.underline),
            ),
          ),
      ]),
      if (needsDirect)
        const QuietLine(
          icon: Icons.info_outline,
          text: 'The key comes as a private message.',
        )
      else if (mayWrite)
        QuietLine(
          icon: Icons.chat_bubble_outline,
          text: _giveaway.byHand
              ? 'If you win, $giver hands it over, and can send you one '
                    'private message.'
              : 'If you win, $giver can send you one private message with the '
                    'key.',
        ),
    ];
  }

  Widget _buttons(List<Widget> all) => Wrap(
    spacing: 10,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: all,
  );

  KeptGiveaway? get _kept => _session.giveaways.of(_message.id);

  Widget? _writeTo(String userId, String name) {
    final direct = _session.readyDirect;
    if (direct == null || _session.hasBlocked(userId)) return null;
    return OutlinedButton.icon(
      onPressed: () => _session.showChat(direct.chatWith(userId)),
      icon: const Icon(Icons.chat_bubble_outline, size: 18),
      label: Text('Write to $name'),
    );
  }

  List<Widget> _over(String giver) {
    final Giveaway(:winners, :byHand, :left, :state) = _giveaway;
    final kept = _kept;
    final stays = _isMine && left > 0;
    return [
      for (final winner in winners)
        if (winner.id != _session.account.id)
          _person(
            winner.id,
            winner.name,
            '${winner.name} got it',
            isBold: true,
          ),
      if (_giveaway.hasWon) ...[
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            const Text(
              'You won it',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            if (_won case final won?)
              FilledButton.icon(
                onPressed: () => _session.showChat(won.chat),
                icon: const Icon(Icons.chat_bubble_outline, size: 18),
                label: const Text('Open the message'),
              )
            else if (byHand)
              ?_writeTo(_message.authorId, giver),
          ],
        ),
        if (byHand)
          QuietLine(
            icon: Icons.info_outline,
            text: '$giver hands it over to you.',
          )
        else if (_won == null)
          QuietLine(
            icon: Icons.schedule,
            text: _giveaway.hasKey
                ? 'The key is on your other device.'
                : 'The key comes when $giver is back.',
          ),
      ],
      if (winners.isEmpty && !stays)
        const QuietLine(icon: Icons.info_outline, text: 'Nobody entered.'),
      if (stays)
        QuietLine(
          icon: Icons.info_outline,
          text: [
            winners.isEmpty ? 'Nobody entered.' : 'There was nobody else.',
            if (!byHand && kept != null && kept.left.isNotEmpty)
              '${keysAre(kept.left.length)} still on your device.',
          ].join(' '),
        ),
      if (_isMine) ...[
        if (byHand)
          _buttons([
            for (final winner in winners) ?_writeTo(winner.id, winner.name),
          ])
        else if (kept != null)
          KeptKeyNotes(_session, kept)
        else if (winners.isNotEmpty)
          const QuietLine(
            icon: Icons.devices_outlined,
            text:
                'The keys go out from the device that you gave them away from.',
          ),
        if (stays && state == GiveawayState.drawn)
          _buttons([
            OutlinedButton.icon(
              onPressed: _isBusy ? null : () => unawaited(_onceMore()),
              icon: const Icon(Icons.repeat, size: 18),
              label: const Text('Once more…'),
            ),
            OutlinedButton(
              onPressed: _isBusy
                  ? null
                  : () => unawaited(
                      _change(() => _session.api.giveaways.end(_message.id)),
                    ),
              child: const Text('End it'),
            ),
          ]),
      ],
    ];
  }

  Future<void> _drawNow() => askDialog(
    context,
    _session,
    title: 'Draw now?',
    text: _giveaway.entered == 0
        ? 'Nobody is in yet, so nobody would get it.'
        : 'The server picks from the ${_giveaway.entered} who are in. That '
              "can't be undone.",
    action: 'Draw now',
    onAction: () =>
        _session.giveawayChange(_session.api.giveaways.drawNow(_message.id)),
  );

  Future<void> _callOff() => askDialog(
    context,
    _session,
    title: 'Call it off?',
    text: _giveaway.byHand
        ? 'Nobody gets it then.'
        : 'Nobody gets it then, and what you gave away stays on this device.',
    action: 'Call it off',
    onAction: () =>
        _session.giveawayChange(_session.api.giveaways.end(_message.id)),
  );

  Future<void> _onceMore() async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Once more, for how long?'),
        children: [
          for (final minutes in giveawayLengths)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, minutes),
              child: Text(
                '${minutesText(minutes)}, until '
                '${endingText(context, minutes)}',
              ),
            ),
        ],
      ),
    );
    if (minutes == null || !mounted) return;
    await _change(
      () => _session.api.giveaways.again(_message.id, minutes: minutes),
    );
  }

  @override
  Widget build(BuildContext context) {
    final giver = _message.authorName;
    final isOff = _giveaway.state == GiveawayState.calledOff;
    return GiveawayFrame(
      children: [
        GiveawaySign(giveawaySign(_giveaway)),
        GameName(_giveaway.game),
        _person(
          _message.authorId,
          giver,
          giverText(context, _giveaway, _isMine ? null : giver),
        ),
        if (isOff) ...[
          QuietLine(
            icon: Icons.block,
            text: '${_isMine ? 'You' : giver} called it off',
          ),
          if (_isMine)
            if (_kept case final kept?) KeptKeyNotes(_session, kept),
        ] else if (_giveaway.isOpen) ...[
          QuietLine(
            icon: Icons.people_outline,
            text: enteredText(_giveaway.entered),
          ),
          ..._open(giver),
        ] else
          ..._over(giver),
        if (_failed case (:final isIn, :final text))
          DirectCard(
            icon: Icons.warning_amber_rounded,
            title: isIn ? 'You are not in yet' : 'You are still in',
            text: text,
            actions: [
              FilledButton(
                onPressed: () => unawaited(_enter(isIn: isIn)),
                child: const Text('Try again'),
              ),
            ],
          ),
      ],
    );
  }
}

const _hour = 60;
const _day = 24 * _hour;

/// How long one can run, in minutes.
const giveawayLengths = [_hour, 4 * _hour, _day, 3 * _day, 7 * _day, 14 * _day];

/// Asks before something that nobody can take back. Does nothing harmful by itself.
Future<void> askDialog(
  BuildContext context,
  Session session, {
  required String title,
  required String text,
  required String action,
  required Future<void> Function() onAction,
}) => askThenDo(
  context,
  session,
  title: title,
  action: action,
  isHarmful: false,
  onAction: onAction,
  children: [Text(text, style: const TextStyle(fontSize: 16, height: 1.5))],
);
