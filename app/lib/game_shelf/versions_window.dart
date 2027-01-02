import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Loaded, Muted, problemText;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'audience.dart';
import 'covered_field.dart';
import 'shelf.dart';
import 'shelf_parts.dart';
import 'shelf_words.dart';

/// What a section said in the last 30 days. Any of it can count again.
class VersionsWindow extends StatefulWidget {
  const VersionsWindow({
    super.key,
    required this.session,
    required this.game,
    required this.section,
  });

  final Session session;
  final ShelfGame game;
  final ShelfSection section;

  @override
  State<VersionsWindow> createState() => _VersionsWindowState();
}

class _VersionsWindowState extends State<VersionsWindow> {
  final _uncovered = Uncovered();

  /// The one on screen. Null for the list.
  SectionVersion? _open;
  bool _isBusy = false;
  String? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _uncovered.isStreaming = StreamerScope.hidesDetails(context);
  }

  @override
  void dispose() {
    _uncovered.dispose();
    super.dispose();
  }

  String _by(SectionVersion version) {
    final name = shelfAuthor(widget.session, version.change);
    return name == 'you' ? 'You' : name;
  }

  Future<void> _use(OldSection old) async {
    final session = widget.session;
    final section = widget.section;
    final api = session.api.shelf;
    var roleIds = section.roleIds;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      // A password from before may be one that not everyone should read.
      final fresh = old.fields.where(
        (field) => !section.fields.contains(field),
      );
      if (roleIds == null && fresh.isNotEmpty) {
        final everyone = await api.readers(
          widget.game.serverId,
          roleIds: null,
          gameId: widget.game.id,
        );
        if (!mounted) return;
        final staysOpen = await askAboutOpen(
          context,
          adding: fresh.map((field) => field.kind),
          people: everyone.length,
        );
        if (staysOpen == null) return;
        if (!staysOpen) roleIds = const [];
      }
      await api.changeSection(
        section.id,
        revision: section.revision,
        contents: SectionContents(
          title: old.title,
          text: old.text,
          fields: old.fields,
          fileIds: [
            for (final file in old.files)
              if (!file.isGone) file.id,
          ],
        ),
        roleIds: (roleIds,),
      );
      await session.shelves.load(widget.game.serverId);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      _problem = error.problem == ApiProblem.conflict
          ? 'Someone else changed this section just now. Close this and look '
                'at it again first.'
          : problemText(session, error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Widget _list(List<SectionVersion> all) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, version) in all.indexed)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.palette.line)),
          ),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      index == 0
                          ? 'Now'
                          : shelfTime(context, version.change.at),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Muted(
                      index == 0
                          ? '${_by(version)}, '
                                '${shelfTimeWithin(context, version.change.at)}'
                          : _by(version),
                    ),
                  ],
                ),
              ),
              if (index > 0)
                OutlinedButton(
                  onPressed: () => setState(() => _open = version),
                  child: const Text('Look'),
                ),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Muted(
        all.length < 2
            ? 'There is no earlier version from the last 30 days.'
            : 'An older version that you use again becomes a new one, so '
                  'nothing is lost.',
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final api = widget.session.api.shelf;
    final open = _open;
    if (open == null) {
      return CallWindow(
        title: 'Earlier versions of "${widget.section.title}"',
        close: 'Close',
        children: [
          Loaded(
            key: const ValueKey('all'),
            load: () => api.versions(widget.section.id),
            version: null,
            builder: (context, all, _) => _list(all),
          ),
        ],
      );
    }
    return CallWindow(
      title: open.title,
      width: 560,
      actions: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => setState(() => _open = null),
          child: const Text('All versions'),
        ),
      ],
      children: [
        Muted('${_by(open)}, ${shelfTimeWithin(context, open.change.at)}'),
        Loaded<OldSection>(
          key: ValueKey(open.id),
          load: () => api.version(open.id),
          version: null,
          builder: (context, old, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              SectionBody(
                session: widget.session,
                place: old.id,
                text: old.text,
                fields: old.fields,
                files: old.files,
                uncovered: _uncovered,
                author: old.change.byName,
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton(
                  onPressed: _isBusy ? null : () => unawaited(_use(old)),
                  child: const Text('Use this one again'),
                ),
              ),
            ],
          ),
        ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }
}
