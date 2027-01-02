import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../permissions/parts.dart' show Muted;
import '../profiles/person_picture.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'half_circle.dart';
import 'people_places.dart';

/// Lets the person choose where they hear each of the others from.
Future<void> showPlaces(BuildContext context) =>
    showCallWindow(context, const _PlacesWindow(), keepsCall: true);

/// Opens that window from the menu of the speaker.
class PlacesEntry extends StatelessWidget {
  const PlacesEntry({super.key, required this.people, required this.onPressed});

  final PeoplePlaces people;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: people,
    builder: (context, _) => MenuItemButton(
      leadingIcon: const Icon(Icons.surround_sound_outlined),
      trailingIcon: Text(
        people.isOn ? 'On' : 'Off',
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
      onPressed: onPressed,
      child: const Text('Place people around you'),
    ),
  );
}

class _PlacesWindow extends StatefulWidget {
  const _PlacesWindow();

  @override
  State<_PlacesWindow> createState() => _PlacesWindowState();
}

class _PlacesWindowState extends State<_PlacesWindow> {
  late final PeoplePlaces _places;
  late final Timer _looks;

  /// Who took a place before this opened.
  late final String? _newestBefore;

  /// Whom the person moved last, by user id.
  String? _chosen;

  @override
  void initState() {
    super.initState();
    _places = CallPlaces.of(context).people!;
    _newestBefore = _places.newest?.userId;
    unawaited(_places.look());
    // A headset can change to one channel at any time. While this is on, the call looks.
    _looks = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_places.isOn) unawaited(_places.look());
    });
  }

  @override
  void dispose() {
    _looks.cancel();
    super.dispose();
  }

  void _choose(String userId) {
    if (_chosen != userId) setState(() => _chosen = userId);
  }

  void _nudge(String userId, {required bool toTheLeft}) {
    _choose(userId);
    _places.nudge(userId, toTheLeft: toTheLeft);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_places, CallPlaces.of(context).session]),
    builder: (context, _) {
      final session = CallPlaces.of(context).session;
      final channel = session.callChannel;
      final people = _places.people;
      final mayMove = _places.isOn && _places.problem == null;
      final hasPeople = channel != null && people.isNotEmpty;
      return CallWindow(
        title: 'Place people around you',
        width: 770,
        before: hasPeople
            ? Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton(
                    onPressed: mayMove ? _places.spreadEvenly : null,
                    child: const Text('Spread evenly'),
                  ),
                  OutlinedButton(
                    onPressed: mayMove ? _places.putAllInTheMiddle : null,
                    child: const Text('All in the middle'),
                  ),
                ],
              )
            : null,
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
        children: [
          if (_places.problem == PlacingProblem.failed)
            Note(
              title: 'Placing people did not start.',
              text: 'You hear everyone from the middle.',
              action: TextButton(
                onPressed: () => unawaited(_places.look()),
                child: const Text('Try again'),
              ),
            )
          else
            _onOff(context),
          if (channel == null)
            const Muted('You are not in a call.')
          else if (people.isEmpty)
            Muted(
              'You are the only one in ${channel.name}. People take a place '
              'when they come.',
            )
          else
            _around(context, mayMove: mayMove),
        ],
      );
    },
  );

  Widget _onOff(BuildContext context) {
    final hasNoSides = _places.problem == PlacingProblem.oneChannel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Hear people from where you put them',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              'For headphones: with speakers, others may hear an echo. Only you '
              'hear it this way, and nobody is told.',
              style: TextStyle(fontSize: 14, color: context.palette.muted),
            ),
            value: _places.isOn && !hasNoSides,
            onChanged: hasNoSides ? null : (isOn) => _places.isOn = isOn,
          ),
        ),
        if (hasNoSides)
          Note(
            icon: Icons.info_outline,
            text: defaultTargetPlatform == TargetPlatform.android
                ? 'You hear the call in one channel now, so there are no sides. '
                      'Headphones with a cable have them.'
                : 'Your headset plays the same in both ears now, so there are no '
                      'sides.',
          ),
      ],
    );
  }

  Widget _around(BuildContext context, {required bool mayMove}) {
    final session = CallPlaces.of(context).session;
    final people = _places.people;
    final newest = _places.newest;
    final isWide = MediaQuery.sizeOf(context).width >= 860;
    final circle = HalfCircle(
      me: PersonPicture(
        id: session.account.id,
        name: session.account.displayName,
        size: 44,
      ),
      isOn: mayMove,
      chosen: mayMove ? _chosen : null,
      onChosen: _choose,
      onMoved: _places.move,
      onLeft: _places.keep,
      onNudged: _nudge,
      people: [
        for (final person in people)
          (
            id: person.userId,
            name: person.name,
            degrees: _places.of(person.userId),
          ),
      ],
    );
    final list = Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [for (final person in people) _row(context, person, mayMove)],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 20,
            children: [
              Expanded(child: circle),
              SizedBox(width: 240, child: list),
            ],
          )
        else ...[
          circle,
          list,
        ],
        if (mayMove && newest != null && newest.userId != _newestBefore)
          Semantics(
            liveRegion: true,
            child: Text(
              '${newest.name} is new. You hear them '
              '${_from(_places.of(newest.userId))}.',
            ),
          ),
      ],
    );
  }

  static String _from(double degrees) =>
      switch (PeoplePlaces.inWords(degrees)) {
        'In the middle' => 'from the middle',
        final words when words.startsWith('A ') =>
          'from ${words.toLowerCase().replaceFirst('little', 'little to the')}',
        final words => 'from the ${words.toLowerCase()}',
      };

  Widget _row(BuildContext context, CallPerson person, bool mayMove) {
    final palette = context.palette;
    final id = person.userId;
    final words = PeoplePlaces.inWords(_places.of(id));
    final isChosen = mayMove && id == _chosen;
    Widget arrow(IconData icon, String side, {required bool toTheLeft}) {
      final isAtEnd =
          _places.of(id).abs() >= PeoplePlaces.farthest &&
          (_places.of(id) < 0) == toTheLeft;
      return IconButton(
        tooltip: 'Move ${person.name} to the $side',
        onPressed: mayMove && !isAtEnd
            ? () => _nudge(id, toTheLeft: toTheLeft)
            : null,
        icon: Icon(icon),
      );
    }

    return Container(
      key: ValueKey(id),
      padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
      decoration: BoxDecoration(
        color: isChosen ? palette.line : null,
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 8,
        children: [
          PersonPicture(id: id, name: person.name, size: 26),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  person.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16),
                ),
                if (mayMove)
                  Semantics(
                    liveRegion: isChosen,
                    child: Text(
                      words,
                      style: TextStyle(fontSize: 14, color: palette.muted),
                    ),
                  ),
              ],
            ),
          ),
          arrow(Icons.chevron_left, 'left', toTheLeft: true),
          arrow(Icons.chevron_right, 'right', toTheLeft: false),
        ],
      ),
    );
  }
}
