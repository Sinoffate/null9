import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import 'parts.dart';

/// Has the person choose someone else on [server]. Answers with the [Member].
class PickMemberDialog extends StatefulWidget {
  const PickMemberDialog({
    super.key,
    required this.session,
    required this.server,
    required this.title,
    required this.text,
    required this.whenAlone,
    this.action = 'Continue',
  });

  final Session session;
  final ServerDetails server;
  final String title;
  final String text;

  /// What to say if nobody else is there.
  final String whenAlone;
  final String action;

  @override
  State<PickMemberDialog> createState() => _PickMemberDialogState();
}

class _PickMemberDialogState extends State<PickMemberDialog> {
  final _filter = TextEditingController();
  late Future<List<Member>> _others = _load();
  Member? _picked;

  Future<List<Member>> _load() => widget.session.othersOn(widget.server.id);

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  bool _isWanted(Member member) {
    final wanted = _filter.text.trim().toLowerCase();
    return member.displayName.toLowerCase().contains(wanted) ||
        member.username.contains(wanted);
  }

  Widget _list(List<Member> others) {
    if (others.isEmpty) {
      return Text(widget.whenAlone);
    }
    final shown = others.where(_isWanted).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        LabelledField(
          label: 'Find a member',
          controller: _filter,
          onChanged: (_) => setState(() {}),
        ),
        Expanded(
          child: shown.isEmpty
              ? const Text('Nobody found.')
              : Material(
                  type: MaterialType.transparency,
                  child: RadioGroup<Member>(
                    groupValue: _picked,
                    onChanged: (member) => setState(() => _picked = member),
                    child: ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, index) => RadioListTile<Member>(
                        contentPadding: EdgeInsets.zero,
                        value: shown[index],
                        // Two people can have the same name.
                        title: Text(shown[index].displayName),
                        subtitle: Text(shown[index].username),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      height: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(widget.text),
          Expanded(
            child: FutureBuilder(
              future: _others,
              builder: (context, answer) => switch (answer) {
                AsyncSnapshot(hasError: true) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Problem('${answer.error}'),
                    OutlinedButton(
                      onPressed: () => setState(() => _others = _load()),
                      child: const Text('Try again'),
                    ),
                  ],
                ),
                AsyncSnapshot(:final data?) => _list(data),
                _ => const Text('Loading…'),
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _picked == null
            ? null
            : () => Navigator.pop(context, _picked),
        child: Text(widget.action),
      ),
    ],
  );
}
