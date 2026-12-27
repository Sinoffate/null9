import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'stream_source.dart';

/// A stream across a whole window or screen. The controls lie over the picture and go away
/// when nobody uses them.
class StreamStage extends StatefulWidget {
  const StreamStage({
    super.key,
    required this.source,
    required this.isFullScreen,
    required this.onFullScreen,
  });

  final StreamSource source;
  final bool isFullScreen;
  final ValueChanged<bool> onFullScreen;

  @override
  State<StreamStage> createState() => _StreamStageState();
}

class _StreamStageState extends State<StreamStage> {
  static const _shownFor = Duration(seconds: 3);

  Timer? _hiding;
  var _areControlsShown = true;
  var _isButtonFocused = false;

  /// How many controls someone is using.
  var _holds = 0;

  @override
  void initState() {
    super.initState();
    _hideLater();
  }

  @override
  void dispose() {
    _hiding?.cancel();
    super.dispose();
  }

  void _show() {
    if (!_areControlsShown) setState(() => _areControlsShown = true);
    _hideLater();
  }

  void _hideLater() {
    _hiding?.cancel();
    _hiding = Timer(_shownFor, () {
      // Someone who can't see the picture move must still find the button.
      if (_isButtonFocused ||
          _holds > 0 ||
          MediaQuery.accessibleNavigationOf(context)) {
        return;
      }
      setState(() => _areControlsShown = false);
    });
  }

  void _hold(bool isHeld) {
    _holds += isHeld ? 1 : -1;
    // A control can also let go because all of this goes away.
    if (mounted) _hideLater();
  }

  void _toggle() => widget.onFullScreen(!widget.isFullScreen);

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.f11): _toggle,
      const SingleActivator(LogicalKeyboardKey.keyF): _toggle,
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (widget.isFullScreen) widget.onFullScreen(false);
      },
    },
    child: Focus(
      autofocus: true,
      child: Material(
        color: Colors.black,
        textStyle: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(color: Colors.white),
        child: MouseRegion(
          cursor: _areControlsShown
              ? SystemMouseCursors.basic
              : SystemMouseCursors.none,
          onHover: (_) => _show(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Not around the controls, whose button would then wait for a second click.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _show,
                onDoubleTap: _toggle,
                child: ListenableBuilder(
                  listenable: widget.source.changes,
                  builder: (context, _) => StreamView(source: widget.source),
                ),
              ),
              Align(alignment: Alignment.topCenter, child: _controls()),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _controls() => AnimatedOpacity(
    opacity: _areControlsShown ? 1 : 0,
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150),
    alwaysIncludeSemantics: true,
    child: OverPicture(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                "${widget.source.name}'s screen",
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (isFocused) {
                _isButtonFocused = isFocused;
                _show();
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListenableBuilder(
                    listenable: widget.source.changes,
                    builder: (context, _) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: widget.source.controls(onHold: _hold),
                    ),
                  ),
                  IconButton(
                    tooltip: widget.isFullScreen
                        ? 'Leave full screen'
                        : 'Full screen',
                    icon: Icon(
                      widget.isFullScreen
                          ? Icons.fullscreen_exit
                          : Icons.fullscreen,
                    ),
                    onPressed: _toggle,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Keeps white controls readable over any picture.
class OverPicture extends StatelessWidget {
  const OverPicture({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xCC000000),
    child: IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: Colors.white),
      ),
      child: child,
    ),
  );
}

/// The picture of a stream, or what stands in its place.
class StreamView extends StatelessWidget {
  const StreamView({super.key, required this.source});

  final StreamSource source;

  @override
  Widget build(BuildContext context) {
    final text = source.end?.message ?? source.waiting;
    if (text != null) {
      return Center(child: Text(text, textAlign: TextAlign.center));
    }
    return Semantics(label: "${source.name}'s screen", child: source.picture());
  }
}
