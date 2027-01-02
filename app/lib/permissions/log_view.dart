import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'log_details.dart';
import 'log_text.dart';
import 'models.dart';
import 'parts.dart';
import 'ranks.dart';
import 'timeouts.dart';

/// What comes after the next release.
const _laterActions = {
  'daily_message_set',
  'daily_message_removed',
  'welcome_updated',
};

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
  Place? _place;

  /// How far back to look. Null for everything that is kept.
  int? _days;
  bool _canFilterMore = false;

  /// The entries that show all their details.
  final _open = <String>{};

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
        placeId: _place?.id,
        since: switch (_days) {
          null => null,
          final days => DateTime.now().subtract(Duration(days: days)),
        },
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
      _canFilterMore = page.canFilterByPlaceAndTime;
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

  Widget _choice<T>(
    String label,
    String none,
    T? value,
    Map<T, String> choices,
    void Function(T?) onPicked, {
    double width = 220,
  }) => SizedBox(
    width: width,
    child: DropdownButtonFormField<T?>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(value: null, child: Text(none)),
        for (final MapEntry(:key, :value) in choices.entries)
          DropdownMenuItem(
            value: key,
            child: Text(value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (picked) {
        onPicked(picked);
        unawaited(_load());
      },
    ),
  );

  /// The groups and channels that are there now.
  Map<Place, String> get _places => {
    for (final group in _session.server?.groups ?? const <Group>[])
      Place.group(group.id): 'Group ${_session.pathOf(group)}',
    for (final channel in _session.server?.channels ?? const <Channel>[])
      Place.channel(channel.id): channel.name,
    // One that was deleted while it is picked.
    if (_place case final place? when _session.nameOfPlace(place) == null)
      place: 'A deleted channel or group',
  };

  Widget _allDetails(LogEntry entry) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 4),
    child: SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          for (final (label, value) in logDetails(context, _session, entry))
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: TextStyle(color: context.palette.muted),
                  ),
                  TextSpan(text: value),
                ],
              ),
              style: const TextStyle(fontSize: 15),
            ),
        ],
      ),
    ),
  );

  Widget _entry(LogEntry entry) {
    final actorId = entry.actorId;
    final name = logActor(_session, entry);
    final isDeleted = actorId == null && entry.isByServer == false;
    final text = logText(_session, entry);
    final reason = logReason(entry);
    final isOpen = _open.contains(entry.id);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.line)),
      ),
      child: Row(
        spacing: 14,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (actorId == null)
            Icon(
              isDeleted ? Icons.person_off_outlined : Icons.dns_outlined,
              size: 28,
            )
          else
            PersonPicture(
              id: actorId,
              name: logPersonName(_session, actorId, entry.actor),
              size: 28,
              showsFrame: false,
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
                if (isOpen) _allDetails(entry),
              ],
            ),
          ),
          IconButton(
            tooltip: isOpen ? 'Hide details' : 'Show details',
            onPressed: () => setState(
              () => isOpen ? _open.remove(entry.id) : _open.add(entry.id),
            ),
            icon: Icon(isOpen ? Icons.expand_less : Icons.expand_more),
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
            _choice<String>(
              'What',
              'Everything',
              _action,
              {
                for (final MapEntry(:key, :value) in logActions.entries)
                  // They come with later releases.
                  if ((_session.triesNext ||
                          !key.startsWith(
                            RegExp('emoji_|gif_|link_preview_'),
                          )) &&
                      (_session.triesNext || !key.startsWith('newcomer_')) &&
                      (_session.triesLater ||
                          key != 'moved_in' &&
                              !_laterActions.contains(key) &&
                              !key.startsWith('banner_') &&
                              !key.startsWith('badge_') &&
                              key != 'channel_copied' &&
                              !key.startsWith('event_') &&
                              !key.startsWith('form_') &&
                              !key.startsWith('shelf_') &&
                              !key.startsWith('game_news_') &&
                              !key.startsWith('tournament_')))
                    key: value,
              },
              (action) {
                _action = action;
              },
              width: 300,
            ),
            if (_canFilterMore) ...[
              _choice<Place>('Where', 'Anywhere', _place, _places, (place) {
                _place = place;
              }),
              _choice<int>('When', 'The last 90 days', _days, const {
                1: 'The last 24 hours',
                7: 'The last 7 days',
                30: 'The last 30 days',
              }, (days) => _days = days),
            ],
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
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _days == null ? 'Nothing in the last 90 days.' : 'Nothing found.',
              style: const TextStyle(fontSize: 16),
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
