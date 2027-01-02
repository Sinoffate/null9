import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../direct/compare_codes.dart';
import '../direct/direct_gifts.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'giveaway.dart';
import 'giveaway_words.dart';
import 'own_giveaways.dart';
import 'shown_key.dart';

/// Above everything else: what the person has to decide about a key that they give away.
class KeyNotes extends StatelessWidget {
  const KeyNotes(this.session, {super.key});

  final Session session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.giveaways,
    builder: (context, _) => Column(
      children: [
        for (final one in session.giveaways.all) ...[
          for (final key in one.keys)
            if (!key.isPutOff &&
                (key.asks || key.failed || key.key == null && !key.isTold))
              Padding(
                padding: context.palette.notice,
                child: KeyNote(session, one, key),
              ),
          if (one.isGone && one.left.isNotEmpty && !one.left.first.isPutOff)
            Padding(
              padding: context.palette.notice,
              child: _GoneNote(session, one),
            ),
        ],
      ],
    ),
  );
}

/// The same on the card itself, with what needs no answer too.
class KeptKeyNotes extends StatelessWidget {
  const KeptKeyNotes(this.session, this.kept, {super.key});

  final Session session;
  final KeptGiveaway kept;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.giveaways,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final key in kept.keys)
          if (key.winner != null) KeyNote(session, kept, key, isOnCard: true),
        if (kept.isOver && kept.left.isNotEmpty)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Text(
                '${keysAre(kept.left.length)} still on this device.',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
              OutlinedButton(
                onPressed: () => unawaited(showKeys(context, session, kept)),
                child: const Text('Show…'),
              ),
            ],
          ),
      ],
    ),
  );
}

/// How far one key is, with what the person can do.
class KeyNote extends StatefulWidget {
  const KeyNote(
    this.session,
    this.kept,
    this.keptKey, {
    super.key,
    this.isOnCard = false,
  });

  final Session session;
  final KeptGiveaway kept;
  final KeptKey keptKey;

  /// Whether it stands on the card, where it stays.
  final bool isOnCard;

  @override
  State<KeyNote> createState() => _KeyNoteState();
}

class _KeyNoteState extends State<KeyNote> {
  bool _isBusy = false;

  OwnGiveaways get _all => widget.session.giveaways;
  KeptKey get _key => widget.keptKey;
  Winner get _winner => _key.winner!;

  VoidCallback? _does(Future<void> Function() action) => _isBusy
      ? null
      : () => unawaited(() async {
          setState(() => _isBusy = true);
          await tryDirect(context, action);
          if (mounted) setState(() => _isBusy = false);
        }());

  /// The first device of the winner that the person never compared codes with.
  (DirectChat, DirectDevice)? get _toCompare {
    for (final chat in widget.session.readyDirect?.chats ?? <DirectChat>[]) {
      if (chat.isGroup || chat.others.firstOrNull?.id != _winner.id) continue;
      final device = chat.devices
          .where(
            (one) =>
                one.userId == _winner.id && one.trust != DirectTrust.verified,
          )
          .firstOrNull;
      if (device != null) return (chat, device);
    }
    return null;
  }

  Future<void> _compare(DirectChat chat, DirectDevice device) async {
    // The codes are there only once the conversation is open.
    if (!await tryDirect(context, chat.open) || !mounted) return;
    await compareCodes(context, widget.session, chat, device);
    await _all.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final name = _winner.name;
    if (_key.key == null) {
      return DirectCard(
        icon: Icons.check_circle_outline,
        title: _key.isByHand ? '$name got it from you' : '$name has the key',
        text: 'It is deleted from this device.',
        actions: [
          if (!widget.isOnCard)
            OutlinedButton(
              onPressed: _does(() => _all.told(_key)),
              child: const Text('OK'),
            ),
        ],
      );
    }
    if (_key.isByHand) {
      return DirectCard(
        icon: Icons.key_outlined,
        title: 'You hand it over to $name',
        text: 'The key is still on this device.',
        content: ShownKey(_key.key!),
        actions: [
          OutlinedButton(
            onPressed: _does(() => _all.forget(widget.kept, _key)),
            child: const Text('I did, delete it here'),
          ),
        ],
      );
    }
    if (_key.asks) return _question(name);
    if (_key.failed) {
      return DirectCard(
        icon: Icons.warning_amber_rounded,
        title: 'The key could not be sent to $name',
        text:
            'It is still on your device. You can draw again, or hand it over '
            'yourself.',
        actions: [
          OutlinedButton(
            onPressed: _does(() => _all.drawAgain(widget.kept, _key)),
            child: const Text('Draw again'),
          ),
          OutlinedButton(
            onPressed: _does(() => _all.handOver(_key)),
            child: const Text('I hand it over'),
          ),
        ],
      );
    }
    return DirectCard(
      icon: Icons.schedule,
      title: 'On its way to $name',
      text: "$name's device has not answered. The key is still on this device.",
      isRead: false,
    );
  }

  Widget _question(String name) {
    final toCompare = _toCompare;
    final isStrict = _key.state == GiftState.needsCodes;
    return DirectCard(
      icon: Icons.key_outlined,
      title: '$name won ${StreamerScope.safeText(context, widget.kept.game)}',
      text: isStrict
          ? "$name's device is another one than you compared codes with. "
                'Compare codes before the key goes there.'
          : toCompare == null
          ? 'You have not compared codes with $name. Send the key all the '
                'same?'
          : "You have not compared codes with $name's new device. Send the "
                'key there?',
      actions: [
        if (!widget.isOnCard)
          OutlinedButton(
            onPressed: () => _all.putOff(_key),
            child: const Text('Not now'),
          ),
        if (!isStrict)
          OutlinedButton(
            onPressed: _does(() => _all.sendAnyway(widget.kept, _key)),
            child: const Text('Send it anyway'),
          ),
        if (toCompare case (final chat, final device))
          FilledButton(
            onPressed: _isBusy ? null : () => unawaited(_compare(chat, device)),
            child: const Text('Compare codes'),
          ),
      ],
    );
  }
}

/// Keys whose card is gone.
class _GoneNote extends StatelessWidget {
  const _GoneNote(this.session, this.kept);

  final Session session;
  final KeptGiveaway kept;

  @override
  Widget build(BuildContext context) => DirectCard(
    icon: Icons.key_outlined,
    title:
        'Nobody can win ${StreamerScope.safeText(context, kept.game)} any more',
    text:
        'The card in ${StreamerScope.safeText(context, kept.channelName)} is '
        'gone. ${keysAre(kept.left.length)} still on this device.',
    actions: [
      OutlinedButton(
        onPressed: () => session.giveaways.putOff(kept.left.first),
        child: const Text('Not now'),
      ),
      OutlinedButton(
        onPressed: () => unawaited(showKeys(context, session, kept)),
        child: const Text('Show…'),
      ),
    ],
  );
}

/// The keys that nobody won, for the person to use or to delete.
Future<void> showKeys(
  BuildContext context,
  Session session,
  KeptGiveaway kept,
) => showDialog<void>(
  context: context,
  builder: (context) => ListenableBuilder(
    listenable: session.giveaways,
    builder: (context, _) => AlertDialog(
      title: Text(StreamerScope.safeText(context, kept.game)),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (kept.left.isEmpty)
              const Text('Nothing of it is on this device any more.')
            else
              const Text(
                'Nobody won this. It is only on this device, and nobody else '
                'sees it.',
                style: TextStyle(fontSize: 15, height: 1.4),
              ),
            for (final (at, key) in kept.left.indexed)
              Row(
                children: [
                  Expanded(child: ShownKey(key.key!)),
                  IconButton(
                    tooltip: kept.left.length == 1
                        ? 'Delete the key'
                        : 'Delete key ${at + 1}',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => unawaited(
                      askFirst(
                        context,
                        session,
                        title: 'Delete this key?',
                        text:
                            'It is gone from this device then. Null9 has no '
                            'copy of it anywhere else.',
                        action: 'Delete it',
                        onAction: () => session.giveaways.forget(kept, key),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  ),
);

/// For a key that the winner could not use. The person types another one, which goes to the
/// same winner or to someone else, or leaves it.
Future<void> replaceKey(
  BuildContext context,
  Session session,
  KeptGiveaway kept,
) => showDialog<void>(
  context: context,
  builder: (_) => _ReplaceKey(session, kept),
);

class _ReplaceKey extends StatefulWidget {
  const _ReplaceKey(this.session, this.kept);

  final Session session;
  final KeptGiveaway kept;

  @override
  State<_ReplaceKey> createState() => _ReplaceKeyState();
}

class _ReplaceKeyState extends State<_ReplaceKey> {
  final _typed = TextEditingController();
  late final List<KeptKey> _won = [
    for (final key in widget.kept.keys)
      if (key.winner != null) key,
  ];
  late KeptKey _old = _won.first;
  bool _drawsAgain = false;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _typed.text.trim();
    final isTooLong = text.length > longestKey;
    final name = _old.winner!.name;
    return ActionDialog(
      session: widget.session,
      title: 'The key was used up',
      action: 'Send this key',
      onAction: text.isEmpty || isTooLong
          ? null
          : () => widget.session.giveaways.replace(
              widget.kept,
              _old,
              text,
              drawsAgain: _drawsAgain,
            ),
      children: [
        const Text(
          "Null9 can't know whether a key works. If you have another one, it "
          'goes out in the same way.',
          style: TextStyle(fontSize: 16, height: 1.5),
        ),
        if (_won.length > 1)
          DropdownButtonFormField<KeptKey>(
            initialValue: _old,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Whose key'),
            items: [
              for (final key in _won)
                DropdownMenuItem(value: key, child: Text(key.winner!.name)),
            ],
            onChanged: (key) => setState(() => _old = key ?? _old),
          ),
        KeyField(
          controller: _typed,
          label: 'Another key',
          onChanged: () => setState(() {}),
        ),
        if (isTooLong)
          const Problem('A key can have $longestKey signs at most.'),
        RadioGroup<bool>(
          groupValue: _drawsAgain,
          onChanged: (draws) => setState(() => _drawsAgain = draws ?? false),
          child: Column(
            children: [
              RadioListTile<bool>(
                contentPadding: EdgeInsets.zero,
                value: false,
                title: Text('For $name'),
              ),
              const RadioListTile<bool>(
                contentPadding: EdgeInsets.zero,
                value: true,
                title: Text('Draw someone else'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
