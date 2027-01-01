import 'dart:async';

import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkey_settings.dart';
import '../hotkeys/hotkeys.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../soundboard/soundboard_scope.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'call_rounds.dart';
import 'round.dart';

const _soundName = 'ready.sound';
const _offerName = 'ready.offers_key';

/// Whether this device plays the sounds of ready checks.
bool playsReadySound(Settings settings) =>
    settings.choice<bool>(_soundName) ?? true;

void setReadySound(Settings settings, {required bool isOn}) =>
    settings.setChoice(_soundName, isOn ? null : false);

/// Runs [action], and shows what went wrong, if anything did.
Future<void> doInRound(
  BuildContext context,
  Future<String?> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  if (await action() case final problem?) {
    messenger.showSnackBar(SnackBar(content: Text(problem)));
  }
}

/// The ready check above the people in a call: who is ready, and the button to answer.
class ReadyCard extends StatelessWidget {
  const ReadyCard({super.key, required this.rounds, required this.settings});

  final CallRounds rounds;
  final Settings settings;

  /// With more people, only those who are missing stand here.
  static const _mostPeople = 12;

  @override
  Widget build(BuildContext context) {
    final hotkeys = SoundboardScope.hotkeysOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([rounds, settings, hotkeys]),
      builder: (context, _) {
        final round = rounds.round;
        if (round == null) return const SizedBox.shrink();
        if (!round.isReadyCheck || round.end == RoundEnd.stopped) {
          return ReadyLine(rounds: rounds);
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: _Panel(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                _heading(context, round),
                _people(context),
                if (round.end != RoundEnd.everyoneReady) _buttons(context),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _heading(BuildContext context, Round round) {
    final (title, about) = switch (round.end) {
      RoundEnd.everyoneReady => (
        rounds.endInWords!,
        '${rounds.readyCount} of ${rounds.people.length}',
      ),
      RoundEnd.timeUp => ('Not everyone was ready', rounds.endInWords!),
      _ => (
        'Are you ready?',
        '${rounds.starter} ${rounds.isMine ? 'asked' : 'asks'}. '
            '${rounds.countInWords}',
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                about,
                style: TextStyle(fontSize: 15, color: context.palette.muted),
              ),
            ],
          ),
        ),
        if (rounds.isOpen) _TimeLeft(rounds: rounds),
      ],
    );
  }

  Widget _people(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 10,
    children: [
      for (final id
          in rounds.people.length > _mostPeople
              ? rounds.missing
              : rounds.people)
        _Person(
          id: id,
          name: rounds.nameOf(id),
          letter: rounds.realNameOf(id),
          isReady: rounds.isPersonReady(id),
        ),
    ],
  );

  Widget _buttons(BuildContext context) {
    final muted = TextStyle(fontSize: 15, color: context.palette.muted);
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (rounds.isOpen) ...[
          if (!rounds.isMine || rounds.isWaitingForMe || !rounds.isConnected)
            ReadyButton(rounds: rounds),
          if (rounds.mayStop)
            OutlinedButton(
              onPressed: () => unawaited(doInRound(context, rounds.stop)),
              child: const Text('End it'),
            ),
          if (!rounds.isWaitingForMe)
            Text(rounds.waitingInWords, style: muted)
          else
            ..._key(context, muted),
        ] else ...[
          OutlinedButton.icon(
            onPressed: rounds.whyNotStart != null
                ? null
                : () => unawaited(doInRound(context, rounds.start)),
            icon: const Icon(Icons.repeat, size: 18),
            label: const Text('Ask again'),
          ),
          TextButton(onPressed: rounds.close, child: const Text('Close')),
        ],
      ],
    );
  }

  /// The key that answers too, or a way to set one.
  List<Widget> _key(BuildContext context, TextStyle muted) {
    final hotkeys = SoundboardScope.hotkeysOf(context);
    if (hotkeys == null || !rounds.isConnected) return const [];
    if (hotkeys.labelOf(HotkeyAction.ready) case final key?) {
      return [Text('or press $key', style: muted)];
    }
    return [
      if (settings.choice<bool>(_offerName) ?? true)
        TextButton(
          onPressed: () => unawaited(
            showDialog<void>(
              context: context,
              builder: (_) => _KeyDialog(settings: settings, hotkeys: hotkeys),
            ),
          ),
          child: const Text('Set a hotkey'),
        ),
    ];
  }
}

/// The same in one line, for a place with little room, such as above a shared screen.
class ReadyLine extends StatelessWidget {
  const ReadyLine({super.key, required this.rounds});

  final CallRounds rounds;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: rounds,
    builder: (context, _) {
      final round = rounds.round;
      if (round == null) return const SizedBox.shrink();
      final asks = round.isReadyCheck && rounds.isOpen;
      final words = _Words(rounds: rounds, round: round);
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: _Panel(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          child: hasLargeText(context) && asks
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [words, _answer(asks)],
                )
              : Row(
                  spacing: 12,
                  children: [
                    Expanded(child: words),
                    _answer(asks),
                  ],
                ),
        ),
      );
    },
  );

  Widget _answer(bool asks) => asks
      ? rounds.isMine && rounds.isReady
            ? const SizedBox.shrink()
            : ReadyButton(rounds: rounds)
      : rounds.isOpen
      ? const SizedBox.shrink()
      : IconButton(
          tooltip: 'Close',
          onPressed: rounds.close,
          icon: const Icon(Icons.close),
        );
}

/// The question in the panel of the call, which every other page has.
class ReadyQuestion extends StatelessWidget {
  const ReadyQuestion({super.key, required this.rounds});

  final CallRounds rounds;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: rounds,
    builder: (context, _) {
      final round = rounds.round;
      if (round == null) return const SizedBox.shrink();
      if (!round.isReadyCheck || !rounds.isOpen) {
        return ReadyLine(rounds: rounds);
      }
      return _Panel(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            _Words(rounds: rounds, round: round),
            if (!rounds.isMine || !rounds.isReady) ReadyButton(rounds: rounds),
          ],
        ),
      );
    },
  );
}

/// What it is about, and how far it is.
class _Words extends StatelessWidget {
  const _Words({required this.rounds, required this.round});

  final CallRounds rounds;
  final Round round;

  @override
  Widget build(BuildContext context) {
    if (!round.isReadyCheck) return Text(round.text);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          rounds.endInWords ?? 'Are you ready?',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        if (rounds.isOpen)
          Text(
            rounds.isWaitingForMe
                ? '${rounds.starter} asks. ${rounds.countInWords}'
                : rounds.waitingInWords,
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
      ],
    );
  }
}

/// Says that this person is ready. Another press takes it back.
class ReadyButton extends StatelessWidget {
  const ReadyButton({super.key, required this.rounds});

  final CallRounds rounds;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!rounds.isConnected) {
      return Text('Reconnecting', style: TextStyle(color: palette.muted));
    }
    final isReady = rounds.isReady;
    return Semantics(
      toggled: isReady,
      child: FilledButton.icon(
        style: isReady
            ? FilledButton.styleFrom(
                backgroundColor: palette.selection,
                foregroundColor: palette.listText,
                iconColor: palette.listText,
              )
            : null,
        onPressed: () =>
            unawaited(doInRound(context, () => rounds.say(isReady: !isReady))),
        icon: const Icon(Icons.check, size: 18),
        label: Text(isReady ? "You're ready" : "I'm ready"),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.padding, required this.child});

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Ready check',
      child: Material(
        color: palette.panel,
        borderRadius: palette.corners,
        textStyle: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(color: palette.text),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class _TimeLeft extends StatelessWidget {
  const _TimeLeft({required this.rounds});

  final CallRounds rounds;

  /// As long as the server gives everyone.
  static const _all = 120;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: rounds.secondsLeft,
    builder: (context, seconds, _) {
      final palette = context.palette;
      final minutes = seconds ~/ 60;
      final rest = seconds % 60;
      final spoken = [
        if (minutes > 0) '$minutes minute${minutes == 1 ? '' : 's'}',
        if (rest > 0 || minutes == 0) '$rest second${rest == 1 ? '' : 's'}',
      ].join(' ');
      return Semantics(
        label: '$spoken left',
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                value: (seconds / _all).clamp(0, 1),
                strokeWidth: 4,
                color: palette.accent,
                backgroundColor: palette.line,
              ),
            ),
            Text(
              '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}',
              style: TextStyle(
                fontSize: 15,
                color: palette.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Person extends StatelessWidget {
  const _Person({
    required this.id,
    required this.name,
    required this.letter,
    required this.isReady,
  });

  final String id;
  final String name;

  /// Whose first letter stands in for a picture, because [name] can be "You".
  final String letter;
  final bool isReady;

  static const _picture = 40.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: '$name, ${isReady ? 'ready' : 'not ready yet'}',
      excludeSemantics: true,
      child: SizedBox(
        width: MediaQuery.textScalerOf(context).scale(48),
        child: Column(
          spacing: 4,
          children: [
            SizedBox.square(
              dimension: _picture + 6,
              child: Stack(
                children: [
                  Opacity(
                    opacity: isReady ? 1 : 0.45,
                    child: PersonPicture(id: id, name: letter, size: _picture),
                  ),
                  if (isReady)
                    Align(
                      alignment: Alignment.bottomRight,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: palette.accent,
                          border: Border.all(color: palette.panel, width: 2),
                        ),
                        child: Icon(
                          Icons.check,
                          size: 12,
                          color: palette.onAccent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: isReady ? palette.text : palette.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sets the key to answer with, or ends the offer.
class _KeyDialog extends StatelessWidget {
  const _KeyDialog({required this.settings, required this.hotkeys});

  final Settings settings;
  final Hotkeys hotkeys;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Answer with a key'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          const Text(
            'Say that you are ready without leaving your game. The key does '
            'nothing while nobody asks.',
          ),
          HotkeySettings(
            hotkeys: hotkeys,
            system: KeySystem.current,
            only: HotkeyAction.ready,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          settings.setChoice(_offerName, false);
          Navigator.pop(context);
        },
        child: const Text("Don't offer this again"),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}
