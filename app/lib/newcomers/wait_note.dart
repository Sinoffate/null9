import 'dart:async';
import 'dart:math';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/timeouts.dart';
import '../screens/parts.dart';

/// Stands in place of what someone can't use who only reads for now. Null for everyone else.
Widget? onlyReadsNote(ServerDetails? server) => switch (server) {
  ServerDetails(:final timedOutUntil?) => TimeoutNote(until: timedOutUntil),
  ServerDetails(:final writesAt?, :final id) => NewHereNote(
    key: ValueKey(id),
    writesAt: writesAt,
  ),
  _ => null,
};

/// How long it still takes, such as "8 minutes". Rounded up, so that nobody is let down.
String waitText(DateTime until) {
  final seconds = max(1, until.difference(DateTime.now()).inSeconds);
  final minutes = (seconds / 60).ceil();
  return minutes < 120
      ? unitText(minutes, 'minute')
      : unitText((minutes / 60).ceil(), 'hour');
}

/// Counts down until a new member can write.
class NewHereNote extends StatefulWidget {
  const NewHereNote({
    super.key,
    required this.writesAt,
    this.isPreview = false,
  });

  final DateTime writesAt;

  /// Whether it is about other people, so that no screen reader says it by itself.
  final bool isPreview;

  @override
  State<NewHereNote> createState() => _NewHereNoteState();
}

class _NewHereNoteState extends State<NewHereNote> {
  late final Timer _tick;

  String get _text =>
      'You can write and join calls in ${waitText(widget.writesAt)}. Look '
      'around until then.';

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));
    if (widget.isPreview) return;
    // Once, and not again for each minute that goes by.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          'Welcome! $_text',
          TextDirection.ltr,
        ),
      );
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Note(
    icon: Icons.waving_hand_outlined,
    title: 'Welcome!',
    text: _text,
    isLive: false,
  );
}
