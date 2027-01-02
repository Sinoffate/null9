import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';
import 'app_finder.dart';
import 'app_list.dart';
import 'covering_settings.dart';

/// Says in the window for sharing a whole screen which apps cover it, and for a stream from OBS
/// that none does.
class CoveringLine extends StatelessWidget {
  const CoveringLine({
    super.key,
    required this.settings,
    required this.calls,
    required this.isFromObs,
    required this.finder,
  });

  final Settings settings;
  final CallService calls;
  final bool isFromObs;
  final AppFinder finder;

  /// "Passwords, Mail or Notes", and no more than three names.
  static String _namesOf(List<CoveringApp> apps) {
    if (apps.isEmpty) return '';
    final names = [for (final app in apps.take(3)) app.name];
    final more = apps.length - names.length;
    if (more > 0) names.add(more == 1 ? 'one other app' : '$more other apps');
    return names.length == 1
        ? names.single
        : '${names.take(names.length - 1).join(', ')} or ${names.last}';
  }

  void _change(BuildContext context) => unawaited(
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: CoveringSettings(settings: settings, finder: finder),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) {
      final canLook = calls.shareSupport.checksApps && !isFromObs;
      final apps = AppList.of(settings);
      final who = StreamerScope.hidesDetails(context)
          ? 'an app on your list'
          : _namesOf(apps);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          spacing: 10,
          children: [
            const Icon(Icons.visibility_off_outlined, size: 20),
            Expanded(
              child: Text(
                isFromObs
                    ? 'No app covers what OBS sends. Share a single window '
                          'there to keep the rest out.'
                    : !canLook
                    ? 'Your system does not let Null9 know which windows are '
                          'open. Share a single window to keep the rest out.'
                    : apps.isEmpty
                    ? 'Some apps can cover your screen while they are open.'
                    : 'Viewers see the pause card while $who is open. '
                          "It can't hide everything.",
              ),
            ),
            if (canLook)
              TextButton(
                onPressed: () => _change(context),
                child: Text(apps.isEmpty ? 'Choose' : 'Change'),
              ),
          ],
        ),
      );
    },
  );
}

/// Whether the person wants to share the window [source] although its app is on their list.
/// True without asking for any other one.
Future<bool> mayShareWindow(
  BuildContext context,
  ShareSource source,
  Settings settings,
  AppFinder finder,
) async {
  final apps = AppList.of(settings);
  if (apps.isEmpty || source.kind != ShareKind.window) return true;
  final file = await finder.fileOf(source.id);
  final app = file == null
      ? null
      : apps.where((one) => one.isIn(file)).firstOrNull;
  if (app == null) return true;
  if (!context.mounted) return false;
  final wants = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('${app.name} covers your screen'),
      content: const Text('It is on your list. Share its window anyway?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Share it'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
  return wants ?? false;
}
