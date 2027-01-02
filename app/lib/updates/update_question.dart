import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'update_checks.dart';

/// Hands the checks to the screens below it.
class UpdateScope extends InheritedNotifier<UpdateChecks> {
  const UpdateScope({
    super.key,
    required UpdateChecks checks,
    required super.child,
  }) : super(notifier: checks);

  static UpdateChecks? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UpdateScope>()?.notifier;
}

/// Asks once whether to look for new versions, over [child].
class UpdateQuestion extends StatefulWidget {
  const UpdateQuestion({super.key, required this.checks, required this.child});

  final UpdateChecks checks;
  final Widget child;

  @override
  State<UpdateQuestion> createState() => _UpdateQuestionState();
}

class _UpdateQuestionState extends State<UpdateQuestion> {
  @override
  void initState() {
    super.initState();
    if (widget.checks.isOn == null && widget.checks.packageManager == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
    }
  }

  Future<void> _ask() async {
    if (!mounted) return;
    final isYes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Check for new versions?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 448),
          child: const Text(
            'Null9 can look for a new version when it starts, at most once a '
            'day, or once an hour if you get test versions. It asks GitHub, where Null9 is published. GitHub then sees '
            'your internet address, as any website does, and nothing else '
            'about you.\n\n'
            'Nothing is installed by itself. You can change this in the '
            'settings, under Updates.',
          ),
        ),
        actions: [
          // The same kind of button, so that neither answer stands out.
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Don’t check'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Check'),
          ),
        ],
      ),
    );
    // Closing the question counts as no.
    unawaited(widget.checks.answer(isYes ?? false));
  }

  @override
  Widget build(BuildContext context) =>
      UpdateScope(checks: widget.checks, child: widget.child);
}
