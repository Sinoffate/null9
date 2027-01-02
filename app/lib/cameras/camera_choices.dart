import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../call/cameras.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../ui/tray.dart';

/// What others see behind this person.
enum BehindMe { asItIs, blurred, oneColour }

/// The colors that can be behind a person. Dark and light ones, for dark and light hair.
enum BehindColour {
  teal('Teal', 0x1F5A5E),
  darkGray('Dark gray', 0x4B5556),
  lightGray('Light gray', 0xC9D2D0),
  blue('Blue', 0x2F4A7C),
  plum('Plum', 0x6A3D5C);

  const BehindColour(this.words, this.rgb);

  final String words;
  final int rgb;
}

/// What this person chose about cameras. It stays on this device.
extension CameraChoices on Settings {
  static const _device = 'camera.device';
  static const _quality = 'camera.quality';
  static const _hides = 'camera.hides';
  static const _loads = 'camera.loadsOnMobileData';

  /// The camera that was used last.
  String? get cameraId => choice<String>(_device);
  set cameraId(String? id) => setChoice(_device, id);

  CameraQuality get cameraQuality =>
      CameraQuality.values.asNameMap()[choice<String>(_quality)] ??
      CameraQuality.normal;
  set cameraQuality(CameraQuality quality) => setChoice(
    _quality,
    quality == CameraQuality.normal ? null : quality.name,
  );

  static const _behind = 'camera.behind';
  static const _behindColour = 'camera.behindColor';

  BehindMe get behindMe =>
      BehindMe.values.asNameMap()[choice<String>(_behind)] ?? BehindMe.asItIs;
  set behindMe(BehindMe behind) =>
      setChoice(_behind, behind == BehindMe.asItIs ? null : behind.name);

  BehindColour get behindColour =>
      BehindColour.values.asNameMap()[choice<String>(_behindColour)] ??
      BehindColour.teal;
  set behindColour(BehindColour colour) => setChoice(
    _behindColour,
    colour == BehindColour.teal ? null : colour.name,
  );

  /// Whether they see no cameras in any call.
  bool get hidesCameras => choice<bool>(_hides) ?? false;
  set hidesCameras(bool hides) => setChoice(_hides, hides ? true : null);

  bool get loadsCamerasOnMobileData => choice<bool>(_loads) ?? false;
  set loadsCamerasOnMobileData(bool loads) =>
      setChoice(_loads, loads ? true : null);
}

/// Keeps the cameras of the call to what this person and the server want.
class CallCameraChoices {
  CallCameraChoices(this._session, this._settings) {
    _session.addListener(_apply);
    _settings.addListener(_apply);
    // A computer has no mobile data that it tells apart.
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_watchConnection());
    }
    _apply();
  }

  final Session _session;
  final Settings _settings;

  StreamSubscription<List<ConnectivityResult>>? _connection;
  var _isOnMobileData = false;
  var _isDisposed = false;

  /// The channel of the call whose cameras the person asked for on mobile data.
  String? _askedIn;

  Future<void> _watchConnection() async {
    void take(List<ConnectivityResult> found) {
      _isOnMobileData =
          found.contains(ConnectivityResult.mobile) &&
          !found.contains(ConnectivityResult.wifi) &&
          !found.contains(ConnectivityResult.ethernet);
      _apply();
    }

    final system = ConnectivityPlatform.instance;
    final List<ConnectivityResult> found;
    try {
      found = await system.checkConnectivity();
    } on PlatformException {
      return; // The system does not say, so it is no reason to wait.
    } on MissingPluginException {
      return;
    }
    if (_isDisposed) return;
    take(found);
    _connection = system.onConnectivityChanged.listen(take, onError: (_) {});
  }

  /// Shows cameras again, also on mobile data until this call ends.
  void show() {
    _askedIn = _session.callChannel?.id;
    _settings.hidesCameras = false;
    _apply();
  }

  void _apply() {
    final cameras = _session.calls.cameras;
    final limits = _session.callCameraLimits;
    final channelId = _session.callChannel?.id;
    if (channelId != _askedIn) _askedIn = null;
    cameras
      ..maxHeight = limits?.maxHeight
      ..areHidden = limits == null || _settings.hidesCameras
      ..mayLoad =
          !_isOnMobileData ||
          _settings.loadsCamerasOnMobileData ||
          _askedIn != null;
    // Nothing would show that it is on.
    if (limits == null && channelId != null && cameras.isOn) {
      unawaited(cameras.turnOff());
    }
    Tray.here?.showCamera(
      isOn: _session.isCameraOn,
      onStop: () => unawaited(cameras.turnOff()),
    );
  }

  void dispose() {
    _isDisposed = true;
    _session.removeListener(_apply);
    _settings.removeListener(_apply);
    unawaited(_connection?.cancel());
    Tray.here?.showCamera(isOn: false);
  }
}
