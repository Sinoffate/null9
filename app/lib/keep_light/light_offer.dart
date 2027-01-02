import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../theme/palette.dart';
import 'slow_watch.dart';

const lightIcon = Icons.eco_outlined;

/// Asks whether to keep Null9 light where it draws slowly, above the page. Then it says for a
/// moment what the answer did.
class LightOffer extends StatelessWidget {
  const LightOffer({super.key, required this.watch, required this.isFree});

  final SlowWatch watch;

  /// Whether nothing else waits in the same place.
  final bool isFree;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: watch,
    builder: (context, _) {
      final note = switch (watch.step) {
        OfferStep.asks when isFree => _question(context),
        OfferStep.accepted => Note(
          icon: lightIcon,
          title: 'Null9 keeps it light now.',
          text: '',
          action: TextButton(onPressed: watch.undo, child: const Text('Undo')),
        ),
        OfferStep.declined => Note(
          icon: lightIcon,
          title: 'All right, Null9 stays as it is.',
          text: '"Keep it light" is under "Look".',
          action: IconButton(
            tooltip: 'Close this message',
            onPressed: watch.close,
            icon: const Icon(Icons.close),
          ),
        ),
        _ => null,
      };
      return note == null
          ? const SizedBox.shrink()
          : Padding(padding: context.palette.notice, child: note);
    },
  );

  Widget _question(BuildContext context) {
    final isNarrow =
        MediaQuery.sizeOf(context).width < 600 || hasLargeText(context);
    final answers = [
      OutlinedButton(onPressed: watch.decline, child: const Text('No')),
      FilledButton(onPressed: watch.accept, child: const Text('Yes')),
    ];
    return Note(
      icon: lightIcon,
      title: 'Null9 runs slowly here. Keep it light?',
      text: 'Less moves then. You can change it under "Look".',
      isBelow: isNarrow,
      action: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: isNarrow
            ? [for (final one in answers) Expanded(child: one)]
            : answers,
      ),
    );
  }
}
