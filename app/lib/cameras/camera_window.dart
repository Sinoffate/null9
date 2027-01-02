import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/cameras.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'camera_preview.dart';

/// Shows this person their own camera. Nobody else sees it before they press the button
/// here. Used again while it is on, it changes to another one.
Future<void> showCameraWindow(
  BuildContext context,
  Session session,
  Settings settings,
) {
  if (Theme.of(context).platform != TargetPlatform.android) {
    return showDialog<void>(
      context: context,
      builder: (_) => CameraWindow(session: session, settings: settings),
    );
  }
  final sheet = CallPlaces.maybeOf(context)?.sheet;
  if (sheet != null && sheet.hasPlace) {
    return sheet.show(
      CameraWindow(
        session: session,
        settings: settings,
        isPhone: true,
        onClose: sheet.close,
      ),
    );
  }
  // On a tablet the buttons of the call stand beside it.
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.palette.panel,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) =>
        CameraWindow(session: session, settings: settings, isPhone: true),
  );
}

class CameraWindow extends StatefulWidget {
  const CameraWindow({
    super.key,
    required this.session,
    required this.settings,
    this.isPhone = false,
    this.onClose,
  });

  final Session session;
  final Settings settings;
  final bool isPhone;

  /// Null if it is a window of the navigator.
  final VoidCallback? onClose;

  @override
  State<CameraWindow> createState() => _CameraWindowState();
}

class _CameraWindowState extends State<CameraWindow> {
  late final _own = OwnCamera(widget.session.calls.cameras, widget.settings);
  late final String? _channelId = widget.session.callChannel?.id;
  String? _problem;
  var _isTurningOn = false;

  Cameras get _cameras => widget.session.calls.cameras;

  @override
  void initState() {
    super.initState();
    _own;
    widget.session.addListener(_onSession);
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSession);
    _own.dispose();
    // Whoever listens can't change while the tree is taken down.
    if (_isTurningOn) scheduleMicrotask(_cameras.turnOff);
    super.dispose();
  }

  /// It is about one call. Whoever is moved to another one decides again.
  void _onSession() {
    if (widget.session.callChannel?.id != _channelId ||
        widget.session.callCameraLimits == null) {
      _close();
    }
  }

  /// Closing the window before the camera is on means that it stays off.
  void _giveUp() {
    if (!_isTurningOn) return;
    _isTurningOn = false;
    unawaited(_cameras.turnOff());
  }

  void _close() {
    _giveUp();
    if (widget.onClose case final close?) return close();
    final route = ModalRoute.of(context);
    if (route?.isActive ?? false) Navigator.of(context).removeRoute(route!);
  }

  /// Why the button is not there.
  String? get _refusal {
    if (widget.session.cameraRefusal case final refusal?) return refusal;
    if (_cameras.isOn) return null;
    final most = widget.session.callCameraLimits?.maxCameras;
    if (most == null) return null;
    final others = _cameras.all.where((one) => !one.isMine).length;
    // The media server takes no more once all places are taken.
    if (others < most && _cameras.mayUse) return null;
    return others >= most
        ? 'This call already has $most ${most == 1 ? 'camera' : 'cameras'}'
        : 'You may not use a camera now';
  }

  Future<void> _turnOn() async {
    final preview = _own.take();
    if (preview == null) return;
    setState(() {
      _isTurningOn = true;
      _problem = null;
    });
    try {
      await _cameras.turnOn(preview);
    } on CallException catch (error) {
      if (!mounted || !_isTurningOn) return;
      setState(() {
        _isTurningOn = false;
        _problem = error.message;
      });
      _own.open();
      return;
    }
    if (!mounted || !_isTurningOn) return;
    _isTurningOn = false;
    _close();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // A window fades before it is gone. The camera doesn't wait for that.
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _giveUp();
    },
    child: LayoutBuilder(
      builder: (context, box) => _build(context, box.maxHeight),
    ),
  );

  /// What the sheet holds besides the picture, with text of the usual size.
  static const _restOfSheet = 390.0;

  Widget _build(BuildContext context, double room) => ListenableBuilder(
    listenable: Listenable.merge([_own, _cameras, widget.session]),
    builder: (context, _) {
      final palette = context.palette;
      final refusal = _refusal;
      final isChange = _cameras.isOn && !_isTurningOn;
      final about = [
        'Once it is on, everyone in the call sees you, and whoever joins later '
            'too.',
        if (_own.isMirrored) 'Your own picture is mirrored. Theirs is not.',
        if (widget.isPhone)
          'It turns off when you leave Null9 or lock the phone.',
      ].join(' ');
      final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          OwnCameraView(
            camera: _own,
            isPhone: widget.isPhone,
            height: (room - _restOfSheet).clamp(140, 380),
          ),
          if (_problem case final problem?) Note(text: problem, isError: true),
          Text(about, style: TextStyle(fontSize: 15, color: palette.muted)),
          if (refusal != null)
            Semantics(
              liveRegion: true,
              child: Text(
                refusal,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      );
      final cancel = OutlinedButton(
        onPressed: _close,
        child: const Text('Cancel'),
      );
      final turnOn = refusal != null
          ? null
          : FilledButton.icon(
              onPressed: _own.hasPicture && !_isTurningOn ? _turnOn : null,
              icon: const Icon(Icons.videocam_outlined),
              label: Text(
                _own.isInUse
                    ? 'Use it'
                    : isChange
                    ? 'Use this camera'
                    : 'Turn on camera',
              ),
            );
      final title = Text('Your camera', style: windowTitle(context));
      if (widget.isPhone) {
        final isLarge = hasLargeText(context);
        final buttons = isLarge
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [?turnOn, cancel],
              )
            : Row(
                spacing: 10,
                children: [
                  Expanded(flex: 2, child: cancel),
                  if (turnOn != null) Expanded(flex: 3, child: turnOn),
                ],
              );
        final top = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Semantics(header: true, child: title),
            body,
            // Large text may leave no room beside them.
            if (isLarge) buttons,
          ],
        );
        // The call panel below has the edge of the screen already.
        final edge = widget.onClose == null
            ? MediaQuery.paddingOf(context).bottom
            : 0.0;
        return Padding(
          padding: EdgeInsets.only(bottom: 16 + edge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: top,
                ),
              ),
              if (!isLarge)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: buttons,
                ),
            ],
          ),
        );
      }
      return AlertDialog(
        scrollable: true,
        title: Row(
          children: [
            Expanded(child: Semantics(header: true, child: title)),
            IconButton(
              tooltip: 'Close',
              onPressed: _close,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        content: SizedBox(width: 480, child: body),
        actions: [cancel, ?turnOn],
      );
    },
  );
}
