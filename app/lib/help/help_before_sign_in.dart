import 'package:material_ui/material_ui.dart';

import '../finding/find_box.dart';
import '../finding/found.dart';
import '../screens/page_header.dart';
import 'answers.dart';
import 'help_view.dart';

/// The help for someone who is not signed in, with [answer] on top of it. Buttons that need a
/// server or the settings are not there.
Future<void> showHelpBeforeSignIn(BuildContext context, {HelpAnswer? answer}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => HelpBeforeSignIn(first: answer)),
    );

class HelpBeforeSignIn extends StatefulWidget {
  const HelpBeforeSignIn({super.key, this.first});

  /// The answer to begin with. "Back" leads from it to where it was opened.
  final HelpAnswer? first;

  @override
  State<HelpBeforeSignIn> createState() => _HelpBeforeSignInState();
}

class _HelpBeforeSignInState extends State<HelpBeforeSignIn> {
  final _finding = Finding();
  late final List<HelpAnswer> _way = [?widget.first];
  final _groups = [for (final group in helpGroups) (group, group.here())];
  HelpGroup? _group = helpGroups.first;
  bool _hasAll = false;

  @override
  void dispose() {
    _finding.dispose();
    super.dispose();
  }

  void _open(HelpAnswer answer) => setState(() => _way.add(answer));

  bool get _isAtStart =>
      _way.length <= (widget.first == null ? 0 : 1) &&
      !(_way.isEmpty && _hasAll);

  void _back() {
    if (_isAtStart) return Navigator.of(context).pop();
    setState(() => _way.isEmpty ? _hasAll = false : _way.removeLast());
  }

  @override
  Widget build(BuildContext context) {
    final answer = _way.lastOrNull;
    return PopScope(
      canPop: _isAtStart,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageHeader(
                    title: answer?.name ?? 'Help',
                    detail: answer == null
                        ? ''
                        : 'Help, ${groupOf(answer).title}',
                    onBack: _back,
                  ),
                  Expanded(
                    child: answer == null
                        ? HelpPage(
                            groups: _groups,
                            open: _group,
                            onGroup: (group) => setState(() => _group = group),
                            onAnswer: _open,
                            onAll: _hasAll
                                ? null
                                : () => setState(() => _hasAll = true),
                            search: HelpSearch(
                              finding: _finding,
                              all: () => foundInHelp(_groups, _open),
                              onClose: _back,
                            ),
                          )
                        : HelpAnswerPage(
                            answer: answer,
                            // They all lead to what is there after signing in.
                            doorOf: (_) => null,
                            onAnswer: _open,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
