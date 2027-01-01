import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../message_body/message_body.dart' show OpenLink, openInBrowser;
import '../permissions/navigation.dart';
import '../permissions/parts.dart';
import '../screens/encryption_sign.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../times/moment.dart' show monthNames;
import '../two_factor/qr_picture.dart';
import '../updates/update_checks.dart';
import 'findings.dart';
import 'livekit_test_call.dart';
import 'own_address.dart';
import 'setup_check.dart';
import 'test_call.dart';

/// The guide for hosts. Never taken from the network.
final _guide = Uri.https(
  'github.com',
  '/Sinoffate/null9/blob/main/docs/self-hosting.md',
);

/// On the page "Health", for everyone who runs the server.
class SetupCard extends StatelessWidget {
  const SetupCard({super.key});

  @override
  Widget build(BuildContext context) => _Framed(
    children: [
      const SectionTitle('How people reach it'),
      const Muted(
        'Check from outside whether others can reach this server, and what is '
        'missing.',
        size: 15,
      ),
      OutlinedButton.icon(
        onPressed: () => ServerNavigation.of(context)(const SetupPlace()),
        icon: const Icon(Icons.language, size: 18),
        label: const Text('Check my setup'),
      ),
    ],
  );
}

/// Finds out whether others can reach the server, for the people who run it.
class SetupPage extends StatefulWidget {
  const SetupPage({
    super.key,
    required this.session,
    this.testCall = const LiveKitTestCall(),
    this.askOwnAddress = findsOwnAddress,
    this.openLink = openInBrowser,
  });

  final Session session;
  final TestCall testCall;
  final AskOwnAddress askOwnAddress;
  final OpenLink openLink;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  late final _check = SetupCheck(
    api: widget.session.api,
    host: _host,
    testCall: widget.testCall,
    askOwnAddress: widget.askOwnAddress,
    isLive: () => widget.session.liveStatus.value.isConnected,
    isPhone: defaultTargetPlatform == TargetPlatform.android,
  );
  final _scroll = ScrollController();
  final _stop = FocusNode();
  final _top = FocusNode(skipTraversal: true);

  /// What a screen reader has said, so that it says each result once.
  final _said = <SetupPart>{};

  String get _host => widget.session.address.host;

  @override
  void initState() {
    super.initState();
    _check.addListener(_onChange);
  }

  @override
  void dispose() {
    // Leaving the page stops it.
    _check.dispose();
    _scroll.dispose();
    _stop.dispose();
    _top.dispose();
    super.dispose();
  }

  SetupLine? _lineOf(SetupPart part) => _check.findings.resultOf(
    part,
    host: _host,
    dateText: (day) {
      final local = day.toLocal();
      return '${local.day} ${monthNames[local.month - 1]}';
    },
  );

  void _onChange() {
    if (_check.step == SetupStep.running) {
      if (_check.part == SetupPart.address) _said.clear();
      for (final part in _check.findings.parts) {
        final line = _lineOf(part);
        if (line == null || _check.part == part || !_said.add(part)) continue;
        unawaited(
          SemanticsService.sendAnnouncement(
            View.of(context),
            '${line.title}: ${line.state.words}. ${line.words}.',
            Directionality.of(context),
          ),
        );
      }
      return;
    }
    // Only someone who waited there is taken to the result.
    final waited = _stop.hasFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (waited) _top.requestFocus();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _start({bool evenAtHome = false}) =>
      unawaited(_check.start(evenAtHome: evenAtHome));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _check,
    builder: (context, _) {
      final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
      final content = Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              ..._content(context, isPhone: isPhone),
              if (!isPhone) ?_buttonRow(_bottomButtons(isPhone: false)),
            ],
          ),
        ),
      );
      final page = SingleChildScrollView(
        controller: _scroll,
        padding: context.palette.page(top: 8),
        child: content,
      );
      final buttons = isPhone
          ? _bottomButtons(isPhone: true)
          : const <Widget>[];
      if (buttons.isEmpty) return page;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: page),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.palette.line)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: hasLargeText(context)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: buttons,
                    )
                  : Row(
                      spacing: 10,
                      children: [
                        for (final button in buttons) Expanded(child: button),
                      ],
                    ),
            ),
          ),
        ],
      );
    },
  );

  static Widget? _buttonRow(List<Widget> buttons) => buttons.isEmpty
      ? null
      : Wrap(spacing: 10, runSpacing: 10, children: buttons);

  /// Below the lines, and at the bottom of a phone.
  List<Widget> _bottomButtons({required bool isPhone}) {
    final copy = OutlinedButton.icon(
      onPressed: _copy,
      icon: const Icon(Icons.copy, size: 18),
      label: const Text('Copy for help'),
    );
    return switch (_check.step) {
      SetupStep.running => [
        OutlinedButton(
          focusNode: _stop,
          onPressed: _check.stop,
          child: const Text('Stop'),
        ),
      ],
      SetupStep.atHome => [
        OutlinedButton(
          onPressed: () => _start(evenAtHome: true),
          child: const Text('Check anyway'),
        ),
        FilledButton(onPressed: _start, child: const Text('Check again')),
      ],
      SetupStep.done || SetupStep.stopped || SetupStep.unfinished => [
        if (_check.findings.done > 0) copy,
        if (isPhone)
          FilledButton(onPressed: _start, child: const Text('Check again')),
      ],
      SetupStep.notPrivate => [if (isPhone) copy],
      SetupStep.ready ||
      SetupStep.asking ||
      SetupStep.tooOld ||
      SetupStep.tooSoon => const [],
    };
  }

  List<Widget> _content(BuildContext context, {required bool isPhone}) {
    final mayRefuse = _check.problem?.problem;
    if (mayRefuse == ApiProblem.forbidden) {
      return const [
        Note(
          icon: Icons.lock_outline,
          title: 'This page is only for hosts.',
          text: "You can't host on this machine any more.",
        ),
      ];
    }
    final device = isPhone ? 'phone' : 'device';
    return [
      switch (_check.step) {
        SetupStep.ready => _Framed(
          children: [
            Muted(
              'Null9 tries each way from this $device to your server. It takes '
              'about 30 seconds, uses about 10 MB and changes nothing.',
              size: 15,
            ),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Icon(Icons.home_outlined, size: 20),
                Expanded(
                  child: Muted(
                    'It tells most when you are not at home, such as on a phone '
                    'with Wi-Fi turned off.',
                    size: 15,
                  ),
                ),
              ],
            ),
            FilledButton(onPressed: _start, child: const Text('Start')),
          ],
        ),
        SetupStep.running => Muted(
          'Null9 tries each way from this $device to your server. It takes about '
          '30 seconds and changes nothing.',
          size: 15,
        ),
        SetupStep.asking => _card(
          SetupState.worthALook,
          icon: Icons.info_outline,
          title: _check.inCalls == 1
              ? '1 person is in a call'
              : '${_check.inCalls} people are in calls',
          text: 'Measuring the upload can make them stutter for a few seconds.',
          buttons: [
            FilledButton(
              onPressed: () => unawaited(_check.goOn(withUpload: false)),
              child: const Text('Leave out the upload'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_check.goOn(withUpload: true)),
              child: const Text('Check everything'),
            ),
          ],
        ),
        SetupStep.atHome => _card(
          SetupState.notKnown,
          icon: Icons.home_outlined,
          title: 'You are in the same house as your server',
          text:
              'Turn off Wi-Fi on this phone, and check again. It uses about 10 MB '
              'of your mobile data.',
        ),
        SetupStep.done => _result(isPhone: isPhone),
        SetupStep.stopped => _card(
          SetupState.notKnown,
          icon: Icons.info_outline,
          title: 'You stopped the check',
          text: _check.findings.done == 0 ? '' : '$_done They stay below.',
          buttons: [if (!isPhone) _again(isFirst: true)],
        ),
        SetupStep.unfinished => _card(
          SetupState.worthALook,
          icon: Icons.warning_amber_rounded,
          title: 'The check could not finish',
          text: _check.findings.done == 0
              ? _check.problem?.message ?? ''
              : '$_done They stay below.',
          buttons: [if (!isPhone) _again(isFirst: true)],
        ),
        SetupStep.notPrivate => _card(
          SetupState.broken,
          icon: Icons.warning_amber_rounded,
          title: 'The check stopped',
          text:
              'Someone else was in the test room. Tell us about it, because that '
              'must not happen.',
          buttons: [
            if (!isPhone)
              OutlinedButton(
                onPressed: _copy,
                child: const Text('Copy for help'),
              ),
          ],
        ),
        SetupStep.tooOld => _card(
          SetupState.notKnown,
          icon: Icons.info_outline,
          title: 'Update your server first',
          text: "It doesn't know this check yet.",
          buttons: [
            OutlinedButton(
              onPressed: () =>
                  ServerNavigation.of(context)(const UpdatesPlace()),
              child: const Text('Open "Updates"'),
            ),
          ],
        ),
        SetupStep.tooSoon => _card(
          SetupState.notKnown,
          icon: Icons.schedule,
          title:
              'Wait ${switch ((_check.wait.inSeconds / 60).ceil()) {
                <= 1 => 'a minute',
                final minutes => '$minutes minutes',
              }} before the next check',
          text: 'So that nobody can use up the line of your server.',
          buttons: [_again()],
        ),
      },
      if (_check.step == SetupStep.atHome)
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Icon(Icons.info_outline, size: 18),
            Expanded(
              child: Muted(
                "In the same house, this can't tell whether your router lets "
                'others in.',
              ),
            ),
          ],
        ),
      if (_hasLines) _lines(context, isPhone: isPhone),
    ];
  }

  String get _done {
    final SetupFindings(:done, :parts) = _check.findings;
    return '$done of ${parts.length} ${done == 1 ? 'is' : 'are'} done.';
  }

  bool get _hasLines => switch (_check.step) {
    SetupStep.running || SetupStep.done => true,
    SetupStep.stopped || SetupStep.unfinished => _check.findings.done > 0,
    _ => false,
  };

  Widget _again({bool isFirst = false}) => isFirst
      ? FilledButton(onPressed: _start, child: const Text('Check again'))
      : OutlinedButton(onPressed: _start, child: const Text('Check again'));

  Widget _result({required bool isPhone}) {
    final advice = _check.findings.adviceFor(_host);
    final mayInvite = widget.session.mayOpen(const InvitesPlace());
    if (_check.findings.origin == Origin.sameHouse &&
        advice.state == SetupState.notKnown) {
      return _card(
        SetupState.notKnown,
        icon: Icons.home_outlined,
        title: advice.title,
        text:
            "So this can't tell whether your router lets others in. Open this "
            'page on a phone with Wi-Fi turned off: sign in to $_host, then '
            '"Server settings", "Health", "Check my setup".',
        buttons: [
          if (!isPhone) _again(),
          OutlinedButton(
            onPressed: _showCode,
            child: const Text('Show the address as a code'),
          ),
        ],
      );
    }
    return _card(
      advice.state,
      icon: _iconOf(advice.state),
      title: advice.title,
      text: advice.text,
      buttons: [
        if (advice.guide case final guide?)
          FilledButton.icon(
            onPressed: () => _open(guide),
            icon: const Icon(Icons.link, size: 18),
            label: const Text('Open the guide'),
          )
        else if (advice.state == SetupState.fine && mayInvite)
          FilledButton(
            onPressed: () => ServerNavigation.of(context)(const InvitesPlace()),
            child: const Text('Invite people'),
          ),
        if (!isPhone) _again(),
      ],
    );
  }

  Widget _card(
    SetupState state, {
    required IconData icon,
    required String title,
    required String text,
    List<Widget> buttons = const [],
  }) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Icon(icon, size: 28, color: _colourOf(palette, state)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Focus(
                  focusNode: _top,
                  child: Semantics(
                    // Another title is another message.
                    key: ValueKey(title),
                    container: true,
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Text(title, style: palette.heading(20)),
                        if (text.isNotEmpty)
                          Text(
                            text,
                            style: const TextStyle(fontSize: 16, height: 1.4),
                          ),
                      ],
                    ),
                  ),
                ),
                ?_buttonRow(buttons),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _lines(BuildContext context, {required bool isPhone}) {
    final findings = _check.findings;
    final isRunning = _check.step == SetupStep.running;
    final parts = [
      for (final part in findings.parts)
        // After a check that stopped, only what is known stays.
        if (isRunning || _lineOf(part) != null) part,
    ];
    if (isPhone && !isRunning) {
      final broken = [
        for (final part in parts)
          if (_lineOf(part)?.state == SetupState.broken) part,
      ];
      parts
        ..removeWhere(broken.contains)
        ..insertAll(0, broken);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final part in parts)
            _Line(
              title: findings.titleOf(part, _host),
              // The one that is looked at can have a result from a moment ago.
              line: _check.part == part ? null : _lineOf(part),
              // Some wait for the result of a later one.
              isChecking: isRunning && part.index <= _check.part!.index,
              onGuide: _open,
            ),
        ],
      ),
    );
  }

  Future<void> _open(String guide) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final address = _guide.replace(fragment: guide);
    var isOpen = false;
    try {
      isOpen = await widget.openLink(address);
    } on PlatformException {
      // Said below.
    }
    if (!isOpen) {
      messenger?.showSnackBar(
        SnackBar(content: Text('No browser opened. The guide is at $address')),
      );
    }
  }

  void _showCode() => unawaited(
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_host),
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 16,
            children: [
              QrPicture(
                '${widget.session.address.invitePage.origin}/',
                label: 'Picture code of the address $_host',
              ),
              const Text(
                'Scan it with the camera of your phone, and sign in to this '
                'address there.',
                style: TextStyle(fontSize: 16),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );

  Future<void> _copy() async {
    final app = (await loadPatchNotes()).first.version;
    String? server;
    try {
      server = (await widget.session.api.serverVersion())?.number.toString();
    } on ApiException {
      // It says that it is not known.
    }
    if (!mounted) return;
    final found = _check.findings.copied(
      app: '$app',
      server: server,
      now: DateTime.now(),
    );
    final text = _check.step == SetupStep.notPrivate
        ? '$found\nStopped: someone else was in the test room'
        : found;
    await showDialog<void>(context: context, builder: (_) => _CopyWindow(text));
  }
}

/// Shows all that is copied before it is.
class _CopyWindow extends StatefulWidget {
  const _CopyWindow(this.text);

  final String text;

  @override
  State<_CopyWindow> createState() => _CopyWindowState();
}

class _CopyWindowState extends State<_CopyWindow> {
  var _isCopied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (mounted) setState(() => _isCopied = true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: const Text('Copy for help'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: palette.code,
                borderRadius: palette.corners,
              ),
              child: SelectableText(
                widget.text,
                style: const TextStyle(
                  fontFamily: Palette.codeFont,
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
            ),
            const Row(
              spacing: 10,
              children: [
                Icon(Icons.lock_outline, size: 18),
                Expanded(child: Muted('No names, no addresses and no keys.')),
              ],
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: _copy,
          child: Semantics(
            liveRegion: _isCopied,
            child: Text(_isCopied ? 'Copied' : 'Copy it'),
          ),
        ),
      ],
    );
  }
}

/// One way to the server, and what came out.
class _Line extends StatelessWidget {
  const _Line({
    required this.title,
    required this.line,
    required this.isChecking,
    required this.onGuide,
  });

  final String title;

  /// Null while there is no result yet.
  final SetupLine? line;
  final bool isChecking;
  final void Function(String guide) onGuide;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final line = this.line;
    final state =
        line?.state ?? (isChecking ? SetupState.checking : SetupState.waits);
    final colour = _colourOf(palette, state);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (state == SetupState.checking)
            CheckingRing(colour: palette.accent, size: 20)
          else
            Icon(_iconOf(state), size: 20, color: colour),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 2,
                    children: [
                      // Below each other where large text leaves no room.
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            state.words,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: colour,
                            ),
                          ),
                        ],
                      ),
                      if (line != null) Muted(line.words, size: 15),
                    ],
                  ),
                ),
                if (line?.todo case final todo?)
                  Text(todo, style: const TextStyle(fontSize: 15)),
                if (line?.guide case final guide?)
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      alignment: Alignment.centerLeft,
                    ),
                    onPressed: () => onGuide(guide),
                    child: const Text('How that works'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

IconData _iconOf(SetupState state) => switch (state) {
  SetupState.fine => Icons.check_circle_outline,
  SetupState.worthALook => Icons.info_outline,
  SetupState.broken => Icons.warning_amber_rounded,
  SetupState.notKnown => Icons.remove_circle_outline,
  SetupState.waits || SetupState.checking => Icons.circle_outlined,
};

Color _colourOf(Palette palette, SetupState state) => switch (state) {
  SetupState.worthALook => palette.warning,
  SetupState.broken => palette.danger,
  SetupState.fine => palette.text,
  _ => palette.muted,
};

class _Framed extends StatelessWidget {
  const _Framed({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      border: Border.all(color: context.palette.line),
      borderRadius: context.palette.corners,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: children,
    ),
  );
}
