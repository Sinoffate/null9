import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/part_in_screen.dart';
import '../call/watching.dart';
import '../pointing/dot_over.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../stream_reactions/floating_reactions.dart';
import '../stream_windows/stream_source.dart';
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import 'call_places.dart';

const _shown = 'share.preview';

/// Whether people see a preview of what they share. It is off at first, because it costs the
/// computer a little, and shows itself in itself when the whole screen is shared.
bool isPreviewShown(Settings settings) =>
    settings.choice<bool>(_shown) ?? false;

void showPreview(Settings settings, {required bool isShown}) =>
    settings.setChoice(_shown, isShown ? true : null);

Widget? _previewOf(Session session, {bool hasControls = false}) {
  final calls = session.calls;
  final stream = calls.streaming.state.value;
  final preview = stream.isOn ? calls.streaming.preview : calls.preview;
  final zooming = stream.isOn ? stream.zooming : calls.state.value.zooming;
  if (preview == null) return null;
  return ValueListenableBuilder(
    valueListenable: calls.watching.state,
    builder: (context, state, child) => ReactionsOver(
      session: session,
      channelId: state.own?.channelId ?? '',
      streamId: state.own?.streamId,
      hasControls: hasControls,
      child: DotOver(
        dot: calls.watching.ownDot,
        name: state.own?.pointer?.name ?? '',
        // Others show what viewers see, and this one the whole screen, never enlarged.
        area: switch (preview) {
          PartInScreen() when zooming.isOn => null,
          PartInScreen(:final part) => part.area,
          _ => PointedDot.everything,
        },
        child: child!,
      ),
    ),
    child: preview,
  );
}

/// Whether this person can see what they share here.
bool hasOwnPreview(Session session) => _previewOf(session) != null;

/// What this person shares or streams, as a window of its own shows it. The controls stay in
/// the call panel.
class OwnShareSource implements StreamSource {
  OwnShareSource(this._session)
    : changes = Listenable.merge([
        _session.calls.state,
        _session.calls.streaming.state,
      ]);

  final Session _session;

  @override
  Object get id => 'own share';
  @override
  String get name => 'You';
  @override
  String get title => 'What you share';
  @override
  final Listenable changes;
  @override
  String? get waiting => null;
  @override
  StreamEnd? get end =>
      _previewOf(_session) == null ? const StreamEnd.now() : null;
  @override
  Widget picture() =>
      _previewOf(_session, hasControls: true) ?? const SizedBox.shrink();
  @override
  bool get isPointing => false;
  @override
  List<Widget> controls({ValueChanged<bool>? onHold}) => const [];
  @override
  Widget? side({required VoidCallback onClose}) => null;
}

/// Stands in the panel of what this person shares or streams, and lets them see it as it is
/// captured. Nothing where that is not possible, such as for a stream from OBS, which shows it
/// itself.
class OwnPreview extends StatefulWidget {
  const OwnPreview({super.key, required this.session});

  final Session session;

  @override
  State<OwnPreview> createState() => _OwnPreviewState();
}

class _OwnPreviewState extends State<OwnPreview> {
  late final AppLifecycleListener _lifecycle;
  late var _isAppHidden = _isHidden(WidgetsBinding.instance.lifecycleState);
  late final _source = OwnShareSource(widget.session);

  /// Who pointed when it opened by itself, because the dot can't be on the screen.
  String? _openFor;
  String? _hiddenFor;
  late final _watching = widget.session.calls.watching;
  ValueListenable<PointedDot?>? _dot;
  bool _hasDot = false;

  /// Only whether there is one matters here. It moves many times a second.
  void _onDot() {
    final hasDot = _dot?.value != null;
    if (hasDot != _hasDot) setState(() => _hasDot = hasDot);
  }

  /// Each share has another one.
  void _followDot() {
    final dot = _watching.ownDot;
    if (dot == _dot) return;
    _dot?.removeListener(_onDot);
    _dot = dot..addListener(_onDot);
    _onDot();
  }

  /// It opens with the first dot, and stays until they may not point any more.
  void _followPointing() {
    final own = widget.session.calls.watching.state.value.own;
    final pointer = own?.pointer?.identity;
    if (pointer != _hiddenFor) _hiddenFor = null;
    _openFor =
        pointer != null &&
            !own!.isDotOnScreen &&
            (_openFor == pointer || _hasDot && _hiddenFor != pointer)
        ? pointer
        : null;
  }

  static bool _isHidden(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  @override
  void initState() {
    super.initState();
    _dot = _watching.ownDot..addListener(_onDot);
    _hasDot = _dot!.value != null;
    _watching.state.addListener(_followDot);
    // Nobody sees it while the app is minimized, and a game needs the computer more.
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) => setState(() => _isAppHidden = _isHidden(state)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _watching.state.removeListener(_followDot);
    _dot?.removeListener(_onDot);
    super.dispose();
  }

  Future<void> _openWindow(StreamWindows windows) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await windows.open(_source);
    } on PlatformException {
      messenger.showSnackBar(
        const SnackBar(content: Text("The window couldn't be opened")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = CallPlaces.of(context).settings;
    final windows = StreamWindows.maybeOf(context);
    return ValueListenableBuilder(
      valueListenable: _watching.state,
      builder: (context, _, _) => ListenableBuilder(
        listenable: Listenable.merge([settings, _source.changes]),
        builder: (context, _) {
          _followPointing();
          final preview = _previewOf(widget.session);
          if (preview == null) return const SizedBox.shrink();
          final palette = context.palette;
          final isElsewhere = windows?.isOpen(_source) ?? false;
          if (!isElsewhere && !isPreviewShown(settings) && _openFor == null) {
            return Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: palette.listText,
                  minimumSize: const Size(48, 44),
                ),
                onPressed: () => showPreview(settings, isShown: true),
                icon: const Icon(Icons.preview_outlined, size: 18),
                label: const Text('Show preview'),
              ),
            );
          }
          final words = TextStyle(fontSize: 14, color: palette.listMuted);
          IconButton button(
            IconData icon,
            String tip,
            VoidCallback onPressed,
          ) => IconButton(
            color: palette.listText,
            iconSize: 20,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            tooltip: tip,
            onPressed: onPressed,
            icon: Icon(icon),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!isElsewhere)
                ClipRRect(
                  borderRadius: palette.corners,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ColoredBox(
                      color: Colors.black,
                      child: DefaultTextStyle.merge(
                        style: const TextStyle(
                          fontSize: 14,
                          color: Colors.white,
                        ),
                        child: _isAppHidden
                            ? const SizedBox.shrink()
                            : Semantics(
                                image: true,
                                label: 'Preview of what you share',
                                child: preview,
                              ),
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      isElsewhere
                          ? 'The preview is in its own window'
                          : 'Only you see this',
                      style: words,
                    ),
                  ),
                  if (isElsewhere)
                    button(
                      Icons.close,
                      'Close the preview window',
                      () => windows!.close(_source),
                    )
                  else ...[
                    if (windows?.isSupported ?? false)
                      button(
                        Icons.open_in_new,
                        'Open the preview in its own window',
                        () => _openWindow(windows!),
                      ),
                    button(Icons.visibility_off_outlined, 'Hide preview', () {
                      _hiddenFor = _openFor;
                      setState(() => _openFor = null);
                      showPreview(settings, isShown: false);
                    }),
                  ],
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
