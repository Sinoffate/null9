import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_names.dart';
import '../free_times/free_view.dart';
import '../message_body/message_body.dart';
import '../permissions/ranks.dart';
import '../players/players_card.dart';
import '../game_votes/vote_view.dart';
import '../polls/poll_view.dart';
import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'message_tile.dart';
import 'parts.dart';

/// Shows the pins of a channel.
typedef ShowPins = void Function(Channel channel);

/// Lets everything below it show pins, and open the list of them. While [show] is null,
/// nobody may notice that messages can be pinned.
class PinsScope extends InheritedWidget {
  const PinsScope({super.key, required this.show, required super.child});

  final ShowPins? show;

  /// Null where nothing of pins is shown.
  static ShowPins? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PinsScope>()?.show;

  @override
  bool updateShouldNotify(PinsScope old) =>
      (old.show == null) != (show == null);
}

/// Whether this person may pin messages in [channel], and unpin those of others.
bool mayPin(Channel channel) =>
    channel.kind == ChannelKind.text && channel.may('pin_messages');

/// Pins [message] or takes that back, and says so with a way to undo it.
Future<void> setPinned(
  BuildContext context,
  Session session,
  Message message, {
  required bool pinned,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final show = context.getInheritedWidgetOfExactType<PinsScope>()?.show;
  void tell(String text, {SnackBarAction? action}) => messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: Duration(seconds: action == null ? 4 : 10),
        persist: false,
        action: action,
      ),
    );

  Future<void> change({required bool pinned, required bool canUndo}) async {
    try {
      await session.pin(message, pinned: pinned);
      tell(
        pinned ? 'Pinned' : 'Unpinned',
        action: canUndo
            ? SnackBarAction(
                label: 'Undo',
                onPressed: () =>
                    unawaited(change(pinned: !pinned, canUndo: false)),
              )
            : null,
      );
    } on ApiException catch (error) {
      final channel = session.channelHere(message.channelId);
      tell(
        error.message,
        // The channel is full.
        action:
            error.problem == ApiProblem.conflict &&
                show != null &&
                channel != null
            ? SnackBarAction(label: 'Show pins', onPressed: () => show(channel))
            : null,
      );
    }
  }

  await change(pinned: pinned, canUndo: true);
}

/// Everything that is pinned in a channel, the newest pin first.
class PinsView extends StatefulWidget {
  const PinsView({
    super.key,
    required this.session,
    required this.channel,
    required this.onOpen,
  });

  final Session session;
  final Channel channel;

  /// Leads to a message.
  final void Function(Message message) onOpen;

  @override
  State<PinsView> createState() => _PinsViewState();
}

class _PinsViewState extends State<PinsView> {
  List<Pin>? _pins;
  bool _isLoading = false;
  bool _hasFailed = false;

  /// What changed while the list was on its way, which may be older. A null stands for
  /// changes that nobody named.
  final List<Message?> _missed = [];
  late final StreamSubscription<Message?> _changes;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _changes = _session.messageChanges.listen(_onChange);
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _hasFailed = false;
    });
    try {
      final pins = await _session.api.pins(widget.channel.id);
      if (!mounted) return;
      _pins = pins;
    } on ApiException {
      if (!mounted) return;
      _hasFailed = true;
    }
    setState(() => _isLoading = false);
    final missed = [..._missed];
    _missed.clear();
    if (!_hasFailed) missed.forEach(_onChange);
  }

  void _onChange(Message? message) {
    if (message != null && message.channelId != widget.channel.id) return;
    if (_isLoading) return _missed.add(message);
    if (message == null) return unawaited(_load());
    final pins = _pins;
    // The next try gets everything.
    if (pins == null) return;
    final at = pins.indexWhere((pin) => pin.message.id == message.id);
    if (at < 0) {
      // Only the server knows who pinned it.
      if (message.isPinned) unawaited(_load());
      return;
    }
    setState(() {
      final old = pins[at];
      _pins = [
        ...pins.take(at),
        if (message.isPinned) Pin(message, by: old.by, byName: old.byName),
        ...pins.skip(at + 1),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pins = _pins;
    final canPin = mayPin(widget.channel);
    if (pins == null && !_hasFailed) {
      return const Center(child: Text('Loading pins…'));
    }
    if (pins != null && pins.isEmpty && !_hasFailed) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(palette.threadInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              const Text(
                'Nothing is pinned here',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16),
              ),
              if (canPin)
                Text(
                  'Choose Pin in the menu of a message',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: palette.muted),
                ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(
        palette.threadInset,
        4,
        palette.threadInset,
        16,
      ),
      children: [
        if (_hasFailed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Note(
              text: 'The pins could not be loaded',
              action: OutlinedButton(
                onPressed: _load,
                child: const Text('Try again'),
              ),
            ),
          ),
        for (final pin in pins ?? const <Pin>[])
          Padding(
            key: ValueKey(pin.message.id),
            padding: const EdgeInsets.only(bottom: 10),
            child: _PinCard(
              session: _session,
              pin: pin,
              onOpen: () => widget.onOpen(pin.message),
              onUnpin: canPin
                  ? () => unawaited(
                      setPinned(context, _session, pin.message, pinned: false),
                    )
                  : null,
            ),
          ),
      ],
    );
  }
}

class _PinCard extends StatelessWidget {
  const _PinCard({
    required this.session,
    required this.pin,
    required this.onOpen,
    required this.onUnpin,
  });

  final Session session;
  final Pin pin;
  final VoidCallback onOpen;

  /// Null when this person may not.
  final VoidCallback? onUnpin;

  String _when(BuildContext context) {
    final at = pin.message.createdAt;
    final now = DateTime.now();
    return DateUtils.isSameDay(at, now)
        ? 'Today, ${timeOf(context, at)}'
        : dayInWords(at, withYear: at.year != now.year);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final message = pin.message;
    final ownId = session.account.id;
    final small = TextStyle(fontSize: 13, color: palette.muted);
    final name = message.authorId == ownId ? 'You' : message.authorName;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.delete): ?onUnpin},
      child: Semantics(
        container: true,
        // Not merged, so that a screen reader reaches the cross.
        child: Material(
          color: palette.panel,
          borderRadius: palette.corners,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Row(
                    spacing: 8,
                    children: [
                      PersonPicture(
                        id: message.authorId,
                        name: name,
                        size: 24,
                        takesFocus: false,
                      ),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              name,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: message.authorId == deletedAccountId
                                    ? palette.muted
                                    : palette.roleOnMain(
                                        session
                                            .colourRoleOf(message.authorId)
                                            ?.color,
                                      ),
                              ),
                            ),
                            Text(_when(context), style: small),
                          ],
                        ),
                      ),
                      if (onUnpin case final unpin?)
                        IconButton(
                          tooltip: 'Unpin',
                          color: palette.muted,
                          iconSize: 18,
                          onPressed: unpin,
                          icon: const Icon(Icons.close),
                        )
                      else
                        const SizedBox(height: 40),
                    ],
                  ),
                  if (message.poll != null && session.showsPolls)
                    PollName(session: session, message: message)
                  else if (message.freeTimes != null && session.showsFreeTimes)
                    FreeName(session: session, message: message)
                  else if (message.players case final ask?
                      when session.showsPlayers)
                    PlayersName(
                      game: ask.game,
                      state: ask.stateAt(DateTime.now()),
                    )
                  else if (message.gameVote case final vote?
                      when session.showsGameVotes)
                    GameVoteName(vote)
                  else if (message.body.isNotEmpty)
                    FirstLines(
                      child: MessageBody(
                        text: message.body,
                        mentionName: session.nameOf,
                        emoji: emojiOfMessage(session, message),
                        hasMoments: session.triesLater,
                      ),
                    ),
                  if (message.files.isNotEmpty)
                    FileNames(api: session.api, files: message.files),
                  Row(
                    spacing: 6,
                    children: [
                      Icon(
                        Icons.push_pin_outlined,
                        size: 14,
                        color: palette.muted,
                      ),
                      Expanded(
                        child: Text(
                          'Pinned by ${pin.by == ownId ? 'you' : pin.byName}',
                          style: small,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The first six lines of a message, and a sign if there is more.
class FirstLines extends StatefulWidget {
  const FirstLines({super.key, required this.child});

  final Widget child;

  @override
  State<FirstLines> createState() => _FirstLinesState();
}

class _FirstLinesState extends State<FirstLines> {
  static const _lines = 6;
  bool _isCut = false;

  bool _onSize(ScrollMetricsNotification news) {
    final isCut = news.metrics.maxScrollExtent > 0;
    if (isCut != _isCut) setState(() => _isCut = isCut);
    return true;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ConstrainedBox(
        constraints: BoxConstraints(
          // As high as lines are in a [MessageBody].
          maxHeight: MediaQuery.textScalerOf(context).scale(16) * 1.5 * _lines,
        ),
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: _onSize,
          child: SingleChildScrollView(
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            child: widget.child,
          ),
        ),
      ),
      if (_isCut)
        Text('…', style: TextStyle(fontSize: 16, color: context.palette.muted)),
    ],
  );
}
