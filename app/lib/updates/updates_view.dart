import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'release.dart';
import 'release_source.dart';

/// The installed version, a check for newer ones, and the patch notes.
class UpdatesView extends StatefulWidget {
  const UpdatesView({super.key, this.source = const GitHubReleases()});

  final ReleaseSource source;

  @override
  State<UpdatesView> createState() => _UpdatesViewState();
}

class _UpdatesViewState extends State<UpdatesView> {
  /// Comes with the app, newest first, so it needs no network. The first entry
  /// is the installed version: a test keeps it equal to pubspec.yaml.
  List<Release> _installed = const [];
  List<Release>? _newer;
  String? _problem;
  bool _isChecking = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final text = await rootBundle.loadString('CHANGELOG.md', cache: false);
    if (mounted) setState(() => _installed = parseChangelog(text));
  }

  Future<void> _check() async {
    setState(() {
      _isChecking = true;
      _problem = null;
      _newer = null;
    });
    List<Release>? newer;
    String? problem;
    try {
      final current = _installed.first.version;
      newer = [
        for (final release in await widget.source.fetch())
          if (release.version.compareTo(current) > 0) release,
      ];
    } on UpdateCheckException catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _isChecking = false;
      _newer = newer;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_installed.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final theme = Theme.of(context);
    final newer = _newer;
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'You have Null9 ${_installed.first.version}',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              onPressed: _isChecking ? null : _check,
              child: Text(_isChecking ? 'Checking…' : 'Check for updates'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'This asks GitHub, where Null9 is published, for the list of '
            'versions. GitHub sees your internet address, as any website '
            'does. Null9 asks only when you press the button.',
            style: theme.textTheme.bodySmall,
          ),
          if (_problem case final problem?) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(
                problem,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ],
          if (newer != null) ...[
            const SizedBox(height: 16),
            if (newer.isEmpty)
              Semantics(
                liveRegion: true,
                child: const Text('No newer version is out.'),
              )
            else
              _NewerVersions(newer),
          ],
          const SizedBox(height: 32),
          Semantics(
            header: true,
            child: Text('Patch notes', style: theme.textTheme.titleLarge),
          ),
          for (final release in _installed) _ReleaseNotes(release),
        ],
      ),
    );
  }
}

class _NewerVersions extends StatelessWidget {
  const _NewerVersions(this.releases);

  final List<Release> releases;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              header: true,
              child: Text(
                'Null9 ${releases.first.version} is out',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            const Text('Get it from:'),
            const Text(releasesPage),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () =>
                  Clipboard.setData(const ClipboardData(text: releasesPage)),
              child: const Text('Copy address'),
            ),
            for (final release in releases) _ReleaseNotes(release),
          ],
        ),
      ),
    );
  }
}

class _ReleaseNotes extends StatelessWidget {
  const _ReleaseNotes(this.release);

  final Release release;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text('${release.version}', style: text.titleMedium),
        ),
        if (release.label case final label?) Text(label, style: text.bodySmall),
        for (final note in release.notes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: switch (note.kind) {
              NoteKind.heading => Text(note.text, style: text.titleSmall),
              NoteKind.paragraph => Text(note.text),
              NoteKind.item => Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ExcludeSemantics(child: Text('•  ')),
                  Expanded(child: Text(note.text)),
                ],
              ),
            },
          ),
      ],
    );
  }
}
