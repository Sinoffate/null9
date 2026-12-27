import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../message_body/message_body.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'release.dart' hide Note;
import 'release_source.dart';
import 'server_version.dart';
import 'update_checks.dart';
import 'update_question.dart';
import 'updates_view.dart';

/// How to update a server. Never taken from the network.
final updateGuide = Uri.https(
  'github.com',
  '/Sinoffate/null9/blob/main/docs/self-hosting.md',
).replace(fragment: 'update');

/// The version the server runs, and what came out since, for the people who run it.
/// Nothing here changes the server.
class ServerUpdatesPage extends StatefulWidget {
  const ServerUpdatesPage({
    super.key,
    required this.session,
    this.openLink = openInBrowser,
  });

  final Session session;
  final OpenLink openLink;

  @override
  State<ServerUpdatesPage> createState() => _ServerUpdatesPageState();
}

class _ServerUpdatesPageState extends State<ServerUpdatesPage> {
  bool _isChecking = false;
  String? _problem;

  /// What the server answered, and the notes that came with this app. The app is often
  /// newer than the server, and then this needs no other network.
  Future<(ServerVersion?, List<Release>)> _load() async {
    final version = await widget.session.api.serverVersion();
    final notes = await loadPatchNotes();
    return (
      version,
      [
        for (final note in notes)
          if (note.isReleased) note,
      ],
    );
  }

  Future<void> _check(UpdateChecks checks, ServerVersion? version) async {
    setState(() {
      _isChecking = true;
      _problem = null;
    });
    String? problem;
    try {
      await checks.look(downTo: version?.number);
    } on UpdateCheckException catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _isChecking = false;
      _problem = problem;
    });
  }

  Future<void> _openGuide() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var isOpen = false;
    try {
      isOpen = await widget.openLink(updateGuide);
    } on Exception {
      // The message below covers it.
    }
    if (isOpen) return;
    await Clipboard.setData(ClipboardData(text: '$updateGuide'));
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Could not open a browser. The address is copied.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Loaded(
        // After a restart, which may have been an update.
        version: widget.session.liveStatus.value.isConnected,
        load: _load,
        builder: (context, loaded, _) => _page(context, loaded.$1, loaded.$2),
      ),
    ),
  );

  Widget _page(
    BuildContext context,
    ServerVersion? version,
    List<Release> ownNotes,
  ) {
    final checks = UpdateScope.maybeOf(context)!;
    final latest = checks.latest;
    // Servers have no test versions of their own.
    final known = [
      for (final release in [...ownNotes, ...?latest])
        if (!release.version.isTest) release,
    ];
    final newer = version?.newerIn(known) ?? const [];
    final needsUpdate = version == null || newer.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        if (version == null)
          const Note(
            text:
                'This server is from before Null9 could tell its version. '
                'Update it to see that here.',
          )
        else ...[
          SectionTitle('This server runs Null9 ${version.number}'),
          if (!version.isReleased)
            const Muted('A test build, from before that version was released.'),
        ],
        if (newer.isNotEmpty)
          Note(
            icon: Icons.download_outlined,
            text: 'Null9 ${newer.first.version} is out.',
          )
        else if (version != null && latest != null && !_isChecking)
          Semantics(
            liveRegion: true,
            child: const Text(
              'No newer version is out.',
              style: TextStyle(fontSize: 16),
            ),
          ),
        if (needsUpdate)
          const Text(
            'You update it on the machine that it runs on. That ends calls in '
            'progress, so pick a quiet moment, and make a backup first.',
            style: TextStyle(fontSize: 16),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 16,
          children: [
            if (needsUpdate)
              FilledButton(
                onPressed: _openGuide,
                child: const Text('Show how to update'),
              ),
            if (version != null)
              OutlinedButton(
                onPressed: _isChecking ? null : () => _check(checks, version),
                child: Text(_isChecking ? 'Checking…' : 'Check for updates'),
              ),
          ],
        ),
        if (version != null) ...[
          if (_problem case final problem?) Problem(problem),
          Muted(
            testUpdates == null
                ? 'Your app asks GitHub, where Null9 is published, for the '
                      'list of versions. GitHub sees your internet address, as '
                      'any website does, and nothing about this server.'
                : 'This is a test build of the app. It asks $testUpdates and '
                      'not GitHub.',
          ),
        ],
        if (newer.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('What is new'),
              // Each has the space above it.
              for (final release in newer) ReleaseNotes(release),
            ],
          ),
      ],
    );
  }
}
