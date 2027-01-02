import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/covering_app.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'app_finder.dart';
import 'app_list.dart';
import 'covering_settings.dart';

/// Lets the person put an app on the list of those that cover a shared screen.
Future<void> addCoveringApp(
  BuildContext context,
  Settings settings,
  AppFinder finder,
) => showDialog(
  context: context,
  builder: (_) => _AddApp(settings: settings, finder: finder),
);

class _AddApp extends StatefulWidget {
  const _AddApp({required this.settings, required this.finder});

  final Settings settings;
  final AppFinder finder;

  @override
  State<_AddApp> createState() => _AddAppState();
}

class _AddAppState extends State<_AddApp> {
  List<CoveringApp>? _open;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  Future<void> _find() async {
    final chosen = AppList.of(widget.settings);
    final open = await widget.finder.open();
    if (!mounted) return;
    setState(
      () => _open = [
        for (final app in open)
          if (!chosen.any((one) => one.isIn(app.file))) app,
      ],
    );
  }

  void _add(CoveringApp app) {
    if (AppList.add(widget.settings, app)) return Navigator.pop(context);
    setState(
      () => _problem = 'The list is full. Take another app off it first.',
    );
  }

  Future<void> _pick() async {
    setState(() => _problem = null);
    try {
      final app = await widget.finder.pick();
      if (app != null && mounted) _add(app);
    } on FormatException {
      if (!mounted) return;
      setState(() => _problem = 'That program can not cover your screen.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    return AlertDialog(
      title: const Text('Add an app'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (open == null) const Text('Looking for open apps…'),
            for (final app in open ?? const <CoveringApp>[])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: AppLetter(app),
                title: Text(
                  app.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: const Text('Open now'),
                onTap: () => _add(app),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_open, size: 32),
              title: const Text('Look for another one'),
              onTap: () => unawaited(_pick()),
            ),
            if (_problem case final problem?)
              Semantics(
                liveRegion: true,
                child: Text(
                  problem,
                  style: TextStyle(color: context.palette.danger),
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
      ],
    );
  }
}
