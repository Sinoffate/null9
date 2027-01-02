import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'entry_window.dart';
import 'incident.dart';
import 'incident_parts.dart';
import 'incident_words.dart';
import 'timeline_entries.dart';
import 'write_up_window.dart';

/// Opens it again, and says so if that does not work.
Future<void> openIncidentAgain(
  BuildContext context,
  Session session,
  Incident incident,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await session.openAgain(incident.id);
  } on ApiException catch (error) {
    tellProblem(messenger, error.message);
  }
}

/// Who sorts it out and what happened, beside the channel for something that broke.
class TimelineTab extends StatefulWidget {
  const TimelineTab({
    super.key,
    required this.session,
    required this.channel,
    required this.incident,
    required this.onOpenMessage,
  });

  final Session session;
  final Channel channel;
  final Incident incident;
  final void Function(Message message) onOpenMessage;

  @override
  State<TimelineTab> createState() => _TimelineTabState();
}

class _TimelineTabState extends State<TimelineTab> {
  /// How long it is broken changes each minute.
  late final Timer _minutes;
  bool _isBusy = false;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.incidents.show(widget.incident.id);
    _minutes = Timer.periodic(
      const Duration(minutes: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _session.incidents.hide(widget.incident.id);
    _minutes.cancel();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() what) async {
    if (_isBusy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      await what();
    } on ApiException catch (error) {
      tellProblem(messenger, error.message);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  /// Who was in charge last, as far as the timeline says.
  String? _lastLeader(List<TimelineEntry> entries) {
    for (final entry in entries.reversed) {
      switch (entry.kind) {
        case EntryKind.takenOver:
          return entry.addedByName;
        case EntryKind.opened:
          return entry.personName;
        default:
      }
    }
    return null;
  }

  Widget _leader(
    BuildContext context,
    Incident incident,
    List<TimelineEntry> entries,
  ) {
    final ownId = _session.account.id;
    final id = incident.inCharge;
    final name = incident.inChargeName ?? '';
    final took = howLong(
      (incident.endedAt ?? DateTime.now()).difference(incident.beganAt),
    );
    final takesOver =
        !incident.isOver && id != ownId && _session.mayOpenIncidents;
    void takeOver() =>
        unawaited(_do(() => _session.incidents.takeOver(incident)));
    if (id == null && !incident.isOver) {
      return StateCard(
        icon: leadingIcon,
        title: 'Nobody is in charge',
        text: switch (_lastLeader(entries)) {
          final name? => '$name has left the server.',
          null => 'Broken for $took',
        },
        actions: [
          if (takesOver)
            FilledButton(
              onPressed: _isBusy ? null : takeOver,
              child: const Text('Take over'),
            ),
        ],
      );
    }
    return StateCard(
      icon: incident.isOver ? Icons.check : leadingIcon,
      picture: incident.isOver || id == null
          ? null
          : PersonPicture(id: id, name: name, size: 30, takesFocus: false),
      title: incident.isOver
          ? 'It works again'
          : id == ownId
          ? 'You are in charge'
          : '$name is in charge',
      text: 'Broken for $took',
      trailing: takesOver
          ? TextButton(
              onPressed: _isBusy ? null : takeOver,
              child: const Text('Take over'),
            )
          : null,
    );
  }

  Widget _add(BuildContext context, Incident incident) {
    final muted = context.palette.muted;
    if (!widget.channel.may('send_messages')) {
      return Row(
        spacing: 10,
        children: [
          Icon(Icons.lock_outline, size: 18, color: muted),
          Expanded(
            child: Text(
              'Only people who may write here can add to the timeline.',
              style: TextStyle(fontSize: 15, color: muted),
            ),
          ),
        ],
      );
    }
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        alignment: AlignmentDirectional.centerStart,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(48, 44),
        textStyle: TextStyle(fontFamily: context.palette.font, fontSize: 16),
        foregroundColor: muted,
      ),
      onPressed: () => unawaited(addEntry(context, _session, incident)),
      child: const Row(
        spacing: 10,
        children: [Icon(Icons.add, size: 20), Text('Add an entry')],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session.incidents,
    builder: (context, _) {
      final store = _session.incidents;
      final timeline = store.of(widget.incident.id);
      // The channel knows who is in charge before the timeline is there.
      final incident = timeline?.incident ?? widget.incident;
      final inset = context.palette.threadInset;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(inset, 10, inset, 16),
              children: [
                _leader(context, incident, timeline?.entries ?? const []),
                if (!incident.isOver) ...[
                  const SizedBox(height: 10),
                  _add(context, incident),
                ],
                const SizedBox(height: 8),
                if (timeline != null)
                  TimelineEntries(
                    session: _session,
                    channel: widget.channel,
                    timeline: timeline,
                    onOpenMessage: widget.onOpenMessage,
                  )
                else if (store.hasFailed(incident.id))
                  StateCard(
                    icon: brokenIcon,
                    title: 'The timeline could not be loaded',
                    text: 'Check your connection.',
                    actions: [
                      OutlinedButton(
                        onPressed: () => unawaited(store.load(incident.id)),
                        child: const Text('Try again'),
                      ),
                    ],
                  )
                else
                  const Center(child: Text('Loading the timeline…')),
              ],
            ),
          ),
          if (!incident.isOver && _session.mayEnd(incident))
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 14),
              child: FilledButton.icon(
                onPressed: () => unawaited(
                  writeItUp(context, _session, widget.channel, incident),
                ),
                icon: const Icon(Icons.check, size: 18),
                label: const Text('It works again…'),
              ),
            ),
        ],
      );
    },
  );
}
