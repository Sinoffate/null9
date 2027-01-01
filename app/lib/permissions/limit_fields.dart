import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'limits.dart';
import 'parts.dart';

/// "Your roles allow 1 hour at most.", where someone chooses how much of something to do.
/// Nothing without a limit.
class OwnLimitNote extends StatelessWidget {
  const OwnLimitNote(this.limit, this.most, {super.key});

  final RoleLimit limit;
  final int? most;

  @override
  Widget build(BuildContext context) => switch (most) {
    final most? => Muted('Your roles allow ${limit.inWords(most)} at most.'),
    null => const SizedBox.shrink(),
  };
}

/// The limits that a role sets for one permission, below the row of that permission.
class LimitFields extends StatelessWidget {
  const LimitFields({
    super.key,
    required this.session,
    required this.limits,
    required this.valueOf,
    required this.isAllowed,
    required this.onChanged,
  });

  final Session session;
  final List<RoleLimit> limits;
  final int? Function(RoleLimit limit) valueOf;

  /// Whether the role allows what these limit.
  final bool isAllowed;

  /// Null for someone who may not change the role.
  final void Function(RoleLimit limit, int? most)? onChanged;

  @override
  Widget build(BuildContext context) {
    final own = session.server!.limits ?? const {};
    final mine = [
      for (final limit in limits)
        if (own[limit.id] case final most?)
          limits.length == 1
              ? 'Your own limit is ${limit.inWords(most)}.'
              : '${limit.title}: your own limit is ${limit.inWords(most)}.',
    ];
    return Padding(
      padding: const EdgeInsets.only(left: 28, top: 12, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          for (final limit in limits)
            _LimitField(
              session: session,
              limit: limit,
              chosen: valueOf(limit),
              own: own[limit.id],
              onChanged: switch (onChanged) {
                final onChanged? => (most) => onChanged(limit, most),
                null => null,
              },
            ),
          Muted(
            [
              'Unless another role of theirs allows more.',
              ...mine,
              if (!isAllowed && limits.any((limit) => valueOf(limit) != null))
                'This role does not allow it by itself. The limit still counts for '
                    'people who may do it because of another role.',
              if (limits.any((limit) => limit.isForShares))
                "Each app applies this by itself, because the server can't look "
                    'inside encrypted video. It also counts for streams.',
            ].join(' '),
          ),
        ],
      ),
    );
  }
}

class _LimitField extends StatelessWidget {
  const _LimitField({
    required this.session,
    required this.limit,
    required this.chosen,
    required this.own,
    required this.onChanged,
  });

  final Session session;
  final RoleLimit limit;
  final int? chosen;

  /// The limit of the person who chooses.
  final int? own;
  final ValueChanged<int?>? onChanged;

  /// Stands for typing a value. No limit is below 1.
  static const _other = -1;

  Future<void> _choose(BuildContext context, int? value) async {
    if (value != _other) return onChanged!(value);
    final typed = await showDialog<int>(
      context: context,
      builder: (_) => _OtherDialog(limit: limit, own: own),
    );
    if (typed != null) onChanged!(typed);
  }

  @override
  Widget build(BuildContext context) {
    // Someone may have typed one that is not offered.
    final all = {...limit.choices, ?chosen}.toList()..sort();
    DropdownMenuItem<int?> item(
      int? value,
      String text, {
      required bool mayPick,
    }) => DropdownMenuItem(
      value: value,
      // What the role has now can always stay.
      enabled: mayPick || value == chosen,
      child: Text(
        text,
        overflow: TextOverflow.ellipsis,
        style: mayPick || value == chosen
            ? null
            : TextStyle(color: context.palette.muted),
      ),
    );
    return InputDecorator(
      decoration: InputDecoration(labelText: limit.title),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: chosen,
          isExpanded: true,
          isDense: true,
          items: [
            item(
              null,
              "Not set, so the server's limit counts",
              mayPick: own == null,
            ),
            for (final value in all)
              item(
                value,
                limit.inWords(value),
                mayPick: own == null || value <= own!,
              ),
            item(_other, 'Other…', mayPick: true),
          ],
          onChanged: onChanged == null
              ? null
              : (value) => _choose(context, value),
        ),
      ),
    );
  }
}

/// Asks for a value that the list doesn't have.
class _OtherDialog extends StatefulWidget {
  const _OtherDialog({required this.limit, required this.own});

  final RoleLimit limit;
  final int? own;

  @override
  State<_OtherDialog> createState() => _OtherDialogState();
}

class _OtherDialogState extends State<_OtherDialog> {
  final _number = TextEditingController();
  late int _unit = widget.limit.units.firstOrNull?.$2 ?? 1;
  String? _problem;

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _use() {
    final limit = widget.limit;
    final most = switch (widget.own) {
      final own? when own < limit.highest => own,
      _ => limit.highest,
    };
    final number = double.tryParse(_number.text.trim().replaceAll(',', '.'));
    final value = number == null || !number.isFinite
        ? null
        : (number * _unit).round();
    if (value == null || value < limit.lowest || value > most) {
      setState(
        () => _problem =
            'Type a number from ${limit.inWords(limit.lowest)} to '
            '${limit.inWords(most)}.',
      );
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.limit.title),
    scrollable: true,
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          LabelledField(
            label: 'Number',
            controller: _number,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onSubmitted: _use,
          ),
          if (widget.limit.units.isNotEmpty)
            DropdownButtonFormField<int>(
              initialValue: _unit,
              decoration: const InputDecoration(labelText: 'In'),
              items: [
                for (final (name, size) in widget.limit.units)
                  DropdownMenuItem(value: size, child: Text(name)),
              ],
              onChanged: (size) => _unit = size!,
            ),
          if (_problem case final problem?) Problem(problem),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _use, child: const Text('Use it')),
    ],
  );
}
