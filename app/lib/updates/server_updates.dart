import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../certificates/card_order.dart';
import '../keep_light/waiting.dart';
import '../message_body/message_body.dart';
import '../own_login/models.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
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
/// Where the host turned that on, a button here updates it.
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
  static const _pause = Duration(seconds: 3);

  /// How long to wait for the helper to begin, and for a server that is away.
  static const _tilItBegins = Duration(seconds: 30);
  static const _tilItIsBack = Duration(minutes: 20);

  bool _isChecking = false;
  String? _problem;

  ServerVersion? _last;

  /// What the helper said before the person pressed the button, until it says something
  /// else.
  ServerUpdate? _before;
  bool _hasAsked = false;
  bool _isAway = false;

  /// Time spent waiting for something new.
  Duration _waited = Duration.zero;
  int _round = 0;
  Timer? _timer;

  bool get _isWorking =>
      _before != null || _last?.update?.state == ServerUpdateState.working;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// What the server answered, and the notes that came with this app. The app is often
  /// newer than the server, and then this needs no other network.
  Future<(ServerVersion?, List<Release>)> _load() async {
    final version = await _askVersion();
    final notes = await loadPatchNotes();
    return (
      version,
      [
        for (final note in notes)
          if (note.isReleased) note,
      ],
    );
  }

  /// During an update, a server that does not answer is no surprise.
  Future<ServerVersion?> _askVersion() async {
    ServerVersion? version;
    try {
      version = await widget.session.api.serverVersion();
    } on ApiException catch (error) {
      if (!_isWorking || error.problem == ApiProblem.signedOut) rethrow;
      _isAway = true;
      _keepLooking();
      return _last;
    }
    final update = version?.update;
    if (_isAway || !(update?.isSameAs(_last?.update ?? update) ?? true)) {
      _waited = Duration.zero;
    }
    if (_isWorking && update == null) {
      _problem =
          'The part of the server that updates it stopped answering. Look at '
          'it on its machine.';
    }
    _isAway = false;
    _last = version;
    if (_before case final before?
        when update == null ||
            !update.isSameAs(before) ||
            _waited >= _tilItBegins) {
      if (update != null && update.isSameAs(before)) {
        _problem = 'The server has not begun. Try again in a minute.';
      }
      _before = null;
    }
    if (_isWorking) _keepLooking();
    return version;
  }

  void _keepLooking() {
    _timer?.cancel();
    if (_waited >= _tilItIsBack) return;
    _timer = Timer(_pause, () {
      _waited += _pause;
      setState(() => _round++);
    });
  }

  Future<void> _update(ServerUpdate update) async {
    final TwoFactorStatus status;
    try {
      status = await widget.session.api.twoFactor();
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
      return;
    }
    if (!mounted) return;
    final hasAsked = await showDialog<bool>(
      context: context,
      builder: (context) => PasswordAndProof(
        session: widget.session,
        status: status,
        title: 'Update the server?',
        text:
            'This ends all calls, and nobody can use the server for a few '
            'minutes. It backs up its database first, and goes back to the old '
            'version if the new one does not start.',
        action: 'Update server',
        purpose: CardPurpose.updateServer,
        aim: LoginAim.updateServer,
        onAction: (who, proof) async {
          await widget.session.api.updateServer(who, proof: proof);
          if (context.mounted) Navigator.pop(context, true);
        },
      ),
    );
    if (hasAsked != true || !mounted) return;
    setState(() {
      _problem = null;
      _hasAsked = true;
      _before = update;
      _waited = Duration.zero;
    });
    _keepLooking();
  }

  Future<void> _check(UpdateChecks checks, ServerVersion? version) async {
    setState(() {
      _isChecking = true;
      _problem = null;
    });
    String? problem;
    try {
      await checks.look(
        downTo: version?.number,
        forTestServer: version?.getsTests ?? false,
      );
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
        version: (widget.session.liveStatus.value.isConnected, _round),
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
    final known = [
      for (final release in [...ownNotes, ...?latest])
        if (!release.version.isTest || (version?.getsTests ?? false)) release,
    ];
    final newer = version?.newerIn(known) ?? const [];
    final needsUpdate = version == null || newer.isNotEmpty;
    final update = version?.update;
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
        if (_isWorking)
          _progress(update)
        else if (update != null &&
            (update.state == ServerUpdateState.failed ||
                update.state == ServerUpdateState.done && _hasAsked))
          Semantics(
            liveRegion: true,
            child: Note(
              icon: update.state == ServerUpdateState.done
                  ? Icons.check_circle_outline
                  : Icons.warning_amber_rounded,
              text: update.says,
            ),
          ),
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
        if (version != null && !version.isReleased && newer.isNotEmpty)
          const Text(
            'This server was built by hand, so Null9 cannot tell how new it is. '
            'It may already have this version.',
            style: TextStyle(fontSize: 16),
          ),
        if (needsUpdate && update == null)
          const Text(
            'You update it on the machine that it runs on. That ends calls in '
            'progress, so pick a quiet moment, and make a backup first. The '
            'guide also says how to turn on updates from here.',
            style: TextStyle(fontSize: 16),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 16,
          children: [
            if (needsUpdate && update != null)
              FilledButton(
                onPressed: _isWorking ? null : () => _update(update),
                child: const Text('Update server'),
              )
            else if (needsUpdate)
              FilledButton(
                onPressed: _openGuide,
                child: const Text('Show how to update'),
              ),
            if (version != null)
              OutlinedButton(
                onPressed: _isChecking || _isWorking
                    ? null
                    : () => _check(checks, version),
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

  Widget _progress(ServerUpdate? update) {
    if (_waited >= _tilItIsBack) {
      return const Note(
        text:
            'The server has said nothing new for 20 minutes. Look at it on its '
            'machine.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const WaitingBar(semanticsLabel: 'Updating the server'),
        Semantics(
          liveRegion: true,
          child: Text(
            _isAway
                ? 'The server is away while it updates. This can take a few '
                      'minutes.'
                : _before != null || update == null
                ? 'Asking the server to update…'
                : update.says,
            style: const TextStyle(fontSize: 16),
          ),
        ),
      ],
    );
  }
}
