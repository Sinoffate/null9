import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../hotkeys/hotkey_choices.dart';
import '../permissions/parts.dart' show attemptWith;
import '../screens/menu_parts.dart';
import '../state/session.dart';
import 'counter_hotkeys.dart';
import 'counter_windows.dart';
import 'counter_words.dart';
import 'counters_scope.dart';
import 'obs_file.dart';
import 'on_my_stream.dart';

/// What this person can do with [counter] beside counting. [before] is called first, and
/// [overflowAxis] is as in [MenuRow].
List<List<Widget>> counterMenu(
  BuildContext context,
  Session session,
  Channel channel,
  Counter counter, {
  VoidCallback? before,
  Axis overflowAxis = Axis.horizontal,
}) {
  final scope = CountersScope.of(context);
  final kept = scope?.kept;
  final hotkeys = scope?.hotkeys;
  final stream = session.ownStreamIn(channel.id);
  final isOnStream = stream?.streamCounter?.counterId == counter.id;
  // The window of a menu or a sheet is gone by the time that this is pressed.
  VoidCallback opens(Future<void> Function(BuildContext context) window) => () {
    unawaited(window(context));
    before?.call();
  };
  return [
    [
      if (hotkeys != null && kept != null && mayCount(channel))
        MenuRow(
          overflowAxis: overflowAxis,
          icon: Icons.keyboard_outlined,
          text: 'Hotkeys…',
          typed:
              hotkeys
                  .choices[CounterHotkey(counter.id, CounterStep.more)]
                  ?.label ??
              hotkeys
                  .choices[CounterHotkey(counter.id, CounterStep.less)]
                  ?.label ??
              'None',
          onPressed: opens(
            (context) => showCounterHotkeys(
              context,
              hotkeys: hotkeys,
              kept: kept,
              channel: channel,
              counter: counter,
            ),
          ),
        ),
      if (stream != null)
        isOnStream
            ? MenuRow(
                overflowAxis: overflowAxis,
                icon: Icons.desktop_access_disabled_outlined,
                text: 'Take it off my stream',
                onPressed: () {
                  unawaited(
                    attemptWith(
                      ScaffoldMessenger.of(context),
                      session,
                      () => session.hideCounterOn(stream),
                    ),
                  );
                  before?.call();
                },
              )
            : MenuRow(
                overflowAxis: overflowAxis,
                icon: Icons.desktop_windows_outlined,
                text: 'Show on my stream…',
                onPressed: opens(
                  (context) => showOnMyStream(
                    context,
                    session: session,
                    stream: stream,
                    counter: counter,
                  ),
                ),
              ),
      if (kept != null)
        kept.fileOf(counter.id) == null
            ? MenuRow(
                overflowAxis: overflowAxis,
                icon: Icons.insert_drive_file_outlined,
                text: 'Text file for OBS…',
                onPressed: opens(
                  (context) => showObsFile(
                    context,
                    kept: kept,
                    channel: channel,
                    counter: counter,
                  ),
                ),
              )
            : MenuRow(
                overflowAxis: overflowAxis,
                icon: Icons.insert_drive_file_outlined,
                text: 'Stop the text file',
                onPressed: () => kept.stopFile(counter.id),
              ),
    ],
    if (mayChangeCounters(channel))
      [
        MenuRow(
          overflowAxis: overflowAxis,
          icon: Icons.edit_outlined,
          text: 'Change the name or number…',
          onPressed: opens(
            (context) => showChangeCounter(context, session, counter),
          ),
        ),
        MenuRow(
          overflowAxis: overflowAxis,
          icon: Icons.delete_outline,
          text: 'Remove…',
          isHarmful: true,
          onPressed: opens(
            (context) => showRemoveCounter(context, session, counter),
          ),
        ),
      ],
  ];
}
