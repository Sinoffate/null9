import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'names.dart';
import 'parts.dart';
import 'ranks.dart';

/// Shows what a change would do before saving it. True once it is saved.
///
/// Unless [always] is set, a change that affects nobody is saved without asking.
Future<bool> confirmChange(
  BuildContext context,
  Session session, {
  required String title,
  required Future<Effect> Function() attempt,
  required Future<void> Function(String check) save,
  bool always = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final Effect effect;
  try {
    effect = await attempt();
    if (!always && effect.people.isEmpty) {
      await save(effect.check);
      return true;
    }
  } on ApiException catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text(problemText(session, error))),
    );
    return false;
  }
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => _ChangeDialog(
          session: session,
          title: title,
          effect: effect,
          attempt: attempt,
          save: save,
        ),
      ) ??
      false;
}

/// [effect] on one place in a few words, for beside a choice.
String effectText(Session session, Effect effect, Place place) {
  bool isVoice(String id) => session.channelOf(id)?.kind == ChannelKind.voice;
  bool loses(AffectedPerson person) => person.lost.contains('view_channel');
  bool gains(AffectedPerson person) => person.gained.contains('view_channel');
  final lose = [...effect.people.where(loses)];
  final gain = [...effect.people.where(gains)];
  final others = effect.people.length - lose.length - gain.length;
  String who(List<AffectedPerson> people) => people.length > 3
      ? peopleText(people.length)
      : listed([for (final person in people) session.nameOf(person.userId)]);
  String line(List<AffectedPerson> people, String verb) =>
      '${who(people)} ${people.length == 1 ? '${verb}s' : verb} access.';
  return [
    if (lose.isEmpty && gain.isEmpty) 'Nobody gains or loses access.',
    if (lose.isNotEmpty) line(lose, 'lose'),
    if (gain.isNotEmpty) line(gain, 'gain'),
    if (others > 0) 'What ${peopleText(others)} can do there changes.',
    if (effect.hasMorePeople) 'More people are affected.',
    if ((place.isGroup ? effect.channels.any(isVoice) : isVoice(place.id)) &&
        effect.people.any((person) => person.lost.contains('connect')))
      'Anyone who may no longer join is taken out of the call.',
    'Its own permissions are dropped.',
  ].join(' ');
}

class _ChangeDialog extends StatefulWidget {
  const _ChangeDialog({
    required this.session,
    required this.title,
    required this.effect,
    required this.attempt,
    required this.save,
  });

  final Session session;
  final String title;
  final Effect effect;
  final Future<Effect> Function() attempt;
  final Future<void> Function(String check) save;

  @override
  State<_ChangeDialog> createState() => _ChangeDialogState();
}

class _ChangeDialogState extends State<_ChangeDialog> {
  late Effect _effect = widget.effect;

  Future<void> _save() async {
    try {
      await widget.save(_effect.check);
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict) rethrow;
      final effect = await widget.attempt();
      if (mounted) setState(() => _effect = effect);
      throw const FormatException(
        'Something else changed in the meantime. This is what it would do now.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final more = _effect.hasMorePeople;
    final lose = [
      for (final person in _effect.people)
        if (person.lost.contains('view_channel')) person,
    ];
    final gain = [
      for (final person in _effect.people)
        if (person.gained.contains('view_channel')) person,
    ];
    final others = [
      for (final person in _effect.people)
        if (!lose.contains(person) && !gain.contains(person)) person,
    ];
    final leaveCalls = [
      for (final id in _effect.channels)
        if (session.channelOf(id) case Channel(
          kind: ChannelKind.voice,
          :final name,
        ))
          name,
    ];
    final losesCalls = _effect.people.any(
      (person) =>
          person.lost.contains('view_channel') ||
          person.lost.contains('connect'),
    );
    String names(List<String> ids) => listed([
      for (final id in ids) session.channelOf(id)?.name ?? 'a new channel',
    ]);
    return ActionDialog(
      session: session,
      title: widget.title,
      action: 'Save changes',
      cancel: 'Go back',
      onAction: _save,
      children: [
        AffectedPeople(
          session: session,
          icon: Icons.close,
          isBad: lose.isNotEmpty,
          text: lose.isEmpty
              ? 'Nobody loses access'
              : lose.length == 1
              ? '1 person loses access'
              : '${lose.length} people lose access',
          people: lose,
        ),
        AffectedPeople(
          session: session,
          icon: Icons.check,
          text: gain.isEmpty
              ? 'Nobody gains access'
              : gain.length == 1
              ? '1 person gains access'
              : '${gain.length} people gain access',
          people: gain,
        ),
        if (others.isNotEmpty)
          AffectedPeople(
            session: session,
            icon: Icons.tune,
            text:
                '${peopleText(others.length)} '
                '${others.length == 1 ? 'keeps' : 'keep'} access, but what they '
                'can do there changes',
            people: others,
            showsWhat: true,
          ),
        if (more) const Text('More people are affected than are listed here.'),
        if (_effect.channels.isNotEmpty)
          _Fact(
            'Changes ${_count(_effect.channels)}: ',
            '${names(_effect.channels)}.',
          ),
        if (_effect.unchangedChannels.isNotEmpty)
          _Fact(
            _effect.unchangedChannels.length == 1
                ? 'Stays as it is: '
                : 'Stay as they are: ',
            '${names(_effect.unchangedChannels)}, with '
            '${_effect.unchangedChannels.length == 1 ? 'its' : 'their'} '
            'own settings.',
          ),
        Muted(
          [
            if (losesCalls && leaveCalls.isNotEmpty)
              'Anyone who may no longer join is taken out of a call in '
                  '${listed(leaveCalls)}.',
            "Channels you can't see are not listed.",
          ].join(' '),
        ),
      ],
    );
  }

  static String _count(List<String> ids) =>
      ids.length == 1 ? '1 channel' : '${ids.length} channels';
}

class _Fact extends StatelessWidget {
  const _Fact(this.what, this.text);

  final String what;
  final String text;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: what,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        TextSpan(text: text),
      ],
    ),
    style: const TextStyle(fontSize: 16),
  );
}

/// Some of the people whom a change affects, under a line that says how.
class AffectedPeople extends StatelessWidget {
  const AffectedPeople({
    super.key,
    required this.session,
    required this.icon,
    required this.text,
    required this.people,
    this.isBad = false,
    this.showsWhat = false,
  });

  final Session session;
  final IconData icon;
  final String text;
  final List<AffectedPerson> people;
  final bool isBad;

  /// Whether to say what each of them gains and loses.
  final bool showsWhat;

  static const _most = 20;

  String _what(AffectedPerson person) {
    String words(Set<String> names) => listed([
      for (final words in session.wordsFor(names, isHere: true))
        words.toLowerCase(),
      if (!knownPermissions.containsAll(names))
        'something that this version of the app cannot name',
    ]);
    final gained = words(person.gained), lost = words(person.lost);
    return [
      if (gained.isNotEmpty) 'Can now: $gained',
      if (lost.isNotEmpty) 'Can no longer: $lost',
    ].join('. ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = isBad ? palette.danger : palette.text;
    Widget person(AffectedPerson person) {
      final name = session.nameOf(person.userId);
      return Row(
        mainAxisSize: showsWhat ? MainAxisSize.max : MainAxisSize.min,
        spacing: 8,
        children: [
          Avatar(id: person.userId, name: name, size: 24),
          if (showsWhat)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text(name), Muted(_what(person))],
              ),
            )
          else
            Text(name),
        ],
      );
    }

    final shown = people.take(_most);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Row(
          spacing: 8,
          children: [
            Icon(icon, size: 18, color: colour),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 16,
                  color: colour,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        if (showsWhat)
          for (final one in shown) person(one)
        else if (people.isNotEmpty)
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [for (final one in shown) person(one)],
          ),
        if (people.length > _most) Muted('And ${people.length - _most} more'),
      ],
    );
  }
}
