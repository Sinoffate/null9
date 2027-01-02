import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../interfaces/interface_host.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'big_screen.dart';
import 'big_shell.dart';
import 'pick.dart';

/// Which of the messages of the app stands over the page, and which were put aside.
class NoticeShelf {
  final _full = <int>{};
  final _aside = <int, Object?>{};
  var _notices = const <HostNotice>[];
  final scope = FocusScopeNode(debugLabel: 'Message of the big screen');

  /// Takes the messages as they are now. One that was put aside comes back once it has
  /// something else to say.
  void take(List<HostNotice> notices) {
    _notices = notices;
    _aside.removeWhere(
      (at, news) =>
          !_full.contains(at) ||
          at >= notices.length ||
          notices[at].news != news,
    );
  }

  Iterable<int> get _open => [
    for (var at = 0; at < _notices.length; at++)
      if (_full.contains(at) && !_aside.containsKey(at)) at,
  ];

  /// The most serious one, which is the first.
  int? get current => _open.firstOrNull;
  int get more => _open.isEmpty ? 0 : _open.length - 1;
  int get aside => _aside.length;

  void showAgain() => _aside.clear();

  void putAside(int at) => _aside[at] = _notices[at].news;

  bool measured(int at, {required bool isFull}) =>
      isFull ? _full.add(at) : _full.remove(at);

  /// Gives the answer that changes nothing.
  void back() {
    for (final node in scope.traversalDescendants) {
      final context = node.context;
      if (context == null || !Careful.isIn(context)) continue;
      Actions.maybeInvoke(context, const ActivateIntent());
      return;
    }
  }
}

/// Every message and warning of the app in its large form, one after the other.
class BigNotices extends StatefulWidget {
  const BigNotices({
    super.key,
    required this.screen,
    required this.shelf,
    required this.notices,
    required this.host,
    required this.onChanged,
  });

  final BigScreen screen;
  final NoticeShelf shelf;
  final List<HostNotice> notices;
  final InterfaceHost host;

  /// Another one is on screen now, or none.
  final VoidCallback onChanged;

  @override
  State<BigNotices> createState() => _BigNoticesState();
}

class _BigNoticesState extends State<BigNotices> {
  NoticeShelf get _shelf => widget.shelf;
  int? _shown;

  void _look() {
    if (!mounted) return;
    final now = _shelf.current;
    if (now != null && now != _shown) {
      widget.screen.appeared();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _shelf.scope.requestFocus();
      });
    }
    _shown = now;
    widget.onChanged();
  }

  @override
  void dispose() {
    _shelf.scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = [
      ...widget.notices,
      (
        child: widget.screen.isPadGone
            ? _PadGone(host: widget.host, screen: widget.screen)
            : const SizedBox.shrink(),
        canClose: true,
        news: null,
      ),
    ];
    _shelf.take(all);
    final now = _shelf.current;
    // One that was put aside is there again.
    if (now != _shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _shelf.current != _shown) _look();
      });
    }
    return FocusScope(
      node: _shelf.scope,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final (at, notice) in all.indexed)
            Offstage(
              offstage: at != now,
              child: ExcludeFocus(
                excluding: at != now,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.only(
                      left: BigShell.edge - 28,
                      top: BigShell.top,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Measured(
                            onSize: (isFull) {
                              if (_shelf.measured(at, isFull: isFull)) _look();
                            },
                            child: notice.child,
                          ),
                          if (at == now)
                            Container(
                              color: context.palette.main,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 28,
                              ),
                              padding: const EdgeInsets.all(8),
                              child: Row(
                                spacing: 24,
                                children: [
                                  if (!notice.canClose)
                                    Careful(
                                      child: OutlinedButton(
                                        onPressed: () {
                                          _shelf.putAside(at);
                                          _look();
                                        },
                                        child: const Text('Close'),
                                      ),
                                    ),
                                  if (_shelf.more > 0)
                                    Text(
                                      'and ${_shelf.more} more',
                                      style: const TextStyle(fontSize: 16),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Says that there is no gamepad any more, and whether others hear the person meanwhile.
class _PadGone extends StatelessWidget {
  const _PadGone({required this.host, required this.screen});

  final InterfaceHost host;
  final BigScreen screen;

  @override
  Widget build(BuildContext context) {
    final session = host.session;
    return ListenableBuilder(
      listenable: session.calls.state,
      builder: (context, _) {
        final state = session.calls.state.value;
        final call = session.callChannel;
        final isHeard = state.isMicrophoneOpen && !state.isMuted;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Note(
            icon: Icons.sports_esports_outlined,
            title: 'The gamepad is gone.',
            text: [
              'Turn it on again or plug it in.',
              if (call != null)
                'You are still in ${call.name}, and '
                    '${isHeard
                        ? 'others hear you'
                        : state.isMuted
                        ? 'you are muted'
                        : 'nobody hears you now'}.',
              'A keyboard, a mouse or the screen work too.',
            ].join(' '),
            action: CloseButtonOf(onPressed: screen.dismissPadGone),
          ),
        );
      },
    );
  }
}

class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onSize, required super.child});

  /// Called after a frame in which there came to be something to see, or nothing.
  final void Function(bool isFull) onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasured(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured render) =>
      render.onSize = onSize;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onSize);

  void Function(bool isFull) onSize;
  var _isFull = false;

  @override
  void performLayout() {
    super.performLayout();
    final isFull = size.height > 1;
    if (isFull == _isFull) return;
    _isFull = isFull;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSize(_isFull));
  }
}
