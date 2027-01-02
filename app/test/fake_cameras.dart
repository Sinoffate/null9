import 'package:camera_background/camera_background.dart';
import 'package:flutter/widgets.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';

/// Cameras that do what a test says.
class FakeCameras extends ChangeNotifier implements Cameras {
  List<CallCamera> _all = const [];
  @override
  List<CallCamera> get all => _all;
  set all(List<CallCamera> all) {
    _all = all;
    notifyListeners();
  }

  bool _mayUse = true;
  @override
  bool get mayUse => _mayUse;
  set mayUse(bool mayUse) {
    _mayUse = mayUse;
    notifyListeners();
  }

  CameraEnd? _ended;
  @override
  CameraEnd? get ended => _ended;
  set ended(CameraEnd? ended) {
    _ended = ended;
    notifyListeners();
  }

  @override
  bool get isOn => _all.any((camera) => camera.isMine);

  List<CameraDevice> found = const [
    CameraDevice(id: 'one', name: 'Desk camera'),
    CameraDevice(id: 'two', name: 'Other camera'),
  ];
  @override
  Future<List<CameraDevice>> devices() async => found;

  @override
  bool hasBackgrounds = false;

  /// The one that is on.
  @override
  CameraDevice? device;
  Behind behind = Behind.asItIs;

  BackgroundState _background = BackgroundState.runs;
  @override
  BackgroundState get background => _background;
  set background(BackgroundState state) {
    _background = state;
    all = [
      for (final camera in _all)
        camera.isMine
            ? CallCamera(
                personId: camera.personId,
                isMine: true,
                sign: state == BackgroundState.runs
                    ? CameraSign.shown
                    : CameraSign.heldBack,
              )
            : camera,
    ];
  }

  /// How the background does in a camera that opens now.
  BackgroundState opening = BackgroundState.runs;

  @override
  void tryBackgroundAgain() {
    done.add('again');
    background = BackgroundState.starting;
  }

  /// What was done, in order.
  final done = <String>[];
  CallException? problem;

  /// How long a camera takes to open, and whether it has a picture by then.
  Duration delay = Duration.zero;
  bool isBlank = false;
  FakePreview? last;

  /// How long the media server takes to accept a camera that is being turned on.
  Duration sending = Duration.zero;

  @override
  Future<CameraPreview> open({
    CameraDevice? device,
    CameraQuality quality = CameraQuality.normal,
    Behind behind = Behind.asItIs,
  }) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (problem case final problem?) throw problem;
    final isInUse = hasBackgrounds && isOn && device == this.device;
    done.add('${isInUse ? 'look at' : 'open'} ${device?.id} ${quality.name}');
    return last = FakePreview(
      this,
      device,
      behind: behind,
      isInUse: isInUse,
      background: hasBackgrounds ? ValueNotifier(opening) : null,
    )..hasPicture.value = !isBlank;
  }

  @override
  Future<void> turnOn(CameraPreview preview) async {
    done.add('on');
    (preview as FakePreview).isSent = true;
    device = preview.device;
    behind = preview.behind;
    all = [
      const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
      ..._all.where((camera) => !camera.isMine),
    ];
    if (sending > Duration.zero) await Future<void>.delayed(sending);
  }

  @override
  Future<void> turnOff([CameraEnd? why]) async {
    done.add('off');
    ended = why;
    all = [..._all.where((camera) => !camera.isMine)];
  }

  @override
  Future<void> turnAround() async => done.add('around');

  @override
  int? maxHeight;

  bool _areHidden = false;
  @override
  bool get areHidden => _areHidden;
  @override
  set areHidden(bool areHidden) {
    if (areHidden == _areHidden) return;
    _areHidden = areHidden;
    notifyListeners();
  }

  bool _mayLoad = true;
  @override
  bool get mayLoad => _mayLoad;
  @override
  set mayLoad(bool mayLoad) {
    if (mayLoad == _mayLoad) return;
    _mayLoad = mayLoad;
    notifyListeners();
  }

  @override
  void hide(String personId) => done.add('hide $personId');
  @override
  void show(String personId) => done.add('show $personId');

  @override
  Widget pictureOf(String personId) => ColoredBox(
    key: ValueKey('camera of $personId'),
    color: const Color(0xFF009688),
    child: const SizedBox.expand(),
  );
}

class FakePreview implements CameraPreview {
  FakePreview(
    this._cameras,
    this.device, {
    required this.behind,
    required this.isInUse,
    required this.background,
  });

  final FakeCameras _cameras;
  bool isSent = false;

  @override
  final CameraDevice? device;
  @override
  Behind behind;
  @override
  final bool isInUse;
  @override
  final ValueNotifier<BackgroundState>? background;
  @override
  void tryBackgroundAgain() {
    _cameras.done.add('preview again');
    background!.value = BackgroundState.starting;
  }

  @override
  bool isMirrored = true;
  @override
  final hasPicture = ValueNotifier(true);
  @override
  Widget get picture => const ColoredBox(color: Color(0xFF009688));
  @override
  Future<void> turnAround() async => _cameras.done.add('preview around');
  @override
  Future<void> close() async {
    if (!isSent) _cameras.done.add('close');
  }
}
