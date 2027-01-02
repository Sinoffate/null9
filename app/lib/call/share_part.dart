import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

import '../debug_log/call_entries.dart';
import '../debug_log/debug_log.dart';
import 'cover.dart';
import 'covering_app.dart';
import 'media_keys.dart';
import 'picture_sizes.dart';
import 'screen_part.dart';
import 'share_preview.dart';
import 'share_support.dart';
import 'stream_details.dart';

/// The most that the program may send. Null [height] means as many lines as there are.
class PartLimits {
  const PartLimits({
    required this.frameRate,
    required this.height,
    required this.kbps,
    this.hasLight = false,
  });

  /// The nearest that the program accepts.
  PartLimits.within({
    required int frameRate,
    required int? height,
    required int kbps,
    bool hasLight = false,
  }) : this(
         frameRate: frameRate.clamp(1, 1000),
         height: height == null ? null : max(16, height),
         kbps: max(1, kbps),
         hasLight: hasLight,
       );

  final int frameRate;
  final int? height;
  final int kbps;

  /// Whether a smaller size may go out too, on top of [kbps]. The program sends it only if the
  /// graphics card encodes H.264 or AV1, and stops it when there is no room.
  final bool hasLight;

  PartLimits get withoutLight =>
      PartLimits(frameRate: frameRate, height: height, kbps: kbps);

  Map<String, Object?> toJson() => {
    'frame_rate': frameRate,
    'height': height,
    'kbps': kbps,
    if (hasLight) 'light': LightSize.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is PartLimits &&
      other.frameRate == frameRate &&
      other.height == height &&
      other.kbps == kbps &&
      other.hasLight == hasLight;

  @override
  int get hashCode => Object.hash(frameRate, height, kbps, hasLight);
}

/// A screen or window, by the number that Windows and the kit's list give it.
typedef PartSource = ({int id, bool isWindow});

/// What the program says while it runs.
enum ShareReport {
  /// It is in the call, and sends nothing yet.
  connected,

  /// Pictures go out, encrypted with the key in use.
  encrypted,

  /// The connection broke, and nothing is sent. It needs a new token.
  lost,

  /// OBS is set to another service than WHIP.
  wrongService,

  /// OBS has another password.
  wrongPassword,

  /// OBS makes a kind of picture that we can't pass on.
  wrongSettings,

  /// There is too much time between the key frames of OBS.
  fewKeyFrames,

  /// Something else encodes the pictures now. See [SharePart.encoder].
  otherEncoder,

  /// The picture goes out without sound. See [SharePart.whyNoSound].
  noSound,

  /// Viewers get the newest [SharePart.cover], and nothing else.
  covered,

  /// The screen has another size than [ScreenPart.of]. Nothing of it goes out before there is
  /// another part. See [SharePart.screen].
  resized,

  /// An app that covers the screen is open there. See [SharePart.openApp].
  appOpen,

  /// It is gone, and new pictures of the screen go out again.
  appsGone,

  /// The check for such apps did not work. Nothing of the screen goes out before
  /// [SharePart.checkAgain].
  unchecked,
}

/// Why the sound of a share does not go along.
enum WhyNoSound {
  /// This system can't record it, or something is wrong with its sound.
  failed,

  /// The window belongs to Null9, or to a program that started it.
  isOurs,

  /// The window has gone, or does not say whose it is.
  unknownWindow,

  /// The person may not speak there.
  notAllowed,
}

/// Why a share ended.
enum ShareEnd {
  /// We asked for it.
  stopped,

  /// The person closed the desktop's window to choose.
  nothingChosen,

  /// The shared window was closed, or the desktop ended the share.
  captureEnded,

  /// OBS stopped streaming.
  streamEnded,

  /// Another program uses the port for OBS.
  portTaken,

  /// The stream has more than the server allows: lines, frames or data.
  tooTall,
  tooFast,
  tooMuchData,

  /// The encryption did not work, so nothing was sent.
  notEncrypted,

  /// It said that it can't go on.
  broken,

  /// It ended without a word, or we ended it because it did not answer.
  crashed,
}

/// The program that shares a screen or window on Linux under Wayland, or on Windows with the
/// encoder of the graphics card, or passes on a stream from OBS, and what we say to it. See
/// "Sharing from a separate part" in `docs/call-keys.md`, and `docs/obs-streams.md`.
///
/// Every command completes once the program has confirmed it, or has ended. Either way it
/// is true from then on, because a program that has ended sends nothing.
class SharePart implements KeyHolder {
  /// Takes over a program that has just started.
  SharePart(this._program) {
    // It can end while we write.
    _program.stdin.done.ignore();
    _program.stderr.drain<void>().ignore();
    final isSilent = Completer<void>();
    _program.stdout.listen(_hear, onDone: isSilent.complete);
    _alive = Timer.periodic(const Duration(seconds: 1), (_) => _say('alive'));
    // Its last words can arrive after its end.
    unawaited(
      Future.wait([_program.exitCode, isSilent.future]).then((_) => _close()),
    );
  }

  /// Where the program is, next to the app itself. We never look for it anywhere else.
  /// Null where the app comes without it.
  static String? installed() {
    if (!Platform.isLinux && !Platform.isWindows) return null;
    final name = Platform.isWindows ? 'null9-share.exe' : 'null9-share';
    final program = File(
      '${File(Platform.resolvedExecutable).parent.path}/$name',
    );
    return program.existsSync() ? program.path : null;
  }

  /// Starts [program], which belongs to the app. It gets only what the system needs from our
  /// environment.
  static Future<SharePart> start(String program) async => SharePart(
    await Process.start(
      program,
      const [],
      environment: {
        for (final name in _passedOn) name: ?Platform.environment[name],
      },
      includeParentEnvironment: false,
    ),
  );

  static const _passedOn = [
    'DBUS_SESSION_BUS_ADDRESS',
    'HOME',
    'LANG',
    'SystemRoot', // Windows has no network without it.
    'WAYLAND_DISPLAY',
    'XDG_CURRENT_DESKTOP',
    'XDG_RUNTIME_DIR',
    'XDG_SESSION_TYPE',
  ];

  /// How long it may take to confirm.
  static const _patience = Duration(seconds: 1);

  /// The same while it takes in a [cover], whose picture has up to 8 megabytes.
  static const _patienceForCover = Duration(seconds: 4);

  /// How long it may take to give its first answer. Loading it from a slow disk can take
  /// seconds. It has no key before that.
  static const _starting = Duration(seconds: 10);

  /// How long it may take to leave the call. By then it sends nothing.
  static const _goodbye = Duration(seconds: 2);

  /// Longer than anything it says.
  static const _longestLine = 1024;

  static const _onCard = [ShareEncoder.nvenc, ShareEncoder.card];

  final Process _program;
  late final Timer _alive;
  final _heard = <int>[];

  /// The picture whose pixels arrive now, and how many bytes are there.
  PreviewPicture? _arriving;
  int _arrived = 0;
  final _waiting = <int, ({Completer<void> done, Timer timer})>{};
  final _reports = StreamController<ShareReport>.broadcast();
  final _chosen = Completer<(int, int)?>();
  final _encoders = Completer<CardFormats>();

  /// Whether [zoom] works on this computer. Known once [encoders] completes.
  bool get zooms => _zooms;
  bool _zooms = false;
  final _ended = Completer<ShareEnd>();
  Timer? _leaving;
  ShareEnd? _why;
  int _count = 0;
  bool _hasAnswered = false;

  /// What encodes the pictures now.
  ShareEncoder get encoder => _encoder;
  ShareEncoder _encoder = ShareEncoder.processor;

  /// The format of those pictures.
  ShareFormat get format => _format;
  ShareFormat _format = ShareFormat.h264;

  /// Why there is no sound, although we asked for it.
  WhyNoSound? get whyNoSound => _whyNoSound;
  WhyNoSound? _whyNoSound;

  Stream<ShareReport> get reports => _reports.stream;

  /// Small pictures of what it captures, at most 30 a second. It makes them only while someone
  /// listens. Not for [receive].
  Stream<PreviewPicture> get previews => _previews.stream;
  late final _previews = StreamController<PreviewPicture>.broadcast(
    onListen: _askForPreviews,
    onCancel: () => _say({'preview': null}),
  );
  var _previewSize = (width: 640, height: 360);

  /// Makes the [previews] at most this large. They keep the shape of what it captures.
  void resizePreviews(int width, int height) {
    final size = (
      width: width.clamp(1, PreviewPicture.mostWidth),
      height: height.clamp(1, PreviewPicture.mostHeight),
    );
    if (size == _previewSize) return;
    _previewSize = size;
    if (_previews.hasListener) _askForPreviews();
  }

  void _askForPreviews() => _say({
    'preview': {'width': _previewSize.width, 'height': _previewSize.height},
  });

  /// What it has counted while sending the picture, about every second. It counts only while
  /// someone listens, and says nothing while no picture goes out.
  Stream<List<StatsReport>> get counts => _counts.stream;
  late final _counts = StreamController<List<StatsReport>>.broadcast(
    onListen: () => _say({'measure': true}),
    onCancel: () => _say({'measure': false}),
  );

  /// Whether it passes on what OBS encodes.
  bool _isStream = false;

  /// The same pictures of the whole screen, one each second, where [place] says what viewers
  /// see of it. Meanwhile [previews] show the whole screen too.
  Stream<PreviewPicture> get looks => _looks.stream;
  late final _looks = StreamController<PreviewPicture>.broadcast(
    onListen: _startLooking,
    onCancel: _stopLooking,
  );
  StreamSubscription<PreviewPicture>? _looking;

  Future<void> _startLooking() async {
    final looking = _looking = previews.listen(null);
    await _say({'look': true});
    // Those from before show only the part.
    if (_looking == looking) looking.onData(_looks.add);
  }

  void _stopLooking() {
    unawaited(_looking?.cancel());
    _looking = null;
    unawaited(_say({'look': false}));
  }

  /// Completes once the program has ended.
  Future<ShareEnd> get ended => _ended.future;

  /// Asks which encoders of the graphics card work on this computer. The program ends after
  /// that.
  Future<CardFormats> encoders() {
    _say('encoders');
    return _encoders.future;
  }

  /// Shares [source] with [encoder]. Without a source, the desktop asks the person what to
  /// share. Gives its width and height, or null if there is nothing to share.
  /// [name] is what the media server must call it. With [withSound], it also records what
  /// the source plays, or the whole computer, but never what this app plays. With [isInPart],
  /// nothing of the source goes out before [place]. [apps] are as in [coverFor], and only for a
  /// screen.
  Future<(int, int)?> choose(
    String name,
    PartLimits limits, {
    PartSource? source,
    EncoderChoice? encoder,
    bool withSound = false,
    bool isInPart = false,
    List<CoveringApp> apps = const [],
  }) {
    _say({
      'start': {
        'name': name,
        'cursor': true,
        'limits': limits,
        if (source case (:final id, :final isWindow))
          'what': {isWindow ? 'window' : 'screen': id},
        if (encoder != null) ...{
          'encoder': encoder.encoder.name,
          'preset': encoder.preset,
          if (encoder.format != ShareFormat.h264) 'format': encoder.format.name,
          if (encoder.mayZoom) 'may_zoom': true,
        },
        if (withSound) 'sound_without': pid,
        if (isInPart) 'in_part': true,
        if (apps.isNotEmpty) 'apps': apps,
      },
    });
    return _chosen.future;
  }

  /// Waits for a stream from OBS on this [port] of this computer. OBS must know the
  /// [password]. Gives the size of its picture once it begins, or null if it never does.
  Future<(int, int)?> receive(
    String name,
    PartLimits limits, {
    required int port,
    required String password,
  }) {
    _isStream = true;
    _say({
      'receive': {'name': name, 'limits': limits},
    });
    _say({
      'open': {'port': port, 'password': password},
    });
    return _chosen.future;
  }

  /// Leaves out all pictures of a stream, or goes on.
  Future<void> hold({required bool isHeld}) => _say({'hold': isHeld});

  /// Connects to the media server, also again after the connection was lost. The picture
  /// goes out under the name [track], and the sound under the name [sound].
  Future<void> connect({
    required String address,
    required String token,
    required String track,
    String? sound,
  }) => _say({
    'connect': {
      'address': address,
      'token': token,
      'track': track,
      'sound': ?sound,
    },
  });

  @override
  Future<void> setKey(int slot, Uint8List key, [Uint8List? sound]) => _say({
    'key': {
      'slot': slot,
      'key': _digits(key),
      if (sound != null) 'sound': _digits(sound),
    },
  });

  static String _digits(Uint8List key) =>
      [for (final byte in key) byte.toRadixString(16).padLeft(2, '0')].join();

  @override
  Future<void> forget(int slot) => _say({
    'forget': {'slot': slot},
  });

  @override
  Future<void> useSlot(int? slot) => _say({
    'use': {'slot': slot},
  });

  Future<void> limit(PartLimits limits) => _say({'limit': limits});

  /// Encodes as [format] from now on, if the card can. The program then says that the
  /// connection is [ShareReport.lost], because another format needs a new one. Only after
  /// [choose].
  Future<void> changeFormat(ShareFormat format) =>
      _say({'format': format.name});

  /// Ends the share. Completes when the program has ended.
  Future<void> stop() async {
    _leaving ??= Timer(_goodbye, _end);
    unawaited(_say('stop'));
    await ended;
  }

  /// Shows viewers [cover] instead of the picture, or the picture again with null. Nothing of
  /// the screen goes on once the program hears of it, and [ShareReport.covered] says when
  /// viewers get the cover. Not for [receive].
  Future<void> cover(Cover? cover) {
    final picture = cover?.picture;
    final isConfirmed = _say({
      'cover': cover == null
          ? null
          : {
              'color': [cover.color.red, cover.color.green, cover.color.blue],
              if (picture != null)
                'picture': {'width': picture.width, 'height': picture.height},
              'keeps_sound': cover.keepsSound,
            },
    }, picture?.pixels);
    _cover = cover == null ? null : _count;
    return isConfirmed;
  }

  /// Enlarges the part around the mouse for all viewers, or shows everything again. Where it
  /// can't work, the program passes over it. Not for [receive].
  Future<void> zoom({required bool isOn}) => _say({'zoom': isOn});

  /// Lets only [part] of the screen out from now on. Needs [choose] with a part. If there was
  /// one before, the share has to be covered, or the program ends.
  Future<void> place(ScreenPart part) => _say({'area': part});

  /// Lets nothing of the screen out while a window of one of [apps] is open on it. Only after
  /// [choose] with a screen of Windows.
  Future<void> coverFor(List<CoveringApp> apps) => _say({'apps': apps});

  /// Goes on after [ShareReport.unchecked], once a check works.
  Future<void> checkAgain() => _say('check_again');

  /// The place of the app that is open in the newest list. Null if Windows does not say whose
  /// window it is.
  int? get openApp => _openApp;
  int? _openApp;

  /// The size of the whole screen, as [ShareReport.resized] said last.
  (int, int)? get screen => _screen;
  (int, int)? _screen;

  /// The number of the command for the cover that is wanted now.
  int? _cover;

  /// The number of the newest command that came with a picture.
  int? _drawn;

  /// Says [command], and then sends [pixels] if it needs them.
  Future<void> _say(Object command, [Uint8List? pixels]) {
    if (_ended.isCompleted || _why != null) {
      return ended;
    }
    final n = ++_count;
    final done = Completer<void>();
    if (pixels != null) _drawn = n;
    _waiting[n] = (done: done, timer: _wait());
    _program.stdin.writeln(jsonEncode({'n': n, 'do': command}));
    if (pixels != null) _program.stdin.add(pixels);
    return done.future;
  }

  Timer _wait() => Timer(switch (_hasAnswered) {
    false => _starting,
    // It reads in order, so this waits for the picture too.
    true when _waiting.containsKey(_drawn) || _drawn == _count =>
      _patienceForCover,
    true => _patience,
  }, _end);

  /// It runs now, so what it has not confirmed yet has to come as fast as anything later.
  void _answered() {
    if (_hasAnswered) return;
    _hasAnswered = true;
    _waiting.updateAll((_, waiting) {
      waiting.timer.cancel();
      return (done: waiting.done, timer: _wait());
    });
  }

  void _hear(List<int> bytes) {
    for (var i = 0; i < bytes.length; i++) {
      if (_arriving case final picture?) {
        final count = min(bytes.length - i, picture.pixels.length - _arrived);
        picture.pixels.setRange(_arrived, _arrived + count, bytes, i);
        _arrived += count;
        i += count - 1;
        if (_arrived < picture.pixels.length) return;
        _arriving = null;
        if (!_previews.isClosed) _previews.add(picture);
        continue;
      }
      final byte = bytes[i];
      if (byte != 0x0a) {
        _heard.add(byte);
        if (_heard.length <= _longestLine) continue;
        return _end();
      }
      final line = utf8.decode(_heard, allowMalformed: true);
      _heard.clear();
      try {
        if (!_understand(jsonDecode(line))) return _end();
      } on FormatException {
        return _end();
      }
    }
  }

  /// Takes in one report. False if it makes no sense.
  bool _understand(Object? report) {
    switch (report) {
      case {'is': 'done', 'n': final int n}:
        final waiting = _waiting.remove(n);
        waiting?.timer.cancel();
        waiting?.done.complete();
        _answered();
        return waiting != null;
      case {
            'is': 'chosen',
            'width': final int width,
            'height': final int height,
          }
          when width > 0 && height > 0 && !_chosen.isCompleted:
        _chosen.complete((width, height));
      case {'is': 'encoders', 'work': final List<Object?> work}
          when !_encoders.isCompleted:
        final newer = switch (report['newer']) {
          final List<Object?> pairs => pairs,
          _ => const [],
        };
        final known = {
          for (final name in work)
            for (final one in _onCard)
              if (one.name == name)
                one: ShareFormat.named([
                  for (final pair in newer)
                    if (pair case [final String by, final String format]
                        when by == name)
                      format,
                ]),
        };
        if (known.length != work.length) return false;
        _zooms = report['zooms'] == true;
        _encoders.complete(known);
      case {'is': 'encoded_by', 'encoder': final String name}:
        final format = switch (report['format']) {
          null => ShareFormat.h264,
          final name => ShareFormat.named([name]).firstOrNull,
        };
        final now = [
          ..._onCard,
          ShareEncoder.processor,
        ].where((one) => one.name == name).firstOrNull;
        if (now == null || format == null) return false;
        _encoder = now;
        _format = format;
        _reports.add(ShareReport.otherEncoder);
      case {'is': 'no_sound', 'why': final String name}:
        final why = switch (name) {
          'failed' => WhyNoSound.failed,
          'is_ours' => WhyNoSound.isOurs,
          'unknown_window' => WhyNoSound.unknownWindow,
          'not_allowed' => WhyNoSound.notAllowed,
          _ => null,
        };
        if (why == null) return false;
        _whyNoSound = why;
        _reports.add(ShareReport.noSound);
      case {
            'is': 'preview',
            'width': final int width,
            'height': final int height,
          }
          when width > 0 &&
              width <= PreviewPicture.mostWidth &&
              height > 0 &&
              height <= PreviewPicture.mostHeight:
        _arriving = PreviewPicture(
          width,
          height,
          Uint8List(width * height * 4),
        );
        _arrived = 0;
      case {
            'is': 'sent',
            'stream': final int stream,
            'bytes': final int bytes,
            'frames': final int frames,
            'width': final int width,
            'height': final int height,
            'codec': final String? codec,
            'round_trip': final num? trip,
            'lost': final num? lost,
            'limit': final String? limit,
            'goal_kbps': final int? goal,
            'most_kbps': final int most,
          }
          when [
                bytes,
                frames,
                width,
                height,
                goal ?? 0,
                most,
              ].every((one) => one >= 0) &&
              (trip ?? 0) >= 0 &&
              (lost ?? 0) >= 0 &&
              const [null, 'bandwidth', 'cpu'].contains(limit):
        // The names are those that the media library uses in the app.
        StatsReport report(String type, Map<String, Object?> values) =>
            StatsReport('$type-$stream', type, 0, values);
        if (_counts.isClosed) break;
        _counts.add([
          report('outbound-rtp', {
            'bytesSent': bytes,
            'framesSent': frames,
            // It does not know the size before the first picture.
            if (width > 0 && height > 0) ...{
              'frameWidth': width,
              'frameHeight': height,
            },
            'codecId': 'codec-$stream',
            if (!_isStream)
              'powerEfficientEncoder': _encoder != ShareEncoder.processor,
            'qualityLimitationReason': limit,
            StreamMeter.goal: goal,
            StreamMeter.most: most,
          }),
          if (codec != null) report('codec', {'mimeType': 'video/$codec'}),
          report('remote-inbound-rtp', {
            'roundTripTime': trip,
            'fractionLost': lost,
          }),
        ]);
      case {
            'is': 'resized',
            'width': final int width,
            'height': final int height,
          }
          when width > 0 && height > 0:
        _screen = (width, height);
        _reports.add(ShareReport.resized);
      case {'is': 'app_open', 'app': final int? app}:
        _openApp = app;
        _reports.add(ShareReport.appOpen);
      case {'is': 'apps_gone'}:
        _reports.add(ShareReport.appsGone);
      case {'is': 'unchecked'}:
        _reports.add(ShareReport.unchecked);
      case {'is': 'connected'}:
        _reports.add(ShareReport.connected);
      case {'is': 'encrypted'}:
        _reports.add(ShareReport.encrypted);
      case {'is': 'covered'}:
        // It can be about the cover before the newest one.
        if (_cover case final n? when !_waiting.containsKey(n)) {
          _reports.add(ShareReport.covered);
        }
      case {'is': 'lost'}:
        _reports.add(ShareReport.lost);
      case {'is': 'problem', 'what': 'service'}:
        _reports.add(ShareReport.wrongService);
      case {'is': 'problem', 'what': 'password'}:
        _reports.add(ShareReport.wrongPassword);
      case {'is': 'problem', 'what': 'settings'}:
        _reports.add(ShareReport.wrongSettings);
      case {'is': 'problem', 'what': 'key_frames'}:
        _reports.add(ShareReport.fewKeyFrames);
      case {'is': 'ended', 'why': final String why}:
        _why = switch (why) {
          'stopped' => ShareEnd.stopped,
          'nothing_chosen' => ShareEnd.nothingChosen,
          'capture_ended' => ShareEnd.captureEnded,
          'stream_ended' => ShareEnd.streamEnded,
          'port_taken' => ShareEnd.portTaken,
          'too_tall' => ShareEnd.tooTall,
          'too_fast' => ShareEnd.tooFast,
          'too_much_data' => ShareEnd.tooMuchData,
          'not_encrypted' => ShareEnd.notEncrypted,
          'cannot_capture' ||
          'wrong_codec' ||
          'not_understood' => ShareEnd.broken,
          _ => null,
        };
        if (_why == null) return false;
        // It ends by itself now, but we make sure.
        _leaving ??= Timer(_goodbye, _end);
      default:
        return false;
    }
    return true;
  }

  /// Ends the program at once, whatever it is doing. [_close] runs when it has ended.
  void _end() => _program.kill(ProcessSignal.sigkill);

  void _close() {
    if (_ended.isCompleted) return;
    _alive.cancel();
    final isAsked = _leaving != null;
    _leaving?.cancel();
    final why = _why ?? (isAsked ? ShareEnd.stopped : ShareEnd.crashed);
    debugLog.add(SharePartEnded(why));
    _ended.complete(why);
    if (!_chosen.isCompleted) _chosen.complete(null);
    if (!_encoders.isCompleted) _encoders.complete(const {});
    for (final waiting in _waiting.values) {
      waiting.timer.cancel();
      waiting.done.complete();
    }
    _waiting.clear();
    unawaited(_reports.close());
    unawaited(_previews.close());
    unawaited(_counts.close());
  }
}
