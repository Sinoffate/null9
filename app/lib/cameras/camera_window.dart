import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/cameras.dart';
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
) => Theme.of(context).platform == TargetPlatform.android
    ? showModalBottomSheet<void>(
        context: context,
        backgroundColor: context.palette.panel,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) =>
            CameraWindow(session: session, settings: settings, isPhone: true),
      )
    : showDialog<void>(
        context: context,
        builder: (_) => CameraWindow(session: session, settings: settings),
      );

class CameraWindow extends StatefulWidget {
  const CameraWindow({
    super.key,
    required this.session,
    required this.settings,
    this.isPhone = false,
  });

  final Session session;
  final Settings settings;
  final bool isPhone;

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
    super.dispose();
  }

  /// It is about one call. Whoever is moved to another one decides again.
  void _onSession() {
    if (widget.session.callChannel?.id != _channelId ||
        widget.session.callCameraLimits == null) {
      _close();
    }
  }

  void _close() {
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
      if (!mounted) return;
      setState(() {
        _isTurningOn = false;
        _problem = error.message;
      });
      _own.open();
      return;
    }
    if (mounted) _close();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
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
          OwnCameraView(camera: _own, isPhone: widget.isPhone),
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
              label: Text(isChange ? 'Use this camera' : 'Turn on camera'),
            );
      final title = Text('Your camera', style: windowTitle(context));
      if (widget.isPhone) {
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            20,
            16,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Semantics(header: true, child: title),
              body,
              if (hasLargeText(context)) ...[
                ?turnOn,
                cancel,
              ] else
                Row(
                  spacing: 10,
                  children: [
                    Expanded(flex: 2, child: cancel),
                    if (turnOn != null) Expanded(flex: 3, child: turnOn),
                  ],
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
