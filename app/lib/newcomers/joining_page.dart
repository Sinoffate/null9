import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Loaded, Muted;
import '../profiles/person_picture.dart';
import '../screens/call_places.dart';
import '../screens/delete_account.dart';
import '../screens/page_header.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'wait_note.dart';

/// The sign of a server that someone is on their way into.
const joiningIcon = Icons.hourglass_empty;

/// What stands between someone and a server that they have an invite for. Shows nothing of the
/// server but its name and what it asks.
class JoiningPage extends StatelessWidget {
  const JoiningPage({
    super.key,
    required this.session,
    required this.joining,
    required this.onIn,
    this.onBack,
    this.hasTitle = false,
  });

  final Session session;
  final Joining joining;

  /// Called with the id of the server once the person is a member.
  final void Function(String serverId) onIn;
  final VoidCallback? onBack;

  /// Whether the page says at the top which server it is about, as on a phone.
  final bool hasTitle;

  @override
  Widget build(BuildContext context) {
    final page = Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(hasTitle ? 20 : 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: _Step(
            // Each of them starts anew, with the focus on its heading.
            key: ValueKey((joining.serverId, joining.step)),
            session: session,
            joining: joining,
            onIn: onIn,
          ),
        ),
      ),
    );
    if (!hasTitle) return page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: 'Join ${joining.serverName}',
          detail: '',
          onBack: onBack,
        ),
        Expanded(child: page),
      ],
    );
  }
}

class _Step extends StatefulWidget {
  const _Step({
    super.key,
    required this.session,
    required this.joining,
    required this.onIn,
    this.isPreview = false,
  });

  final Session session;
  final Joining joining;
  final void Function(String serverId) onIn;

  /// Whether it only shows what others get to see. Its buttons do nothing.
  final bool isPreview;

  @override
  State<_Step> createState() => _StepState();
}

class _StepState extends State<_Step> {
  final _answer = TextEditingController();
  bool _isBusy = false;
  bool _isDeleting = false;
  String? _problem;

  Session get _session => widget.session;
  Joining get _joining => widget.joining;

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() action) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await action();
    } on ApiException catch (error) {
      _problem = error.message;
      // Someone may have changed the rules, or decided already.
      unawaited(_session.joinings.load());
    }
    if (mounted) setState(() => _isBusy = false);
  }

  /// The page can be gone by the time the server answers.
  Future<void> _go(Future<bool> Function() step) {
    final onIn = widget.onIn;
    final serverId = _joining.serverId;
    return _do(() async {
      if (await step()) onIn(serverId);
    });
  }

  VoidCallback? _unlessBusy(VoidCallback action) =>
      _isBusy || widget.isPreview ? null : action;

  Widget _stop(String text) => OutlinedButton(
    onPressed: _unlessBusy(
      () => unawaited(_do(() => _session.joinings.takeBack(_joining))),
    ),
    child: Text(text),
  );

  Widget _panel(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      // A window has the other color as its ground.
      color: widget.isPreview ? context.palette.main : context.palette.panel,
      borderRadius: context.palette.corners,
    ),
    child: child,
  );

  String get _day => switch (_joining.until) {
    final until? => MaterialLocalizations.of(context).formatMediumDate(until),
    null => '',
  };

  static const _words = TextStyle(fontSize: 16, height: 1.5);

  List<Widget> _rules() => [
    PageHeading(
      'The rules of ${_joining.serverName}',
      size: 24,
      takesFocus: !widget.isPreview,
    ),
    _panel(RulesText(_joining.rules)),
    const Muted('You can read them again later in the menu of the server.'),
    if (_problem case final problem?) Problem(problem),
    _buttons([
      FilledButton(
        onPressed: _unlessBusy(
          () => unawaited(_go(() => _session.joinings.accept(_joining))),
        ),
        child: const Text('I accept the rules'),
      ),
      _stop("Don't join"),
    ]),
  ];

  List<Widget> _ask() => [
    PageHeading(
      'A moderator has to let you in',
      size: 24,
      takesFocus: !widget.isPreview,
    ),
    Text(
      _joining.question.isEmpty
          ? 'They see your name, your picture and whose invite you have.'
          : 'They see your name, your picture, whose invite you have and your '
                'answer.',
      style: _words,
    ),
    Row(
      spacing: 12,
      children: [
        PersonPicture(
          id: _session.account.id,
          name: _session.account.displayName,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _session.account.displayName,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Muted('@${_session.account.username}'),
            ],
          ),
        ),
      ],
    ),
    if (_joining.question.isNotEmpty)
      LabelledField(
        label: StreamerScope.safeText(context, _joining.question),
        controller: _answer,
        lines: 3,
        longest: mostInAnswer,
        isEnabled: !_isBusy,
        help: "You don't have to answer. Don't write anything private.",
      ),
    if (_problem case final problem?) Problem(problem),
    _buttons([
      FilledButton(
        onPressed: _unlessBusy(
          () => unawaited(
            _go(() => _session.joinings.ask(_joining, _answer.text.trim())),
          ),
        ),
        child: const Text('Ask to join'),
      ),
      _stop("Don't join"),
    ]),
  ];

  List<Widget> _waiting() => [
    const Align(
      alignment: Alignment.centerLeft,
      child: ExcludeSemantics(child: Icon(joiningIcon, size: 40)),
    ),
    const PageHeading('You asked to join', size: 24, takesFocus: true),
    Text(
      'A moderator of ${_joining.serverName} has to let you in. We tell you '
      'when that happens. You can close Null9 or use your other servers.',
      style: _words,
    ),
    if (_day.isNotEmpty)
      Muted(
        'If nobody answers by $_day, your request is deleted and you can ask '
        'again.',
      ),
    if (_problem case final problem?) Problem(problem),
    _buttons([_stop('Take the request back')]),
  ];

  List<Widget> _refused() => [
    PageHeading(
      '${_joining.serverName} did not let you in',
      size: 24,
      takesFocus: true,
    ),
    if (_day.isNotEmpty)
      Text(
        'You can ask again from $_day, if you still have an invite.',
        style: _words,
      ),
    if (_isDeleting)
      DeleteAccount(
        session: _session,
        onCancel: () => setState(() => _isDeleting = false),
      )
    else ...[
      // Someone who uses other servers here did not make the account for this one.
      if (_session.servers.isEmpty)
        const Muted(
          'Your account stays. You can use it for other servers here, or delete '
          'it.',
        ),
      _buttons([
        FilledButton(
          onPressed: () => _session.joinings.close(_joining),
          child: const Text('Close'),
        ),
        if (_session.servers.isEmpty)
          OutlinedButton(
            onPressed: () => setState(() => _isDeleting = true),
            child: const Text('Delete my account…'),
          ),
      ]),
    ],
  ];

  Widget _buttons(List<Widget> buttons) =>
      Wrap(spacing: 10, runSpacing: 10, children: buttons);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: switch (_joining.step) {
      JoinStep.rules => _rules(),
      JoinStep.ask => _ask(),
      JoinStep.waiting => _waiting(),
      JoinStep.refused => _refused(),
      JoinStep.isIn => const [],
    },
  );
}

/// Shows someone who chose [checks] what people get to see who join the server on screen.
Future<void> showChecks(
  BuildContext context,
  Session session,
  NewcomerChecks checks,
) {
  final server = session.server!;
  Widget step(JoinStep step) => _Step(
    session: session,
    joining: Joining(
      serverId: server.id,
      serverName: server.name,
      step: step,
      rules: checks.rules,
      question: checks.question,
    ),
    onIn: (_) {},
    isPreview: true,
  );
  final parts = [
    if (checks.hasRules) step(JoinStep.rules),
    if (checks.needsApproval) step(JoinStep.ask),
    if (checks.waitMinutes case final minutes?)
      NewHereNote(
        writesAt: DateTime.now().add(Duration(minutes: minutes)),
        isPreview: true,
      ),
  ];
  return showCallWindow<void>(
    context,
    Builder(
      builder: (context) => CallWindow(
        title: 'What new people see',
        close: 'Close',
        width: 560,
        children: [
          for (final (at, part) in parts.indexed) ...[
            if (at > 0) Divider(color: context.palette.line),
            part,
          ],
        ],
      ),
    ),
  );
}

/// The rules of the server on screen, to read them again.
Future<void> showRules(BuildContext context, Session session) {
  final serverId = session.serverId!;
  return showCallWindow<void>(
    context,
    CallWindow(
      title: 'The rules of ${session.server!.name}',
      close: 'Close',
      children: [
        Loaded(
          load: () => session.api.newcomers.checks(serverId),
          version: null,
          builder: (_, checks, _) => RulesText(checks.rules),
        ),
      ],
    ),
  );
}

/// Each line of some rules, as a paragraph of its own for a screen reader.
class RulesText extends StatelessWidget {
  const RulesText(this.rules, {super.key});

  final String rules;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      for (final line in StreamerScope.safeText(context, rules).split('\n'))
        if (line.trim().isNotEmpty)
          Text(line, style: const TextStyle(fontSize: 16, height: 1.5)),
    ],
  );
}

/// In place of the channels of a server that nobody has let the person into yet.
class NoChannelsYet extends StatelessWidget {
  const NoChannelsYet({super.key, required this.joining});

  final Joining joining;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        'The channels of ${joining.serverName} are here once you are in.',
        style: TextStyle(fontSize: 15, color: context.palette.listMuted),
      ),
    ),
  );
}
