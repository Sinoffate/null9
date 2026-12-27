import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'stream_source.dart';
import 'stream_stage.dart';
import 'stream_windows.dart';

/// A stream inside the app, with the ways to see it larger.
class StreamPicture extends StatelessWidget {
  const StreamPicture({super.key, required this.source});

  final StreamSource source;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: source.changes,
    builder: (context, _) {
      final windows = StreamWindows.maybeOf(context);
      if (windows?.isOpen(source) ?? false) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text("${source.name}'s screen is open in its own window"),
              OutlinedButton(
                onPressed: () => windows!.close(source),
                child: const Text('Show it here'),
              ),
            ],
          ),
        );
      }
      final hasWindows = windows?.isSupported ?? false;
      final canGrow = source.waiting == null && source.end == null;
      return Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  "${source.name}'s screen",
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (hasWindows)
                IconButton(
                  tooltip: 'Open in its own window',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: canGrow ? () => _open(context) : null,
                ),
              IconButton(
                tooltip: 'Full screen',
                icon: const Icon(Icons.fullscreen),
                onPressed: canGrow ? () => _fill(context, hasWindows) : null,
              ),
            ],
          ),
          Expanded(
            child: GestureDetector(
              onDoubleTap: canGrow ? () => _fill(context, hasWindows) : null,
              child: StreamView(source: source),
            ),
          ),
        ],
      );
    },
  );

  void _fill(BuildContext context, bool hasWindows) => hasWindows
      ? _open(context, isFullScreen: true)
      : unawaited(_fillPhone(context));

  Future<void> _open(BuildContext context, {bool isFullScreen = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await StreamWindows.maybeOf(context)!
          .open(source, isFullScreen: isFullScreen);
    } on PlatformException {
      messenger.showSnackBar(
        const SnackBar(content: Text("The window couldn't be opened")),
      );
    }
  }

  Future<void> _fillPhone(BuildContext context) async {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive));
    try {
      await Navigator.of(
        context,
        rootNavigator: true,
      ).push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => _Filled(source)));
    } finally {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
  }
}

/// A stream across the screen of a phone. Closes with the stream.
class _Filled extends StatefulWidget {
  const _Filled(this.source);

  final StreamSource source;

  @override
  State<_Filled> createState() => _FilledState();
}

class _FilledState extends State<_Filled> {
  @override
  void initState() {
    super.initState();
    widget.source.changes.addListener(_check);
  }

  @override
  void dispose() {
    widget.source.changes.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (widget.source.end != null) _close();
  }

  void _close() {
    final route = ModalRoute.of(context);
    if (route?.isActive ?? false) Navigator.of(context).removeRoute(route!);
  }

  @override
  Widget build(BuildContext context) => StreamStage(
    source: widget.source,
    isFullScreen: true,
    onFullScreen: (_) => _close(),
  );
}
