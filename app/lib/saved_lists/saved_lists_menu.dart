import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'saved_lists.dart';

/// Opens, saves and deletes lists on this device.
class SavedListsMenu extends StatelessWidget {
  const SavedListsMenu({
    super.key,
    required this.lists,
    required this.openId,
    required this.lines,
    required this.longestTitle,
    required this.titleHint,
    required this.onOpen,
    required this.onChanged,
  });

  final SavedLists lists;

  /// The id of the list that is open, if it is a saved one.
  final String? openId;

  /// What saving keeps.
  final List<String> lines;
  final int longestTitle;
  final String titleHint;

  /// With null, a new list begins.
  final ValueChanged<SavedList?> onOpen;

  /// What is typed now belongs to the list with this id, or to none.
  final ValueChanged<String?> onChanged;

  Future<void> _saveAs(BuildContext context) async {
    final title = await askListTitle(
      context,
      longest: longestTitle,
      hint: titleHint,
    );
    // This menu may be gone by now, because a window that got narrower has a new one. What the
    // person saved still counts.
    if (title != null) onChanged(lists.saveAs(title, lines));
  }

  @override
  Widget build(BuildContext context) {
    final all = lists.all;
    final open = all.where((list) => list.id == openId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const ExcludeSemantics(child: Text('A saved list')),
        MenuAnchor(
          menuChildren: [
            for (final list in all)
              MenuItemButton(
                onPressed: () => onOpen(list),
                child: Text(list.title),
              ),
            if (all.isNotEmpty) const Divider(height: 9),
            MenuItemButton(
              leadingIcon: const Icon(Icons.add),
              onPressed: () => onOpen(null),
              child: const Text('New list'),
            ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.save_outlined),
              onPressed: lines.isEmpty
                  ? null
                  : () => unawaited(_saveAs(context)),
              child: const Text('Save with a title…'),
            ),
            if (open != null)
              MenuItemButton(
                leadingIcon: const Icon(Icons.delete_outline),
                onPressed: () {
                  lists.delete(open.id);
                  onChanged(null);
                },
                child: Text('Delete “${open.title}”'),
              ),
          ],
          builder: (context, menu, _) => Semantics(
            label: 'A saved list',
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                textStyle: Theme.of(context).textTheme.bodyLarge,
              ),
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      open?.title ?? 'New list',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Asks what a list should be called. Null if the person changed their mind.
Future<String?> askListTitle(
  BuildContext context, {
  required int longest,
  required String hint,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TitleWindow(longest: longest, hint: hint),
);

class _TitleWindow extends StatefulWidget {
  const _TitleWindow({required this.longest, required this.hint});

  final int longest;
  final String hint;

  @override
  State<_TitleWindow> createState() => _TitleWindowState();
}

class _TitleWindowState extends State<_TitleWindow> {
  String _title = '';

  void _save() {
    if (_title.isNotEmpty) Navigator.pop(context, _title);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save the list'),
    content: TextField(
      autofocus: true,
      maxLength: widget.longest,
      decoration: InputDecoration(labelText: 'Title', hintText: widget.hint),
      onChanged: (text) => setState(() => _title = text.trim()),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _title.isEmpty ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}
