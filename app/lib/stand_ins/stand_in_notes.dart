import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show attempt;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'stand_in_notices.dart';
import 'stand_in_words.dart';

/// The notices about stand-ins at the top of the window. Streamer mode holds all of them but
/// the owner's own two, which can't wait.
class StandInNotes extends StatelessWidget {
  const StandInNotes({
    super.key,
    required this.session,
    required this.memory,
    required this.streamerMode,
    required this.onWindow,
    required this.onTakeBack,
    required this.onAway,
    required this.onPick,
    required this.onAbout,
  });

  final Session session;
  final StandInMemory memory;
  final StreamerMode streamerMode;

  /// Each gets the id of a server.
  final ValueChanged<String> onWindow;
  final ValueChanged<String> onTakeBack;
  final ValueChanged<String> onAway;
  final ValueChanged<String> onPick;
  final ValueChanged<StandInNote> onAbout;

  static const _urgent = {
    StandInNoteKind.ownerWanted,
    StandInNoteKind.youAreBack,
  };

  Future<void> _close(StandInNote note) async {
    memory.close(note);
    if (!note.isNews) return;
    try {
      await session.api.standIns.seen(note.serverId);
      await session.standIns.load();
    } on ApiException {
      // It stays closed on this device.
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      memory,
      streamerMode,
      session.here.isWaiting,
    ]),
    builder: (context, _) => Column(
      children: [
        for (final note in memory.notes)
          if (_urgent.contains(note.kind) || !streamerMode.holdsBack)
            Padding(
              key: ValueKey(note.id),
              padding: context.palette.notice,
              child: _note(context, note),
            ),
      ],
    ),
  );

  Widget _note(BuildContext context, StandInNote note) {
    final StandInNote(:serverId, :server, :owner, :person) = note;
    final api = session.api.standIns;
    final gotIt = _button('Got it', () => unawaited(_close(note)));
    final look = _button('Look at it', () => onWindow(serverId));
    Future<void> change(Future<void> Function() action) async {
      if (await attempt(context, session, action)) {
        await session.standIns.load();
      }
    }

    final (icon, title, text, buttons) = switch (note.kind) {
      StandInNoteKind.ownerWanted => (
        Icons.warning_amber_rounded,
        '$person gets $server ${inDays(note.daysLeft ?? 1)}.',
        'Press any key or click to stop it.'
            '${session.here.isWaiting.value ? ' Waits for the connection.' : ''}',
        const <Widget>[],
      ),
      StandInNoteKind.youAreBack => (
        Icons.check_circle_outline,
        'You are back, so $server stays yours.',
        "$person had begun to step in. You don't have to do anything.",
        [_button('Look at it', () => onAway(serverId)), gotIt],
      ),
      StandInNoteKind.theyStopped => (
        Icons.check_circle_outline,
        '$server stays yours.',
        '$person had begun to step in, and called it off.',
        [_button('Look at it', () => onAway(serverId)), gotIt],
      ),
      StandInNoteKind.stillRight => (
        Icons.person_outline,
        '$person is your stand-in. Is that still right?',
        '${note.wasStepping ? '$person had begun to step in, and your coming back stopped it. ' : ''}'
            '$server was moved or restored. An older state can bring back a '
            'stand-in you had removed.',
        [
          _button(
            'No, end it',
            () => unawaited(change(() => api.end(serverId))),
          ),
          FilledButton(
            onPressed: () => unawaited(change(() => api.seen(serverId))),
            child: const Text('Yes'),
          ),
        ],
      ),
      StandInNoteKind.asked => (
        Icons.person_add_alt,
        '$owner asks you to be the stand-in for $server.',
        'You can answer for ${daysText(note.daysLeft ?? 14)}.',
        [
          _button('Later', () => memory.close(note)),
          FilledButton(
            onPressed: () => onWindow(serverId),
            child: const Text('Read more'),
          ),
        ],
      ),
      StandInNoteKind.canStepIn => (
        Icons.person_outline,
        'You can step in for $owner.',
        '$owner has not used Null9 for a long time.',
        [gotIt, look],
      ),
      StandInNoteKind.steppingIn => (
        Icons.person_outline,
        'You are stepping in for $owner.',
        'Was that not you? Call it off and change your password.',
        [look, gotIt],
      ),
      StandInNoteKind.ownerIsBack => (
        Icons.check_circle_outline,
        '$owner is back.',
        '$server stays with $owner. You are still the stand-in.',
        [gotIt],
      ),
      StandInNoteKind.noLonger => (
        Icons.info_outline,
        'You are no longer the stand-in for $server.',
        '',
        [gotIt],
      ),
      StandInNoteKind.startedAnew => (
        Icons.info_outline,
        'Stepping in was called off.',
        '$server was moved or restored, so all days count anew.',
        [gotIt],
      ),
      StandInNoteKind.takeBack => (
        Icons.undo,
        (note.daysLeft ?? 1) <= 1
            ? 'Today is the last day to take $server back.'
            : '$server belongs to $person now.',
        (note.daysLeft ?? 1) <= 1
            ? ''
            : 'You can take it back. ${note.daysLeft} days are left.',
        [
          _button('Later', () => unawaited(_close(note))),
          FilledButton(
            onPressed: () => onTakeBack(serverId),
            child: const Text('Take it back…'),
          ),
        ],
      ),
      StandInNoteKind.yoursAgain => (
        Icons.check_circle_outline,
        '$server is yours again.',
        '',
        [
          if (session.triesLater)
            _button('Pick a stand-in…', () {
              memory.close(note);
              onPick(serverId);
            }),
          gotIt,
        ],
      ),
      StandInNoteKind.youOwnIt => (
        Icons.person_outline,
        'You own $server now.',
        '$owner can take it back for ${daysText(note.daysLeft ?? 30)}.',
        [_button('What that means', () => onAway(serverId)), gotIt],
      ),
      StandInNoteKind.newOwner => (
        Icons.person_outline,
        note.isOwn ? 'You own $server now.' : '$server now belongs to $person.',
        note.byHost
            ? 'Whoever runs the machine gave it to ${note.isOwn ? 'you' : 'them'}. '
                  'Before, it was $owner\'s.'
            : '$person took over from $owner, who was away for a long time.',
        [gotIt],
      ),
      StandInNoteKind.someoneStepsIn => (
        Icons.person_outline,
        '$person is stepping in for $owner.',
        '$person owns $server ${inDays(note.daysLeft ?? 1)}, if $owner '
            "doesn't come back.",
        [_button('What is this?', () => onAbout(note)), gotIt],
      ),
      StandInNoteKind.ownerStays => (
        Icons.check_circle_outline,
        'Nobody is stepping in for $owner any more.',
        '$server stays with $owner.',
        [gotIt],
      ),
    };
    return Note(
      icon: icon,
      title: title,
      text: text,
      isError: note.kind == StandInNoteKind.ownerWanted,
      isBelow:
          buttons.length > 1 && MediaQuery.sizeOf(context).width < phoneWidth,
      action: buttons.isEmpty
          ? null
          : Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: buttons,
            ),
    );
  }

  static Widget _button(String text, VoidCallback onPressed) =>
      OutlinedButton(onPressed: onPressed, child: Text(text));
}
