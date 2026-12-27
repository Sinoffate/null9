import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'stream_source.dart';
import 'stream_stage.dart';
import 'stream_windows.dart';

/// A stream inside the app, with the ways to see it larger.
class StreamPicture extends StatelessWidget {
  const StreamPicture({
    super.key,
    required this.source,
    this.hasHeading = true,
    this.child,
  });

  final StreamSource source;

  /// Whether the name and the buttons stand above it. Otherwise [StreamButtons] has to be
  /// somewhere else.
  final bool hasHeading;

  /// The picture, or what stands in its place, for a page with more to say about it.
  final Widget? child;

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
      final picture = GestureDetector(
        onDoubleTap: _canGrow(source) ? () => _fill(context, source) : null,
        child: child ?? StreamView(source: source),
      );
      if (!hasHeading) return picture;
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
              StreamButtons(source: source),
            ],
          ),
          Expanded(child: picture),
        ],
      );
    },
  );
}

/// The controls of a stream, and the ways to see it larger. Only the controls are left
/// while it has a window of its own.
class StreamButtons extends StatelessWidget {
  const StreamButtons({super.key, required this.source});

  final StreamSource source;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: source.changes,
    builder: (context, _) {
      final windows = StreamWindows.maybeOf(context);
      final canGrow = _canGrow(source);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...source.controls(),
          if (!(windows?.isOpen(source) ?? false)) ...[
            if (windows?.isSupported ?? false)
              IconButton(
                tooltip: 'Open in its own window',
                icon: const Icon(Icons.open_in_new),
                onPressed: canGrow ? () => _open(context, source) : null,
              ),
            IconButton(
              tooltip: 'Full screen',
              icon: const Icon(Icons.fullscreen),
              onPressed: canGrow ? () => _fill(context, source) : null,
            ),
          ],
        ],
      );
    },
  );
}

bool _canGrow(StreamSource source) =>
    source.waiting == null && source.end == null;

void _fill(BuildContext context, StreamSource source) =>
    StreamWindows.maybeOf(context)?.isSupported ?? false
    ? _open(context, source, isFullScreen: true)
    : unawaited(_fillPhone(context, source));

Future<void> _open(
  BuildContext context,
  StreamSource source, {
  bool isFullScreen = false,
}) async {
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

Future<void> _fillPhone(BuildContext context, StreamSource source) async {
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
