import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../pointing/dot_over.dart';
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

  /// Whether what the stream has beside its picture is shown, such as its chat.
  late var _hasSide = !widget.isFullScreen;
  final _picture = FocusNode();

  /// The picture would start again if it came into another place of the tree.
  final _pictureKey = GlobalKey();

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
    _picture.dispose();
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

  /// Leaves the picture most of the window.
  static const _sideWidth = 340.0, _leastBeside = 700.0;

  bool _hasRoom(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= _leastBeside;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.f11): _toggle,
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (widget.isFullScreen) widget.onFullScreen(false);
      },
    },
    child: ListenableBuilder(
      listenable: widget.source.changes,
      builder: (context, stage) {
        final side = _hasSide && _hasRoom(context)
            ? widget.source.side(
                onClose: () => setState(() => _hasSide = false),
              )
            : null;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: stage!),
            if (side != null)
              SizedBox(
                width: _sideWidth,
                child: Material(child: side),
              ),
          ],
        );
      },
      child: _stage(),
    ),
  );

  // Not around what stands beside it, where an F is only a letter.
  Widget _stage() => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.keyF): _toggle},
    child: Focus(
      autofocus: true,
      focusNode: _picture,
      child: Material(
        color: Colors.black,
        textStyle: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(color: Colors.white),
        child: MouseRegion(
          cursor: _areControlsShown
              ? SystemMouseCursors.basic
              : SystemMouseCursors.none,
          onHover: (_) => _show(),
          child: ListenableBuilder(
            listenable: widget.source.changes,
            // Someone who points has to reach all of the picture, so nothing lies over it.
            builder: (context, picture) => widget.source.isPointing
                ? Column(
                    children: [
                      _controls(isShown: true),
                      Expanded(child: picture!),
                    ],
                  )
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      picture!,
                      Align(
                        alignment: Alignment.topCenter,
                        child: _controls(isShown: _areControlsShown),
                      ),
                    ],
                  ),
            child: KeyedSubtree(
              key: _pictureKey,
              // Also while this person points, when nothing below hears of it.
              child: Listener(
                onPointerDown: (_) => _show(),
                child:
                    // Not around the controls, whose button would then wait for a second click.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        _picture.requestFocus();
                        _show();
                      },
                      onDoubleTap: _toggle,
                      child: ListenableBuilder(
                        listenable: widget.source.changes,
                        builder: (context, _) => TakesPointing(
                          child: StreamView(source: widget.source),
                        ),
                      ),
                    ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _controls({required bool isShown}) => AnimatedOpacity(
    opacity: isShown ? 1 : 0,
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
              child: Text(widget.source.title, overflow: TextOverflow.ellipsis),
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
                      children: [
                        ...widget.source.controls(onHold: _hold),
                        if (_hasRoom(context) &&
                            widget.source.side(onClose: () {}) != null)
                          IconButton(
                            tooltip: _hasSide ? 'Hide chat' : 'Show chat',
                            icon: Icon(
                              _hasSide
                                  ? Icons.chat_bubble
                                  : Icons.chat_bubble_outline,
                            ),
                            onPressed: () =>
                                setState(() => _hasSide = !_hasSide),
                          ),
                      ],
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
    return Semantics(label: source.title, child: source.picture());
  }
}
