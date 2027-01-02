import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../counters/counter_on_stream.dart';
import '../counters/counters_scope.dart';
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
  final preview = calls.streaming.state.value.isOn
      ? calls.streaming.preview
      : calls.preview;
  if (preview == null) return null;
  return ValueListenableBuilder(
    valueListenable: calls.watching.state,
    builder: (context, state, child) => ReactionsOver(
      session: session,
      channelId: state.own?.channelId ?? '',
      streamId: state.own?.streamId,
      hasControls: hasControls,
      child: child!,
    ),
    child: preview,
  );
}

/// The own stream, if this person hid the counter on it for themselves.
Message? _hiddenCounterOf(Session session) {
  final own = session.calls.watching.state.value.own?.streamId;
  final stream = own == null ? null : session.streams.find(own);
  return stream != null && ShowCounterButton.isNeeded(session, stream)
      ? stream
      : null;
}

/// What this person shares or streams, as a window of its own shows it. The controls stay in
/// the call panel.
class OwnShareSource implements StreamSource {
  OwnShareSource(this._session)
    : changes = Listenable.merge([
        _session.calls.state,
        _session.calls.streaming.state,
        _session.calls.watching.state,
        _session.counters,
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
  List<Widget> controls({ValueChanged<bool>? onHold}) => [
    if (_hiddenCounterOf(_session) case final stream?)
      ShowCounterButton(session: _session, stream: stream),
  ];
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

  static bool _isHidden(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  @override
  void initState() {
    super.initState();
    // Nobody sees it while the app is minimized, and a game needs the computer more.
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) => setState(() => _isAppHidden = _isHidden(state)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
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
    return ListenableBuilder(
      listenable: Listenable.merge([settings, _source.changes]),
      builder: (context, _) {
        final preview = _previewOf(widget.session);
        if (preview == null) return const SizedBox.shrink();
        final palette = context.palette;
        final isElsewhere = windows?.isOpen(_source) ?? false;
        if (!isElsewhere && !isPreviewShown(settings)) {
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
        IconButton button(IconData icon, String tip, VoidCallback onPressed) =>
            IconButton(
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
                      style: const TextStyle(fontSize: 14, color: Colors.white),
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
                  if (_hiddenCounterOf(widget.session) case final stream?)
                    button(
                      counterIcon,
                      'Show the counter',
                      () => widget.session.counters.setHiddenOn(
                        stream.id,
                        isHidden: false,
                      ),
                    ),
                  if (windows?.isSupported ?? false)
                    button(
                      Icons.open_in_new,
                      'Open the preview in its own window',
                      () => _openWindow(windows!),
                    ),
                  button(
                    Icons.visibility_off_outlined,
                    'Hide preview',
                    () => showPreview(settings, isShown: false),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}
