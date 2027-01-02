import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show ObjectKey, Rect, Widget;

import 'call_access.dart';
import 'call_service.dart';
import 'cover.dart';
import 'media_keys.dart';
import 'part_in_screen.dart';
import 'pointing.dart';
import 'screen_part.dart';
import 'share_part.dart';
import 'share_preview.dart';
import 'share_support.dart';
import 'stream_details.dart';

/// One share by a program of its own, from choosing to its end. See "Sharing from a
/// separate part" in `docs/call-keys.md`.
class SeparateShare {
  /// Takes over a program that has just started. [_askForPlace] gives null when the server
  /// has no place for it right now, and throws a [CallException] when this person may not
  /// share. [_onChanged] runs when [isEncrypted], [height], [encoder],
  /// [covering], [zooming], [framing] or [check] may have changed,
  /// [_onProblem] with what to change in OBS, and [_onNoSound] when the picture goes out
  /// without the sound that we asked for.
  SeparateShare({
    required this.name,
    required this._part,
    required this._askForPlace,
    required this._onChanged,
    Future<bool> Function()? canZoom,
    this._onProblem,
    this._onNoSound,
  }) {
    _part.reports.listen(_onReport);
    unawaited(_part.ended.then(_onEnd));
    if (canZoom != null) unawaited(canZoom().then(_onZooms));
  }

  static const _tryAgainAfter = Duration(seconds: 1);

  /// How long everyone who watches must be able to play the chosen format before the share
  /// goes back to it. Each change is a short break for all of them.
  static const _changeBackAfter = Duration(seconds: 30);

  /// How long to try to connect before the share ends.
  static const _longestBreak = Duration(seconds: 30);

  /// What the media server must call it.
  final String name;
  final SharePart _part;

  /// What it sends with now. They belong to its watch group.
  MediaKeys? _keys;

  /// The name of the sound that goes along.
  String? _sound;

  /// Those that it has got.
  MediaKeys? _lent;
  Future<void> _work = Future.value();
  final Future<SharePlace?> Function() _askForPlace;
  final void Function() _onChanged;
  final void Function(String problem)? _onProblem;
  final void Function(WhyNoSound why)? _onNoSound;

  final _ended = Completer<String?>();
  PartLimits? _limits;
  Timer? _nextTry;
  Timer? _giveUp;

  /// What the person chose, and what we last asked the program for.
  ShareFormat _wish = ShareFormat.h264;
  ShareFormat _format = ShareFormat.h264;
  Timer? _changeBack;

  /// Whether the person's upload has room for a second size.
  bool _mayHaveLight = false;
  bool _isStopping = false;
  bool _isSending = false;
  bool _isStream = false;
  bool _isHeld = false;
  bool _zooms = false;
  bool _mayZoom = false;

  /// Whether the person picked from our own list, as on Windows. Only the graphics card can
  /// enlarge it there.
  bool _isPicked = false;

  /// Why we stopped it, in words for the person.
  String? _problem;

  /// Whether it passes on what OBS sends.
  bool get isStream => _isStream;

  /// The size of the chosen screen or window, of the part of it that viewers see, or of the
  /// stream. Null until there is one. It stays the same when a window changes size later.
  PictureSize? get size => _size;
  PictureSize? _size;
  int? get height => _size?.height;

  /// What encodes the pictures now. Null for a stream, which OBS encodes.
  ShareEncoder? get encoder => _isStream ? null : _part.encoder;

  /// What the pictures go out as. Null for a stream, and unless the person chose a newer
  /// format.
  FormatInUse? get format => _isStream || _wish == ShareFormat.h264
      ? null
      : (now: _part.format, wish: _wish, isForViewers: _format != _wish);

  /// What the pictures go out as now. H.264 for a stream, which has no other.
  ShareFormat get sentAs => format?.now ?? ShareFormat.h264;

  /// Whether pictures go out, encrypted. The program has seen that itself.
  bool get isEncrypted {
    final keys = _keys;
    return _isSending &&
        keys != null &&
        keys.slot != null &&
        !keys.isLendingPaused;
  }

  /// Completes once the program has ended, with what to tell the person. That is null when
  /// they ended it themselves.
  Future<String?> get ended => _ended.future;

  /// Captures [source] and encodes it with [encoder]. Without a source, it lets the person
  /// choose. With [withSound], it records the sound too. With [pickPart], the person then
  /// chooses what viewers see of it, and nothing goes out before that. [apps] are as in
  /// [coverFor]. False if there is nothing to share, or it was stopped meanwhile. It sends
  /// nothing before [use].
  Future<bool> start(
    PartLimits limits, {
    PartSource? source,
    EncoderChoice? encoder,
    bool withSound = false,
    PickPart? pickPart,
    List<CoveringApp> apps = const [],
  }) async {
    _mayCheck = source != null && !source.isWindow;
    if (_mayCheck) _apps = apps;
    _mayHaveLight = encoder?.inTwoSizes ?? false;
    _isPicked = source != null;
    _mayZoom = encoder?.mayZoom ?? false;
    limits = _limits = _fitting(limits);
    _wish = _format = encoder?.format ?? ShareFormat.h264;
    final hasBegun = _begin(
      await _part.choose(
        name,
        limits,
        source: source,
        encoder: encoder,
        withSound: withSound,
        isInPart: pickPart != null,
        apps: _apps,
      ),
    );
    if (!hasBegun || pickPart == null) return hasBegun;
    final screen = _screen = ValueNotifier(_size!);
    look = ScreenLook(
      size: screen,
      pictures: _part.looks,
      onSize: _part.resizePreviews,
      over: ended,
    );
    final part = await pickPart(look!);
    if (_isStopping) return false;
    if (part == null) {
      unawaited(stop());
      return false;
    }
    _place(part);
    return true;
  }

  /// Whether it captures a whole screen of Windows, as far as it looks for apps there.
  bool _mayCheck = false;
  List<CoveringApp> _apps = const [];
  ScreenCheck _check = ScreenCheck.clean;

  /// Whether one of the [coverFor] apps is open on the screen.
  ScreenCheck get check =>
      !_mayCheck || _isStopping || _apps.isEmpty && _check == ScreenCheck.clean
      ? ScreenCheck.none
      : _check;

  /// Lets nothing of the screen out while a window of one of [apps] is open on it. It has to
  /// be a whole screen, also if viewers see only a part of it.
  void coverFor(List<CoveringApp> apps) {
    if (!_mayCheck || _isStopping || listEquals(apps, _apps)) return;
    _apps = apps;
    unawaited(_part.coverFor(apps));
    _onChanged();
  }

  /// Goes on after a check that failed, once one works.
  void checkAgain() {
    if (check.isFailed) unawaited(_part.checkAgain());
  }

  /// Shows all of the screen to the person. Null unless viewers see only a part.
  ScreenLook? look;
  ValueNotifier<PictureSize>? _screen;
  ScreenPart? _shown;

  Framing get framing => _framing;
  var _framing = Framing.whole;

  /// What the person can move. Null unless viewers see only a part.
  SharedPart? get sharedPart => switch ((look, _shown)) {
    (final look?, final part?) when !_isStopping => _SharedPart(
      look,
      part,
      _move,
    ),
    _ => null,
  };

  /// Where viewers' picture is on what was chosen, for [PointedDot.within]. Null while the app
  /// doesn't know: an enlarged picture follows the mouse, and a lost frame is nowhere.
  Rect? get area => switch ((_framing, _shown)) {
    _ when zooming.isOn => null,
    (Framing.lost, _) => null,
    (Framing.part, final part?) => part.area,
    _ => PointedDot.everything,
  };

  void _move(ScreenPart part) {
    // Viewers would see it move, so the program would end the share.
    if (_isStopping || !_covering.isOn) return;
    _place(part);
  }

  void _place(ScreenPart part) {
    _shown = part;
    _size = part.size;
    // The program passes over one for another screen.
    _framing = part.of == _screen!.value ? Framing.part : Framing.lost;
    unawaited(_part.place(part));
    _onChanged();
  }

  void _onResized() {
    final (width, height) = _part.screen!;
    _screen?.value = (width: width, height: height);
    if (_shown != null) _framing = Framing.lost;
  }

  /// Waits for OBS to stream to this [port] with this [password]. False if it was stopped
  /// first. It sends nothing before [use].
  Future<bool> receive(
    PartLimits limits, {
    required int port,
    required String password,
  }) async {
    _limits = limits;
    _isStream = true;
    return _begin(
      await _part.receive(name, limits, port: port, password: password),
    );
  }

  bool _begin((int, int)? chosen) {
    if (chosen == null || _isStopping) return false;
    _size = (width: chosen.$1, height: chosen.$2);
    _onChanged();
    return true;
  }

  /// From now on, the picture goes out under the name of [keys] and with nothing else. With
  /// null, nothing goes out. The sound goes out under the name [sound].
  void use(MediaKeys? keys, {String? sound}) {
    final before = _keys;
    if (keys == before) return;
    _keys = keys;
    _sound = sound;
    _isSending = false;
    _nextTry?.cancel();
    _work = _work.then((_) async {
      if (before != null) {
        // The same slots come next, so nothing of the old keys may be left to do.
        await before.clear();
        before.takeBack(_part);
      }
      if (_isStopping || keys == null || _keys != keys) return;
      await _connect(keys);
    });
  }

  /// Connects anew, because the server now allows more than before.
  void connectAgain() {
    final keys = _keys;
    if (keys == null || _isStopping) return;
    _work = _work.then((_) async {
      if (_keys == keys && !_isStopping) await _connect(keys);
    });
  }

  /// Shows the person what it captures. Null before they have chosen something, and for a
  /// stream, which OBS shows itself.
  Widget? get preview => _isStream || _size == null || _isStopping
      ? null
      // No line on the screen shows the part there.
      : look != null && _shown != null && !_isPicked
      ? PartInScreen(key: ObjectKey(this), look: look!, part: _shown!)
      : PartPreview(
          key: ObjectKey(this),
          pictures: _part.previews,
          onSize: _part.resizePreviews,
        );

  /// Measures the picture on its way to the media server while someone listens. Gives null
  /// while none goes out.
  Stream<StreamDetails?> measure() => measureCounts(_part.counts);

  /// Leaves out all pictures of a stream, or goes on.
  void hold({required bool isHeld}) {
    if (isHeld == _isHeld) return;
    _isHeld = isHeld;
    unawaited(_part.hold(isHeld: isHeld));
  }

  /// Everyone who watches can play the newer formats in [playable]. While they can't play the
  /// one that the person chose, the picture goes out as H.264.
  void fitViewers(Set<ShareFormat> playable) {
    if (_wish == ShareFormat.h264 || _size == null || _isStopping) return;
    if (!playable.contains(_wish)) {
      _changeBack?.cancel();
      _changeBack = null;
      _changeFormat(ShareFormat.h264);
    } else if (_format != _wish) {
      _changeBack ??= Timer(_changeBackAfter, () {
        _changeBack = null;
        _changeFormat(_wish);
      });
    }
  }

  void _changeFormat(ShareFormat format) {
    if (format == _format || _isStopping) return;
    _format = format;
    unawaited(_part.changeFormat(format));
    _onChanged();
  }

  /// How far the cover is.
  Covering get covering => _covering;
  var _covering = Covering.off;

  /// Shows viewers [cover] in place of the picture, or the picture again with null. Viewers
  /// see it once [covering] says so, and not at once. A stream from OBS can't carry one.
  void cover(Cover? cover) {
    if (_isStream || _isStopping) return;
    if (cover == null && !_covering.isOn) return;
    _covering = cover == null ? Covering.off : Covering.coming;
    unawaited(_part.cover(cover));
    _onChanged();
  }

  /// Whether viewers see only the part around the mouse.
  Zooming get zooming {
    if (_isStream ||
        _isStopping ||
        _size == null ||
        !_mayZoom ||
        !_zooms ||
        _isPicked && _part.encoder == ShareEncoder.processor) {
      return Zooming.impossible;
    }
    return _isZoomed ? Zooming.on : Zooming.off;
  }

  var _isZoomed = false;

  void _onZooms(bool zooms) {
    if (!zooms || _isStopping) return;
    _zooms = true;
    _onChanged();
  }

  /// Enlarges the part around the mouse for everyone who watches, or shows everything again.
  void zoom({required bool isOn}) {
    if (!zooming.isPossible || isOn == _isZoomed) return;
    _isZoomed = isOn;
    unawaited(_part.zoom(isOn: isOn));
    _onChanged();
  }

  PartLimits _fitting(PartLimits limits) =>
      _mayHaveLight ? limits : limits.withoutLight;

  void limit(PartLimits limits) {
    limits = _fitting(limits);
    if (limits == _limits) return;
    _limits = limits;
    unawaited(_part.limit(limits));
  }

  /// Completes once the program has ended.
  Future<void> stop() {
    if (_isStopping) return ended;
    _isStopping = true;
    _changeBack?.cancel();
    _stopTrying();
    unawaited(_part.stop());
    return ended;
  }

  Future<void> _connect(MediaKeys keys) async {
    _giveUp ??= Timer(
      _longestBreak,
      () => _stopFor('Your share ended, because its connection was lost.'),
    );
    final SharePlace? place;
    try {
      place = await _askForPlace();
    } on CallException catch (error) {
      return _stopFor(error.message);
    } on CallAccessException catch (error) {
      return _stopFor(error.message);
    }
    if (_isStopping || _keys != keys) return;
    if (place == null) return _tryAgain();
    // Not before, because it could still send over the connection of the last group.
    if (_lent != keys) {
      _lent = keys;
      await keys.lend(_part, keys.me, sound: _sound);
      if (_isStopping || _keys != keys) return;
    }
    await _part.connect(
      address: place.server,
      token: place.token,
      track: keys.me,
      sound: _sound,
    );
  }

  void _tryAgain() {
    _nextTry?.cancel();
    final keys = _keys;
    if (keys == null) return;
    _nextTry = Timer(_tryAgainAfter, () => _connect(keys));
  }

  void _stopTrying() {
    _nextTry?.cancel();
    _giveUp?.cancel();
    _giveUp = null;
  }

  void _stopFor(String problem) {
    if (_isStopping) return;
    _problem = problem;
    unawaited(stop());
  }

  void _onReport(ShareReport report) {
    if (_isStopping) return;
    switch (report) {
      case ShareReport.connected:
        _stopTrying();
      case ShareReport.encrypted:
        _isSending = true;
      case ShareReport.lost:
        _isSending = false;
        _tryAgain();
      case ShareReport.wrongService:
        _onProblem?.call(
          'OBS is set to another service. In OBS, under Settings, Stream, set '
          'Service to WHIP. Then enter the server and the token again.',
        );
      case ShareReport.wrongPassword:
        _onProblem?.call(
          'OBS tried to connect with another token. Copy the one here into its '
          'Bearer Token.',
        );
      case ShareReport.wrongSettings:
        _onProblem?.call(
          'Null9 can only pass on H.264. In OBS, choose an H.264 encoder, the '
          'color format NV12, and no simulcast.',
        );
      case ShareReport.fewKeyFrames:
        _onProblem?.call(
          'New viewers wait long for the picture. In OBS, set Keyframe '
          'Interval to 1 s.',
        );
      case ShareReport.noSound:
        _onNoSound?.call(_part.whyNoSound!);
      case ShareReport.covered:
        _covering = Covering.shown;
      case ShareReport.resized:
        _onResized();
      case ShareReport.appOpen:
        final app = _part.openApp;
        _check = ScreenCheck.open(
          app == null ? null : _apps.elementAtOrNull(app),
        );
      case ShareReport.appsGone:
        _check = ScreenCheck.clean;
      case ShareReport.unchecked:
        _check = ScreenCheck.failed;
      case ShareReport.otherEncoder:
        break;
    }
    _onChanged();
  }

  void _onEnd(ShareEnd end) {
    _isStopping = true;
    _isSending = false;
    _changeBack?.cancel();
    _stopTrying();
    _keys?.takeBack(_part);
    _ended.complete(switch (end) {
      ShareEnd.stopped ||
      ShareEnd.nothingChosen ||
      ShareEnd.captureEnded ||
      ShareEnd.streamEnded => _problem,
      ShareEnd.portTaken =>
        'Another program uses the address for OBS. Close it, and then try '
            'again.',
      ShareEnd.tooTall =>
        'Your stream ended, because this server allows at most '
            '${_limits?.height} lines. In OBS, lower the output resolution.',
      ShareEnd.tooFast =>
        'Your stream ended, because this server allows at most '
            '${_limits?.frameRate} frames per second. Lower them in OBS.',
      ShareEnd.tooMuchData =>
        'Your stream ended, because this server allows at most '
            '${_limits?.kbps} kilobits per second. In OBS, lower the bitrate.',
      ShareEnd.notEncrypted =>
        'Your share ended, because its encryption did not work.',
      ShareEnd.broken || ShareEnd.crashed =>
        _problem ??
            'Your share ended, because the program that '
                '${_isStream ? 'takes your stream' : 'captures your screen'} '
                'stopped working.',
    });
  }
}

class _SharedPart implements SharedPart {
  const _SharedPart(this.look, this.part, this._move);

  @override
  final ScreenLook look;
  @override
  final ScreenPart part;
  final void Function(ScreenPart part) _move;

  @override
  void place(ScreenPart part) => _move(part);
}
