import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'log_text.dart';
import 'models.dart';
import 'parts.dart';
import 'timeouts.dart';

/// Who changed what, the newest first.
class LogView extends StatefulWidget {
  const LogView({super.key, required this.session});

  final Session session;

  @override
  State<LogView> createState() => _LogViewState();
}

class _LogViewState extends State<LogView> {
  String? _action;
  String? _actorId;
  String? _userId;

  List<LogEntry>? _entries;
  bool _hasMore = false;
  bool _isBusy = false;
  String? _problem;

  /// Changes with the filters, so that a late answer to old ones is dropped.
  int _attempt = 0;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Loads the newest entries, or those after the ones that are there.
  Future<void> _load({bool isMore = false}) async {
    final attempt = ++_attempt;
    setState(() {
      _isBusy = true;
      _problem = null;
      if (!isMore) _entries = null;
    });
    LogPage? page;
    String? problem;
    try {
      page = await _session.api.permissions.log(
        _session.serverId!,
        before: isMore ? _entries?.lastOrNull?.id : null,
        action: _action,
        actorId: _actorId,
        userId: _userId,
      );
    } on ApiException catch (error) {
      problem = error.message;
    }
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
      if (page == null) return;
      _entries = [...?_entries, ...page.entries];
      _hasMore = page.hasMore;
    });
  }

  Widget _personFilter(
    String label,
    String none,
    String? userId,
    void Function(String?) onPicked,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      Text(label, style: const TextStyle(fontSize: 15)),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton(
            onPressed: () async {
              final picked = await pickPerson(context, _session, title: label);
              if (picked == null) return;
              onPicked(picked);
              unawaited(_load());
            },
            child: Text(userId == null ? none : _session.nameOf(userId)),
          ),
          if (userId != null)
            IconButton(
              tooltip: '$label: $none',
              onPressed: () {
                onPicked(null);
                unawaited(_load());
              },
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    ],
  );

  Widget _entry(LogEntry entry) {
    final actorId = entry.actorId;
    final name = logActor(_session, entry);
    final isDeleted = actorId == null && entry.isByServer == false;
    final text = logText(_session, entry);
    final reason = logReason(entry);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.line)),
      ),
      child: Row(
        spacing: 14,
        children: [
          if (actorId == null)
            Icon(
              isDeleted ? Icons.person_off_outlined : Icons.dns_outlined,
              size: 28,
            )
          else
            PersonPicture(
              id: actorId,
              name: _session.nameOf(actorId),
              size: 28,
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      if (name != null)
                        TextSpan(
                          text: '$name ',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isDeleted ? context.palette.muted : null,
                          ),
                        ),
                      TextSpan(text: text),
                    ],
                  ),
                  style: const TextStyle(fontSize: 16),
                ),
                Muted(
                  [
                    momentText(context, entry.createdAt),
                    if (reason != null) 'Reason: $reason',
                  ].join('. '),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            SizedBox(
              width: 300,
              child: DropdownButtonFormField<String?>(
                initialValue: _action,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'What'),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Everything'),
                  ),
                  for (final MapEntry(:key, :value) in logActions.entries)
                    // They come with the next release.
                    if (_session.triesNext || !key.startsWith('emoji_'))
                      DropdownMenuItem(value: key, child: Text(value)),
                ],
                onChanged: (action) {
                  _action = action;
                  unawaited(_load());
                },
              ),
            ),
            _personFilter('Who did it', 'Anyone', _actorId, (id) {
              _actorId = id;
            }),
            _personFilter('To whom', 'Anyone', _userId, (id) => _userId = id),
            OutlinedButton.icon(
              onPressed: _isBusy ? null : _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Look again'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (entries != null)
          for (final entry in entries) _entry(entry),
        if (entries != null && entries.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Nothing in the last 90 days.',
              style: TextStyle(fontSize: 16),
            ),
          ),
        const SizedBox(height: 12),
        if (_problem case final problem?)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: () => _load(isMore: _entries != null),
              child: const Text('Try again'),
            ),
          )
        else if (_isBusy)
          const Text('Loading…')
        else if (_hasMore)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => _load(isMore: true),
              child: const Text('Show older'),
            ),
          ),
      ],
    );
  }
}
