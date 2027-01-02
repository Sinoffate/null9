import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../debug_log/debug_log_page.dart';
import '../message_body/message_body.dart' show OpenLink, openInBrowser;
import '../state/settings.dart';
import '../tour/tour.dart';
import '../tour/tour_layer.dart';
import 'feature_list.dart';
import 'release.dart';
import 'release_source.dart';
import 'update_checks.dart';
import 'update_question.dart';
import 'updater.dart';

/// The installed version, a check for newer ones, and the patch notes.
class UpdatesView extends StatefulWidget {
  const UpdatesView({
    super.key,
    this.source = const GitHubReleases(),
    this.settings,
    this.openLink = openInBrowser,
  });

  final ReleaseSource source;

  /// Null in the test client, which has nothing to turn on.
  final Settings? settings;

  final OpenLink openLink;

  @override
  State<UpdatesView> createState() => _UpdatesViewState();
}

class _UpdatesViewState extends State<UpdatesView> {
  List<Release> _installed = const [];
  List<Release>? _newer;
  String? _problem;
  bool _isChecking = false;

  /// The newest stable version that the last check found.
  AppVersion? _stable;

  AppVersion get _version => _installed.first.version;

  /// Whether to offer test versions. The test client can't choose.
  bool get _getsTests =>
      UpdateScope.maybeOf(context)?.getsTests(_version) ?? _version.isTest;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final notes = await loadPatchNotes();
    if (mounted) setState(() => _installed = notes);
  }

  Future<void> _check() async {
    setState(() {
      _isChecking = true;
      _problem = null;
      _newer = null;
    });
    List<Release>? newer;
    AppVersion? stable;
    String? problem;
    try {
      final current = _installed.first.version;
      final releases = await widget.source.fetch(withTests: _getsTests);
      newer = newerThan(current, releases);
      stable = releases
          .map((release) => release.version)
          .where((version) => !version.isTest)
          .firstOrNull;
    } on UpdateCheckException catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _isChecking = false;
      _newer = newer;
      _stable = stable;
      _problem = problem;
    });
  }

  Future<void> _chooseTests(UpdateChecks checks, bool getsTests) async {
    if (getsTests && !_version.isTest) {
      final isSure = await _confirm(
        title: 'Get test versions?',
        text:
            'They come out after every change, have faults, and may not work '
            'with a server that was not updated.\n\n'
            'They are also less protected. The keys for stable versions are kept '
            'away from GitHub, and the one for test versions is not. Someone who '
            'breaks into Null9’s GitHub account could send you a harmful test '
            'version.',
        yes: 'Get test versions',
      );
      if (!isSure || !mounted) return;
    }
    checks.chooseTests(getsTests);
    setState(() {
      _newer = null;
      _stable = null;
      _problem = null;
    });
  }

  Future<void> _goBack(Updater updater, AppVersion oldest) async {
    final isSure = await _confirm(
      title: 'Go back to Null9 $_stable?',
      text:
          'It is older than what you have. Settings that only the newer version '
          'knows may be lost, and you may have to sign in again. It may not work '
          'with a server that is newer.\n\n'
          'If you wait instead, Null9 offers you the next stable version when it '
          'is out.',
      yes: 'Go back',
    );
    if (isSure) await updater.download(backTo: oldest);
  }

  Future<bool> _confirm({
    required String title,
    required String text,
    required String yes,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 448),
            child: Text(text),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  /// Lets the person choose between stable and test versions.
  Widget _choice(UpdateChecks checks) {
    // Android takes no version that is signed with another key.
    if (defaultTargetPlatform == TargetPlatform.android) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'You get ${_version.isTest ? 'test' : 'stable'} versions. To change to '
          '${_version.isTest ? 'stable' : 'test'} ones, Android needs you to '
          'remove Null9 and install the other version from $releasesPage. You '
          'then sign in again.',
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([checks.updater]),
      builder: (context, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Get test versions'),
        subtitle: const Text('The newest changes early, with their faults'),
        value: _getsTests,
        // Not while one of the other kind is on its way.
        onChanged:
            (checks.updater?.phase ?? UpdatePhase.idle) == UpdatePhase.idle
            ? (getsTests) => _chooseTests(checks, getsTests)
            : null,
      ),
    );
  }

  /// For someone with a test version who wants stable ones, when none is newer.
  Widget _waiting(Updater? updater) {
    final oldest = oldestToGoBackTo(_installed);
    final canGoBack =
        updater != null &&
        !updater.isAndroid &&
        oldest != null &&
        _stable != null &&
        _stable!.compareTo(oldest) >= 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Semantics(
          liveRegion: true,
          child: const Text(
            'No newer stable version is out. You keep this test version until '
            'there is one.',
          ),
        ),
        if (canGoBack)
          _UpdateSteps(
            updater,
            newest: _stable!,
            idle: [
              OutlinedButton(
                onPressed: () => _goBack(updater, oldest),
                child: Text('Go back to $_stable now'),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_installed.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final theme = Theme.of(context);
    // Only the real app checks at start. The test client has no switch for it.
    final checks = UpdateScope.maybeOf(context);
    final newer =
        _newer ?? (checks?.found.isNotEmpty ?? false ? checks!.found : null);
    final manager = checks?.packageManager;
    final asksWhen = checks == null || manager != null
        ? 'Null9 asks only when you press the button.'
        : 'Null9 asks only when you press the button, or at start if you turn '
              'that on.';
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'You have Null9 ${_installed.first.version}',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          if (manager != null) ...[
            Text(
              '$manager installed Null9 and also updates it. Look for new '
              'versions there. Here you can only see what is new.',
            ),
            const SizedBox(height: 16),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              onPressed: _isChecking ? null : _check,
              child: Text(_isChecking ? 'Checking…' : 'Check for updates'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            testUpdates == null
                ? 'This asks GitHub, where Null9 is published, for the list '
                      'of versions. GitHub sees your internet address, as any '
                      'website does. $asksWhen'
                : 'This is a test build. It gets updates from $testUpdates '
                      'and not from GitHub.',
            style: theme.textTheme.bodySmall,
          ),
          if (checks != null && manager == null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Check when Null9 starts'),
              subtitle: Text(
                _getsTests ? 'At most once an hour' : 'At most once a day',
              ),
              value: checks.isOn ?? false,
              onChanged: (isOn) => checks.isOn = isOn,
            ),
          if (checks != null && manager == null) _choice(checks),
          if (widget.settings case final settings? when settings.isTestVersion)
            ListenableBuilder(
              listenable: settings,
              builder: (context, _) => Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Try what is coming in 0.5.0'),
                    subtitle: const Text(
                      'What is still being built, with its faults. You can turn '
                      'it off again at any time.',
                    ),
                    value: settings.triesNext,
                    onChanged: (tries) => settings.triesNext = tries,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Try what comes after 0.5.0'),
                    subtitle: const Text(
                      'Even newer, and less finished. It works with the switch '
                      'above on or off.',
                    ),
                    value: settings.triesLater,
                    onChanged: (tries) => settings.triesLater = tries,
                  ),
                ],
              ),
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
            if (newer.isEmpty && _version.isTest && !_getsTests)
              _waiting(checks?.updater)
            else if (newer.isEmpty)
              Semantics(
                liveRegion: true,
                child: const Text('No newer version is out.'),
              )
            else
              _NewerVersions(
                newer,
                checks?.updater,
                withTests: _getsTests,
                manager: manager,
              ),
          ],
          if (TourScope.maybeOf(context) case TourScope(
            :final isInCall,
            :final onAgain?,
          )) ...[
            const SizedBox(height: 32),
            TourAgain(isInCall: isInCall, onStart: onAgain),
          ],
          const SizedBox(height: 32),
          FeatureListLink(openLink: widget.openLink),
          const SizedBox(height: 32),
          // The test client keeps no log.
          if (checks != null) ...[
            DebugLogLink(settings: widget.settings),
            const SizedBox(height: 32),
          ],
          Semantics(
            header: true,
            child: Text('Patch notes', style: theme.textTheme.titleLarge),
          ),
          for (final release in _installed) ReleaseNotes(release),
          const SizedBox(height: 32),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: () => showLicensePage(
                context: context,
                applicationName: 'Null9',
                applicationVersion: '${_installed.first.version}',
              ),
              child: const Text('Licences of the parts in Null9'),
            ),
          ),
        ],
      ),
    );
  }
}

class _NewerVersions extends StatelessWidget {
  const _NewerVersions(
    this.releases,
    this.updater, {
    required this.withTests,
    this.manager,
  });

  final List<Release> releases;
  final Updater? updater;
  final bool withTests;

  /// What updates Null9 in place of the app.
  final String? manager;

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
            if (manager case final manager?)
              Text('$manager gets it for you. That can take a day or two.')
            else if (updater case final updater?)
              _UpdateSteps(
                updater,
                newest: releases.first.version,
                idle: [
                  FilledButton(
                    onPressed: () => updater.download(withTests: withTests),
                    child: const Text('Update'),
                  ),
                  Text(
                    updater.isAndroid
                        ? 'Android asks you before anything changes.'
                        : 'Nothing changes until you restart Null9.',
                  ),
                ],
              )
            else ...[
              const Text('Get it from:'),
              const Text(releasesPage),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () =>
                    Clipboard.setData(const ClipboardData(text: releasesPage)),
                child: const Text('Copy address'),
              ),
            ],
            for (final release in releases) ReleaseNotes(release),
          ],
        ),
      ),
    );
  }
}

/// The button for the next step of an update, and how it is going.
class _UpdateSteps extends StatelessWidget {
  const _UpdateSteps(this.updater, {required this.newest, required this.idle});

  final Updater updater;
  final AppVersion newest;

  /// What to press before anything is downloaded.
  final List<Widget> idle;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (updater.problem case final problem?)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ...switch (updater.phase) {
          UpdatePhase.idle => idle,
          UpdatePhase.downloading => [
            LinearProgressIndicator(
              value: updater.progress == 0 ? null : updater.progress,
              semanticsLabel: 'Downloading the update',
            ),
            Text('Downloading… ${(updater.progress * 100).floor()}%'),
          ],
          UpdatePhase.ready => [
            FilledButton(
              onPressed: updater.isInCall ? null : updater.restart,
              child: Text(
                updater.isAndroid ? 'Install update' : 'Restart to update',
              ),
            ),
            if (updater.isInCall)
              Text(
                updater.isAndroid
                    ? 'You can install it when your call has ended.'
                    : 'You can restart when your call has ended.',
              ),
            if (updater.isAndroid)
              const Text(
                'Null9 closes while Android installs the update. Open it again '
                'afterwards.',
              ),
            if (updater.version case final version? when version != newest)
              Text(
                'This installs $version first, because this version cannot '
                'check the signature of $newest. Update again afterwards.',
              ),
          ],
          UpdatePhase.installing => [const Text('Installing…')],
        },
      ],
    ),
  );
}

/// A version, its date, and what changed in it.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.release, {super.key});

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
