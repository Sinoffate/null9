import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../health/health_card.dart';
import '../health/health_chart.dart' show dateText;
import '../health/health_text.dart';
import '../health/machine_health.dart';
import '../message_body/message_body.dart' show openInBrowser;
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../short_commands/short_commands.dart' show hiddenText;
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'ai_machine.dart';

/// Tells a host how to connect a model.
final aiGuide = Uri.parse(
  'https://github.com/Sinoffate/null9/blob/main/docs/self-hosting.md'
  '#let-people-ask-your-own-ai',
);

/// The part about the AI on the page "Health". It changes nothing, and looks again by itself.
class AiHealth extends StatefulWidget {
  const AiHealth({super.key, required this.session});

  final Session session;

  @override
  State<AiHealth> createState() => _AiHealthState();
}

class _AiHealthState extends State<AiHealth> {
  static const _every = Duration(seconds: 30);
  static const _whileTesting = Duration(seconds: 2);

  Timer? _timer;
  bool _isLoading = false;
  AiMachine? _ai;
  ApiException? _problem;

  /// Whether someone asked a test question here. An older one says little about now.
  bool _hasAsked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_isLoading) return;
    _isLoading = true;
    _timer?.cancel();
    // Nobody sees it then.
    final isSeen = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    if (isSeen) {
      try {
        _ai = await widget.session.api.ai.onMachine();
        _problem = null;
      } on ApiException catch (error) {
        _problem = error;
      }
    }
    _isLoading = false;
    if (!mounted) return;
    final isTesting = _hasAsked && (_ai?.test?.isRunning ?? false);
    _timer = Timer(isTesting ? _whileTesting : _every, _load);
    setState(() {});
  }

  Future<void> _ask() async {
    try {
      await widget.session.api.ai.test();
      _hasAsked = true;
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error);
      return;
    }
    await _load();
  }

  Future<void> _openGuide() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var isOpen = false;
    try {
      isOpen = await openInBrowser(aiGuide);
    } on Exception {
      // The message below covers it.
    }
    if (isOpen) return;
    await Clipboard.setData(ClipboardData(text: '$aiGuide'));
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Could not open a browser. The address is copied.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ai = _ai;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        if (_problem case final problem?)
          Note(
            text: problem.message,
            action: OutlinedButton(
              onPressed: _load,
              child: const Text('Try again'),
            ),
          ),
        if (ai != null) ...[
          _card(context, ai),
          if (ai.model != null)
            const Muted(
              "Null9 can't check where the program sends the text. Ollama can also "
              'use models that run at a company. The guide for hosts says how to '
              'turn that off. The address, the model and the words that members '
              'read are set on the machine, in settings.env. Nobody can change '
              'them from the app.',
            ),
        ],
      ],
    );
  }

  Widget _card(BuildContext context, AiMachine ai) {
    final palette = context.palette;
    final advice = _adviceOn(context, ai);
    final test = _hasAsked ? ai.test : null;
    final isTesting = test?.isRunning ?? false;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            children: [
              const Expanded(child: SectionTitle('AI')),
              HealthSign(ai.isOn ? advice?.state ?? HealthState.fine : null),
            ],
          ),
          if (advice != null) _said(advice.title, advice.text),
          if (ai.model != null) ..._facts(context, ai),
          if (test?.text case final text? when !isTesting)
            _said(
              'It answers',
              text.isEmpty
                  ? 'But without any text.'
                  : '“${StreamerScope.safeText(context, text)}”',
            ),
          if (ai.model == null)
            OutlinedButton.icon(
              onPressed: _openGuide,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Open the guide'),
            )
          else if (ai.isOn)
            OutlinedButton(
              onPressed: isTesting ? null : _ask,
              child: Text(isTesting ? 'Asking…' : 'Ask a test question'),
            ),
        ],
      ),
    );
  }

  static Widget _said(String title, String text) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      ),
      Muted(text, size: 15),
    ],
  );

  List<Widget> _facts(BuildContext context, AiMachine ai) => [
    for (final (name, value) in [
      ('Model', ai.model!),
      ('Members read', ai.words ?? ''),
      (
        'Address',
        StreamerScope.hidesDetails(context) ? hiddenText : ai.address ?? '',
      ),
      (
        'Where that is',
        switch (ai.place) {
          'this_machine' => 'This machine',
          'tailscale' => 'On Tailscale',
          'home_network' => 'In your home network',
          _ => 'Not known',
        },
      ),
      ('Answers', _answers(ai)),
      (
        'Allowed in',
        '${_count(ai.channels, 'channel')} on ${_count(ai.servers, 'server')}',
      ),
    ])
      MergeSemantics(child: _Fact(name, value)),
  ];

  static String _answers(AiMachine ai) => [
    switch (ai.lastTook) {
      final took? =>
        'In ${numberText(took.inMilliseconds / 1000)} seconds, the last time',
      null => 'None since the server started',
    },
    'Asked ${_count(ai.askedInADay, 'time')} in the last 24 hours',
  ].join('. ');

  static String _count(int count, String what) =>
      '$count $what${count == 1 ? '' : 's'}';

  /// What is wrong and what to do about it. Null if nothing is.
  static ({String title, String text, HealthState state})? _adviceOn(
    BuildContext context,
    AiMachine ai,
  ) {
    if (ai.model == null) {
      return (
        title: 'No model is connected',
        text:
            'People could ask a model that runs on your own machine. The guide '
            'for hosts says how.',
        state: HealthState.fine,
      );
    }
    if (!ai.isOn) {
      return (
        title: 'Turned off',
        text:
            'NULL9_AI is off on this machine. The channels keep their choice for '
            'later.',
        state: HealthState.fine,
      );
    }
    final hides = StreamerScope.hidesDetails(context);
    if (ai.problem case (:final kind, :final since)) {
      final (title, text) = switch (kind) {
        AiProblem.noAnswer => (
          "The model doesn't answer",
          'Since ${dateText(context, since)}. Is the program'
              '${hides ? '' : ' at ${ai.address}'} running? Questions get "No answer came".',
        ),
        AiProblem.wrongModel => (
          'There is no model with this name',
          'The program answers, but doesn\'t know "${ai.model}". Load it there, '
              'or change the name in settings.env.',
        ),
        AiProblem.addressNotAllowed => (
          "This address isn't allowed",
          'Null9 asks only a model on this machine, in your home network or on '
              'Tailscale.',
        ),
        AiProblem.wrongKey => (
          'The model refuses the key',
          'Check the file secrets/ai-key. The key itself is never shown here.',
        ),
        AiProblem.other => (
          'Something is wrong with the model',
          'Update Null9 on this device to read what it is.',
        ),
      };
      return (title: title, text: text, state: HealthState.act);
    }
    if (ai.othersCouldRead) {
      return (
        title: 'Others in your network could read along',
        text:
            "The way to ${hides ? 'the model' : ai.address} isn't encrypted. Use https, Tailscale, or "
            'run the model on this machine.',
        state: HealthState.watch,
      );
    }
    return null;
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value);

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final words = Text(value, style: const TextStyle(fontSize: 15));
      // Large text needs the whole width sooner.
      return box.maxWidth < MediaQuery.textScalerOf(context).scale(420)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Muted(name), words],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(150),
                  child: Muted(name, size: 15),
                ),
                Expanded(child: words),
              ],
            );
    },
  );
}
