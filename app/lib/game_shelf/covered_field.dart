import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../direct/secret_clipboard.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'shelf.dart';

/// Which addresses and passwords someone uncovered. It lasts as long as the page that they
/// are on.
class Uncovered extends ChangeNotifier {
  final _all = <(String, ShelfField)>{};
  bool _isStreaming = false;

  /// Whether streamer mode hides them. Each time that this changes, all of them are covered
  /// again. The page that shows them sets it before they are drawn.
  set isStreaming(bool isStreaming) {
    if (isStreaming == _isStreaming) return;
    _isStreaming = isStreaming;
    _all.clear();
  }

  bool has(String place, ShelfField field) => _all.contains((place, field));

  void add(String place, ShelfField field) {
    _all.add((place, field));
    notifyListeners();
  }
}

/// Copies an address or a password, and says so.
Future<void> copyField(BuildContext context, ShelfField field) async {
  final messenger = ScaffoldMessenger.of(context);
  String text;
  try {
    await copySecret(field.value);
    text = '${field.kind.title} copied';
  } on PlatformException {
    text = '${field.kind.title} could not be copied';
  }
  messenger.showSnackBar(SnackBar(content: Text(text)));
}

/// An address or a password in a section. It is covered until someone presses "Show".
class CoveredField extends StatelessWidget {
  const CoveredField({
    super.key,
    required this.place,
    required this.field,
    required this.uncovered,
  });

  /// What it is in, so that the same one elsewhere stays covered.
  final String place;
  final ShelfField field;
  final Uncovered uncovered;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: uncovered,
    builder: (context, _) {
      final palette = context.palette;
      final isHidden = StreamerScope.hidesDetails(context);
      final isShown = uncovered.has(place, field);
      final name = field.kind.title;
      const lower = TextStyle(fontSize: 16);
      final words = Row(
        spacing: 12,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 84),
            child: ExcludeSemantics(
              child: Text(name, style: lower.copyWith(color: palette.muted)),
            ),
          ),
          Expanded(
            child: isShown
                ? Semantics(
                    container: true,
                    label: name,
                    child: SelectableText(field.value, style: lower),
                  )
                : Semantics(
                    container: true,
                    label: '$name, covered',
                    child: const ExcludeSemantics(
                      child: Text('••••••', style: lower),
                    ),
                  ),
          ),
        ],
      );
      final buttons = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (!isShown)
            OutlinedButton.icon(
              onPressed: () => uncovered.add(place, field),
              icon: const Icon(Icons.visibility_outlined, size: 20),
              label: Text(isHidden ? 'Show anyway' : 'Show'),
            ),
          OutlinedButton.icon(
            onPressed: () => copyField(context, field),
            icon: const Icon(Icons.copy_outlined, size: 20),
            label: const Text('Copy'),
          ),
        ],
      );
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.line)),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final room = MediaQuery.textScalerOf(context).scale(1);
            // A long address needs the line for itself.
            if (box.maxWidth < 440 * room) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: words,
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FittedBox(child: buttons),
                  ),
                ],
              );
            }
            return Row(
              spacing: 12,
              children: [
                Expanded(child: words),
                buttons,
              ],
            );
          },
        ),
      );
    },
  );
}
