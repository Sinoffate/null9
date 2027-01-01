import 'package:camera_background/camera_background.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'call_service.dart';

/// The cameras of a call. It tells its listeners about every change.
///
/// The camera of this person is off in every new call. Only [turnOn] sends it, and only
/// after they saw their own picture.
abstract interface class Cameras implements Listenable {
  /// Whether the media server takes a camera from this person now.
  bool get mayUse;

  /// Whether this person's camera is on, also while its encryption is still being checked.
  bool get isOn;

  /// Why their camera went off, if they did not turn it off. Null once it is on again, and
  /// in the next call.
  CameraEnd? get ended;

  /// Everyone in the call whose camera is on, this person too.
  List<CallCamera> get all;

  /// The cameras to choose from.
  Future<List<CameraDevice>> devices();

  /// Shows this person their own camera, and sends nothing. Without a [device], it takes the
  /// front camera of a phone, or the first one of a computer. Throws a [CameraException] if
  /// it can't.
  ///
  /// If that camera is on already and [hasBackgrounds], others go on seeing it as before.
  Future<CameraPreview> open({
    CameraDevice? device,
    CameraQuality quality = CameraQuality.normal,
    Behind behind = Behind.asItIs,
  });

  /// Whether something else than the room can be behind this person.
  bool get hasBackgrounds;

  /// The camera that is on. Null if none is, or if nobody knows which.
  CameraDevice? get device;

  /// How what is behind this person does, while their camera is on. Nobody sees them unless
  /// it [BackgroundState.runs].
  BackgroundState get background;

  /// Starts it once more, after it has stopped.
  void tryBackgroundAgain();

  /// Sends what [preview] shows to everyone in the call, in place of the camera that was on
  /// before. Only the person may ask for this. Throws a [CallException] if it can't.
  Future<void> turnOn(CameraPreview preview);

  /// Turns it off for everyone at once. [why] stays in [ended] if it was on, for when the
  /// person did not ask for it.
  Future<void> turnOff([CameraEnd? why]);

  /// Goes on with the other camera of a phone.
  Future<void> turnAround();

  /// The most lines of a picture that this server allows, for this camera and later ones.
  /// Null for no limit.
  abstract int? maxHeight;

  /// Whether this person sees no cameras at all, in this call and later ones.
  abstract bool areHidden;

  /// Whether to receive cameras now. A phone on mobile data waits until it is asked to.
  abstract bool mayLoad;

  /// Receives no more of one person's camera until the call ends, or until [show].
  void hide(String personId);
  void show(String personId);

  /// The picture of a [CallCamera], which is empty unless it is [CameraSign.shown]. It is
  /// received only while this widget is on screen, and no larger than that needs.
  Widget pictureOf(String personId);
}

/// Why a camera gives no picture.
enum CameraProblem {
  /// Most often, another program uses it.
  noPicture,

  /// The system does not let Null9 use one.
  blocked,

  /// There is none.
  missing,
}

class CameraException extends CallException {
  const CameraException(super.message, this.problem);

  final CameraProblem problem;
}

/// This person's own camera, before anyone else sees it.
abstract interface class CameraPreview {
  /// Whether the picture is that of a mirror, as people expect to see themselves.
  bool get isMirrored;
  CameraDevice? get device;
  Widget get picture;

  /// Whether there is anything to see yet.
  ValueNotifier<bool> get hasPicture;

  /// What is behind the person here.
  abstract Behind behind;

  /// Null if the picture is always as the camera gives it.
  ValueListenable<BackgroundState>? get background;

  void tryBackgroundAgain();

  /// Whether others see the same camera already, maybe with something else behind the
  /// person.
  bool get isInUse;

  Future<void> turnAround();

  /// Turns the camera off, unless it is being sent by now.
  Future<void> close();
}

enum CameraEnd {
  /// It was unplugged, or gives no more pictures.
  stopped('Your camera stopped.'),

  /// The permission has gone, or a moderator stopped it. The Null9 server knows which.
  notAllowed('You may not use a camera here any more.'),

  /// Null9 left the screen of a phone.
  leftScreen('Your camera went off when you left Null9.'),

  /// It stays off afterwards.
  phoneRang('Your camera is off since your phone rang.'),

  failed('Your camera went off, because it could not be sent safely.');

  const CameraEnd(this.message);

  final String message;
}

enum CameraSign {
  /// Its encryption is being checked.
  checking,
  shown,

  /// This person's own one is on, but nobody gets it: what is behind them doesn't run. See
  /// [Cameras.background].
  heldBack,

  /// It did not pass the check for 5 seconds. Its picture stays away.
  problem,

  /// It waits, so that the voices stay clear.
  paused,

  /// The connection of this device is lost for a moment.
  reconnecting,

  /// This person hid it, or all of them.
  hidden,

  /// See [Cameras.mayLoad].
  notLoaded,
}

@immutable
class CallCamera {
  const CallCamera({
    required this.personId,
    required this.isMine,
    required this.sign,
  });

  /// The [CallPerson.id] of whose camera it is.
  final String personId;
  final bool isMine;
  final CameraSign sign;

  @override
  bool operator ==(Object other) =>
      other is CallCamera &&
      other.personId == personId &&
      other.isMine == isMine &&
      other.sign == sign;

  @override
  int get hashCode => Object.hash(personId, isMine, sign);
}

@immutable
class CameraDevice {
  const CameraDevice({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is CameraDevice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// The largest picture to send. Someone with a small tile gets a smaller one.
enum CameraQuality {
  high(1920, 1080, 2500),
  normal(1280, 720, 1500),
  low(640, 360, 500);

  const CameraQuality(this.width, this.height, this.kbps);

  final int width;
  final int height;
  final int kbps;

  /// The best one with at most [lines], or the smallest.
  CameraQuality within(int? lines) => lines == null || height <= lines
      ? this
      : values.firstWhere(
          (one) => one.height <= lines,
          orElse: () => CameraQuality.low,
        );
}
