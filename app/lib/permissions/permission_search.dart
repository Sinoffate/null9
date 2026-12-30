import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'names.dart';
import 'parts.dart';

/// A field to look for a permission. Escape empties it.
class PermissionSearch extends StatelessWidget {
  const PermissionSearch({
    super.key,
    required this.controller,
    required this.onChanged,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;

  void _clear() {
    controller.clear();
    onChanged();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      if (controller.text.isNotEmpty)
        const SingleActivator(LogicalKeyboardKey.escape): _clear,
    },
    child: TextField(
      controller: controller,
      autocorrect: false,
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: 'Find a permission',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Show all permissions',
                onPressed: _clear,
                icon: const Icon(Icons.close, size: 20),
              ),
      ),
    ),
  );
}

/// The permissions in [rows] that [text] finds, each under the name of the row it belongs to.
class FoundPermissions extends StatelessWidget {
  const FoundPermissions({
    super.key,
    required this.rows,
    required this.text,
    required this.rowOf,
    this.isHere = false,
  });

  final Iterable<PermissionGroup> rows;
  final String text;
  final Widget Function(PermissionInfo permission) rowOf;

  /// Whether this is about one channel or group.
  final bool isHere;

  @override
  Widget build(BuildContext context) {
    final wanted = text.trim();
    final found = [
      for (final row in rows) (row, row.matching(wanted.toLowerCase())),
    ];
    final count = found.fold(0, (sum, one) => sum + one.$2.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Count(switch (count) {
          0 => 'No permission matches "$wanted"',
          1 => '1 permission matches "$wanted"',
          _ => '$count permissions match "$wanted"',
        }),
        for (final (row, parts) in found) ...[
          if (row.hasParts && parts.isNotEmpty)
            Semantics(
              header: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Muted(
                  '${row.section.title}: ${isHere ? row.here : row.title}',
                ),
              ),
            ),
          for (final part in parts) rowOf(part),
        ],
      ],
    );
  }
}

/// Says [text] to a screen reader once it has stayed the same for a moment, not at every key.
class _Count extends StatefulWidget {
  const _Count(this.text);

  final String text;

  @override
  State<_Count> createState() => _CountState();
}

class _CountState extends State<_Count> {
  String _said = '';
  Timer? _pause;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(_Count old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _wait();
  }

  void _wait() {
    _pause?.cancel();
    _pause = Timer(
      const Duration(milliseconds: 700),
      () => setState(() => _said = widget.text),
    );
  }

  @override
  void dispose() {
    _pause?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: _said,
    child: ExcludeSemantics(
      child: Text(
        widget.text,
        style: TextStyle(fontSize: 15, color: context.palette.muted),
      ),
    ),
  );
}
