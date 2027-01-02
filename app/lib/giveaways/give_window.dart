import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../direct/direct_parts.dart';
import '../permissions/parts.dart';
import '../permissions/timeouts.dart' show minutesText;
import '../polls/poll_times.dart' show endingText;
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import 'giveaway.dart';
import 'giveaway_draft.dart';
import 'giveaway_view.dart';
import 'shown_key.dart';

/// Has the person give something away in [timeline]. Answers whether they did.
Future<bool> giveAway(
  BuildContext context,
  Session session,
  Timeline timeline,
) async {
  final isSent = await showCallWindow<bool>(
    context,
    _GiveWindow(session: session, timeline: timeline),
  );
  return isSent ?? false;
}

class _GiveWindow extends StatefulWidget {
  const _GiveWindow({required this.session, required this.timeline});

  final Session session;
  final Timeline timeline;

  @override
  State<_GiveWindow> createState() => _GiveWindowState();
}

/// One key as someone types it.
class _Typed {
  _Typed(String text) : text = TextEditingController(text: text);

  final TextEditingController text;
  final focus = FocusNode();

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _GiveWindowState extends State<_GiveWindow> {
  late final GiveawayDraft _draft = widget.timeline.draftGiveaway;
  late final _game = TextEditingController(text: _draft.game);
  late final _keys = [for (final key in _draft.keys) _Typed(key)];
  bool _isSending = false;
  String? _problem;

  /// Without private messages on this device, no key could leave it.
  late final bool _canSend = widget.session.readyDirect != null;

  @override
  void initState() {
    super.initState();
    if (!_canSend) _draft.byHand = true;
  }

  @override
  void dispose() {
    _game.dispose();
    for (final key in _keys) {
      key.dispose();
    }
    super.dispose();
  }

  void _changed() => setState(() {
    _problem = null;
    _draft
      ..game = _game.text
      ..keys = [for (final key in _keys) key.text.text]
      // It is another card than the one that may have reached the server.
      ..nonce = randomId();
  });

  void _add() {
    final added = _Typed('');
    _keys.add(added);
    _changed();
    added.focus.requestFocus();
  }

  void _remove(_Typed key) {
    _keys.remove(key);
    _changed();
    // Its field still uses it until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => key.dispose());
  }

  Future<void> _send() async {
    setState(() {
      _isSending = true;
      _problem = null;
    });
    try {
      await widget.session.giveaways.begin(widget.timeline);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _problem = problemText(widget.session, error);
      });
    }
  }

  /// Keys must not stay in memory once the person gave up on it.
  void _throwAway() {
    widget.timeline.draftGiveaway = GiveawayDraft();
    Navigator.pop(context);
  }

  List<Widget> _keyFields() => [
    const Text(
      'Keys, up to $mostKeys. Each goes to another winner',
      style: TextStyle(fontSize: 15),
    ),
    const SizedBox(height: 6),
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final (at, key) in _keys.indexed)
          Row(
            key: ObjectKey(key),
            spacing: 4,
            children: [
              Expanded(
                child: KeyField(
                  controller: key.text,
                  focusNode: key.focus,
                  label: 'Key ${at + 1}',
                  isOn: !_isSending,
                  onChanged: _changed,
                ),
              ),
              if (_keys.length > 1)
                IconButton(
                  tooltip: 'Remove key ${at + 1}',
                  icon: const Icon(Icons.close),
                  onPressed: _isSending ? null : () => _remove(key),
                ),
            ],
          ),
        if (_keys.length < mostKeys)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: _isSending ? null : _add,
              icon: const Icon(Icons.add),
              label: const Text('Another key'),
            ),
          ),
      ],
    ),
    const SizedBox(height: 14),
  ];

  Widget _fields(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const ExcludeSemantics(
        child: Text('Game', style: TextStyle(fontSize: 15)),
      ),
      const SizedBox(height: 6),
      Semantics(
        label: 'Game',
        child: TextField(
          controller: _game,
          autofocus: true,
          enabled: !_isSending,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          inputFormatters: [LengthLimitingTextInputFormatter(longestGame)],
          onChanged: (_) => _changed(),
        ),
      ),
      const SizedBox(height: 8),
      RadioGroup<bool>(
        groupValue: _draft.byHand,
        onChanged: (byHand) {
          if (_isSending) return;
          _draft.byHand = byHand ?? _draft.byHand;
          _changed();
        },
        child: Column(
          children: [
            RadioListTile<bool>(
              contentPadding: EdgeInsets.zero,
              value: false,
              enabled: _canSend,
              title: const Text('Null9 sends the key'),
              subtitle: Text(
                _canSend
                    ? 'As an encrypted private message to the winner'
                    : 'Set up private messages on this device first',
              ),
            ),
            const RadioListTile<bool>(
              contentPadding: EdgeInsets.zero,
              value: true,
              title: Text('I hand it over myself'),
              subtitle: Text('For a gift without a key, such as one in Steam'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      if (!_draft.byHand) ..._keyFields(),
      const ExcludeSemantics(
        child: Text('Ends', style: TextStyle(fontSize: 15)),
      ),
      const SizedBox(height: 6),
      Semantics(
        label: 'Ends',
        child: DropdownButtonFormField<int>(
          initialValue: _draft.minutes,
          isExpanded: true,
          items: [
            for (final minutes in giveawayLengths)
              DropdownMenuItem(
                value: minutes,
                child: Text(
                  'After ${minutesText(minutes)}, '
                  '${endingText(context, minutes)}',
                ),
              ),
          ],
          onChanged: _isSending
              ? null
              : (minutes) {
                  _draft.minutes = minutes ?? _draft.minutes;
                  _changed();
                },
        ),
      ),
      const SizedBox(height: 14),
      if (!_draft.byHand) ...[
        const QuietLine(
          icon: Icons.devices_outlined,
          text:
              'The keys stay on this device. They are not in the card, and the '
              'server never gets them in a form that it can read.',
        ),
        const SizedBox(height: 10),
      ],
      QuietLine(
        icon: Icons.info_outline,
        text: _draft.byHand
            ? 'The server picks the winner. So whoever runs it could name a '
                  'friend.'
            : 'The server picks the winner and passes the message on. So '
                  'whoever runs it could name a friend.',
      ),
      if (!_draft.byHand && _draft.hasTwins)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Problem('Two keys are the same.'),
        ),
      if (!_draft.byHand && _draft.isTooLong)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Problem('A key can have $longestKey signs at most.'),
        ),
      if (_problem case final problem?)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Problem(problem),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    const title = 'Give away a key';
    final channel = widget.session
        .loadedChannel(widget.timeline.channelId)
        ?.name;
    final it = !_draft.byHand && _draft.written.length > 1 ? 'them' : 'it';
    final buttons = [
      OutlinedButton(
        onPressed: _isSending ? null : _throwAway,
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isSending || !_draft.isReady
            ? null
            : () => unawaited(_send()),
        child: Text(
          channel == null ? 'Give $it away' : 'Give $it away in $channel',
        ),
      ),
    ];
    // The buttons of a call stay in reach below it.
    if (MediaQuery.sizeOf(context).width < phoneWidth) {
      return CallWindow(
        title: title,
        actions: buttons,
        children: [_fields(context)],
      );
    }
    return Dialog(
      child: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 16, 8),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: windowTitle(context))),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: _fields(context),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: buttons,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
