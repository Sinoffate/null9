import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../call/camera_access.dart';
import '../call/cameras.dart';
import '../screens/encryption_sign.dart' show CheckingRing;
import '../state/settings.dart';
import '../theme/palette.dart';
import '../ui/device_watch.dart';
import 'camera_choices.dart';

/// The camera of this device while only the person sees it. It opens at once, and tries
/// again by itself when that did not work.
class OwnCamera extends ChangeNotifier with WidgetsBindingObserver {
  OwnCamera(this._cameras, this._settings) {
    WidgetsBinding.instance.addObserver(this);
    _watch = DeviceWatch(_cameras.devices, _onDevices, onLook: _onLook);
  }

  final Cameras _cameras;
  final Settings _settings;
  late final DeviceWatch<CameraDevice> _watch;

  CameraPreview? _preview;
  CameraProblem? _problem;
  CameraDevice? _chosen;
  var _isOpening = false;
  var _isDisposed = false;
  var _wasTaken = false;

  /// Some cameras open and then give no picture.
  Timer? _patience;

  /// Changes with every camera that is opened, so that a slow one is not shown any more.
  int _attempt = 0;

  List<CameraDevice> get devices => _watch.devices;

  /// The one that is open, or that should be.
  CameraDevice? get device => _chosen;

  CameraProblem? get problem => _problem;
  Widget? get picture => hasPicture ? _preview!.picture : null;
  bool get hasPicture => _preview?.hasPicture.value ?? false;
  bool get isMirrored => _preview?.isMirrored ?? true;

  void _onDevices() {
    if (_wasTaken) return;
    // A phone begins with its front camera, and turns around.
    if (_isPhone) {
      if (_preview == null) open();
      return notifyListeners();
    }
    final before = _chosen;
    if (before == null || !devices.contains(before)) {
      final usual =
          devices.where((one) => one.id == _settings.cameraId).firstOrNull ??
          devices.firstOrNull;
      // To change it, begin with another. Many systems open a camera only once.
      _chosen = _cameras.isOn
          ? devices.where((one) => one != usual).firstOrNull ?? usual
          : usual;
    }
    _chosen != before ? open() : _openAgain();
    notifyListeners();
  }

  /// The system does not say when another program lets go of a camera, or when the person
  /// allowed it. Android would ask the person each time, so there it waits for them.
  void _onLook() {
    if (!_isPhone) _openAgain();
    if (_problem == null && devices.isEmpty && _preview == null) {
      _problem = CameraProblem.missing;
      notifyListeners();
    }
  }

  /// Leaves a camera alone that is still opening, or that gives a picture after all.
  void _openAgain() {
    if (_problem == null || _isOpening || hasPicture || devices.isEmpty) return;
    open();
  }

  void _onPicture() {
    if (hasPicture) _problem = null;
    notifyListeners();
  }

  static bool get _isPhone => defaultTargetPlatform == TargetPlatform.android;

  void choose(CameraDevice device) {
    _chosen = device;
    _settings.cameraId = device.id;
    open();
  }

  /// Opens the chosen camera, in place of the one that is open.
  void open() {
    _wasTaken = false;
    if (_isAway) return; // It opens on coming back.
    if (_isOpening) {
      _attempt++;
      return;
    }
    unawaited(_open());
  }

  Future<void> _open() async {
    _isOpening = true;
    try {
      await _openChosen();
    } finally {
      _isOpening = false;
    }
  }

  Future<void> _openChosen() async {
    int attempt;
    do {
      attempt = _attempt;
      await _drop();
      if (_isDisposed || _isAway) return;
      CameraPreview? preview;
      CameraProblem? problem;
      try {
        preview = await _cameras.open(
          device: _chosen,
          quality: _settings.cameraQuality,
        );
      } on CameraException catch (error) {
        problem = error.problem;
      } catch (_) {
        problem = CameraProblem.noPicture;
      }
      if (attempt != _attempt || _isDisposed) {
        await preview?.close();
        continue;
      }
      preview?.hasPicture.addListener(_onPicture);
      _preview = preview;
      _patience?.cancel();
      if (preview != null) {
        _patience = Timer(const Duration(seconds: 5), () {
          if (_preview != preview || hasPicture) return;
          _problem = CameraProblem.noPicture;
          notifyListeners();
        });
      }
      _problem = problem;
      notifyListeners();
    } while (attempt != _attempt);
  }

  Future<void> _drop() async {
    final preview = _preview;
    if (preview == null) return;
    _preview = null;
    preview.hasPicture.removeListener(_onPicture);
    if (!_isDisposed) notifyListeners();
    await preview.close();
  }

  /// Hands over the camera to be sent. Null if there is none.
  CameraPreview? take() {
    final preview = _preview;
    preview?.hasPicture.removeListener(_onPicture);
    _preview = null;
    _wasTaken = preview != null;
    return preview;
  }

  Future<void> turnAround() async {
    await _preview?.turnAround();
    if (!_isDisposed) notifyListeners();
  }

  var _isAway = false;

  /// A phone closes its camera when the app leaves the screen, such as for the settings of
  /// the system. A question of the system only makes the app inactive.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isPhone) return;
    if (state == AppLifecycleState.paused) {
      _isAway = true;
      if (_wasTaken) return;
      _attempt++;
      unawaited(_drop());
    } else if (state == AppLifecycleState.resumed && _isAway) {
      _isAway = false;
      if (!_wasTaken) open();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _watch.dispose();
    _patience?.cancel();
    unawaited(_drop());
    super.dispose();
  }
}

/// The picture of [camera], what is wrong instead, and the choice of another camera.
class OwnCameraView extends StatelessWidget {
  const OwnCameraView({
    super.key,
    required this.camera,
    this.isPhone = false,
    this.hasFocus = true,
    this.height,
  });

  final OwnCamera camera;
  final bool isPhone;

  /// Whether the choice of a camera has the focus, so that Enter does nothing else.
  final bool hasFocus;

  /// How high the picture is on a phone. Null means about half of the screen.
  final double? height;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: camera,
    builder: (context, _) {
      final palette = context.palette;
      final picture = camera.picture;
      final view = ClipRRect(
        borderRadius: palette.corners,
        child: ColoredBox(
          color: palette.main,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (picture != null)
                Semantics(label: 'Your camera', image: true, child: picture)
              else
                _Instead(camera: camera),
              if (picture != null)
                const Positioned(
                  left: 8,
                  bottom: 8,
                  child: Plate(child: Text('Only you see this')),
                ),
            ],
          ),
        ),
      );
      final chosen = camera.device;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (isPhone)
            Center(
              child: SizedBox(
                height: height ?? MediaQuery.sizeOf(context).height * 0.45,
                child: AspectRatio(aspectRatio: 3 / 5, child: view),
              ),
            )
          else
            AspectRatio(aspectRatio: 16 / 9, child: view),
          if (isPhone)
            FilledButton.tonalIcon(
              onPressed: picture == null || camera.devices.length < 2
                  ? null
                  : camera.turnAround,
              icon: const Icon(Icons.cameraswitch_outlined),
              label: const Text('Turn around'),
            )
          else
            InputDecorator(
              decoration: const InputDecoration(labelText: 'Camera'),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<CameraDevice>(
                  // Made again once there is a choice, because it takes no focus before.
                  key: ValueKey(camera.devices.isEmpty),
                  autofocus: hasFocus,
                  value: chosen,
                  hint: const Text('None'),
                  isExpanded: true,
                  isDense: true,
                  items: [
                    for (final device in {...camera.devices, ?chosen})
                      DropdownMenuItem(
                        value: device,
                        child: Text(
                          device.name.isEmpty ? 'Camera' : device.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (device) {
                    if (device != null) camera.choose(device);
                  },
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// What stands in the place of the picture.
class _Instead extends StatelessWidget {
  const _Instead({required this.camera});

  final OwnCamera camera;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isAndroid = Theme.of(context).platform == TargetPlatform.android;
    final again = OutlinedButton(
      onPressed: camera.open,
      child: const Text('Try again'),
    );
    final (title, text, button) = switch (camera.problem) {
      null => (null, 'Starting your camera', null),
      CameraProblem.noPicture => (
        'No picture from this camera',
        isAndroid
            ? 'Another app may be using it. Close that one first.'
            : 'Another program may be using it. Close that one, or choose '
                  'another camera.',
        again,
      ),
      CameraProblem.blocked => (
        isAndroid
            ? 'Null9 may not use the camera'
            : 'Windows blocks the camera',
        isAndroid
            ? 'Allow it in your phone settings, under Permissions. The call '
                  'goes on.'
            : 'Allow it for desktop apps, then come back here. The call goes '
                  'on.',
        OutlinedButton(
          onPressed: openCameraSettings,
          child: Text(isAndroid ? 'Open settings' : 'Open Windows settings'),
        ),
      ),
      CameraProblem.missing => (
        'No camera found',
        isAndroid
            ? 'This device has none.'
            : 'Connect one. It shows here by itself.',
        null,
      ),
    };
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Column(
            spacing: 8,
            children: [
              if (title == null)
                CheckingRing(colour: palette.muted, size: 24)
              else ...[
                Icon(Icons.videocam_off_outlined, color: palette.muted),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
              ?button,
            ],
          ),
        ),
      ),
    );
  }
}

/// Dark behind a few words, so that they can be read on any picture.
class Plate extends StatelessWidget {
  const Plate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.bar,
        borderRadius: palette.corners,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: palette.listText,
          ),
          child: child,
        ),
      ),
    );
  }
}
