import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'big_screen.dart';
import 'big_shell.dart';
import 'pick.dart';

/// A row of a list on the big screen, with a line below its name.
class BigRow extends StatelessWidget {
  const BigRow({
    super.key,
    required this.name,
    this.icon,
    this.about,
    this.end,
    this.label,
    this.hint,
    this.onSelect,
    this.onSelected,
    this.isFirst = false,
    this.colour,
    this.ink,
    this.minHeight = 76,
  });

  final String name;
  final IconData? icon;
  final String? about;
  final Widget? end;

  /// For a screen reader. Null for the name and what is below it.
  final String? label;
  final String? hint;
  final VoidCallback? onSelect;
  final VoidCallback? onSelected;
  final bool isFirst;
  final Color? colour;
  final Color? ink;
  final double minHeight;

  @override
  Widget build(BuildContext context) => Pick(
    label: label ?? [name, ?about].join(', '),
    hint: hint,
    onSelect: onSelect,
    onSelected: onSelected,
    isFirst: isFirst,
    colour: colour,
    ink: ink,
    minHeight: minHeight,
    child: Row(
      spacing: 18,
      children: [
        if (icon != null) Icon(icon),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  height: 1.2,
                ),
              ),
              if (about case final about?)
                Text(
                  about,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 20, height: 1.3),
                ),
            ],
          ),
        ),
        ?end,
      ],
    ),
  );
}

/// A heading between rows.
class BigHeading extends StatelessWidget {
  const BigHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(fontSize: 20, color: context.palette.muted),
      ),
    ),
  );
}

/// A few rows on a card over the page they belong to.
class BigCard extends StatelessWidget {
  const BigCard({
    super.key,
    required this.title,
    required this.children,
    this.about,
    this.isAtTop = false,
  });

  final String title;
  final String? about;
  final List<Widget> children;

  /// For typing, because the keyboard of a TV covers the lower half.
  final bool isAtTop;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Align(
      alignment: isAtTop ? Alignment.topCenter : Alignment.center,
      child: Container(
        margin: const EdgeInsets.only(
          left: BigShell.edge,
          right: BigShell.gap / 2,
          top: BigShell.top,
        ),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border.all(color: palette.line, width: 2),
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: palette.heading(34),
                ),
              ),
              if (about case final about?)
                Text(about, style: const TextStyle(fontSize: 22, height: 1.4)),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// Says that something is only in the normal view.
Future<bool> askForNormalView(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('This needs the normal view'),
        content: Text(
          'It is made for a mouse and a keyboard. Your call goes on, and '
          '${BigScreen.maybeOf(context)?.hasRemote ?? false ? '"Back"' : '"back" on the gamepad'} '
          'leads here again.',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open it there'),
          ),
          Careful(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Not now'),
            ),
          ),
        ],
      ),
    ) ??
    false;
