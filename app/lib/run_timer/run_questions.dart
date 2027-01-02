import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Asks before something of a run is lost. True if the person wants that.
Future<bool> askAboutRun(
  BuildContext context, {
  required String title,
  required String text,
  required String keep,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final palette = context.palette;
        return AlertDialog(
          title: Text(title),
          scrollable: true,
          content: SizedBox(
            width: 380,
            child: Text(text, style: const TextStyle(fontSize: 16)),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(keep),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: palette.leave,
                foregroundColor: palette.onLeave,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        );
      },
    ) ??
    false;
