import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../call/check_room.dart';
import 'findings.dart';
import 'test_call.dart';
import 'upload_meter.dart';

/// Asks the server for the address of this device, as [host] sees it.
typedef AskOwnAddress = Future<bool> Function(
  String host, {
  required Future<void> stopped,
});

enum SetupStep {
  ready,

  /// People are in calls, so the person says whether to measure the upload.
  asking,

  /// On a phone in the same house. It says more without Wi-Fi.
  atHome,
  running,
  done,

  /// The person stopped it. What is done stays.
  stopped,

  /// The connection broke.
  unfinished,

  /// Someone else was in the test room.
  notPrivate,

  /// The server doesn't know this check yet.
  tooOld,

  /// Too often in a row. See [SetupCheck.wait].
  tooSoon,
}

/// Tries each way from this device to the server that it is signed in to, one after the
/// other. It changes nothing there, and the call that the person is in goes on.
class SetupCheck extends ChangeNotifier {
  SetupCheck({
    required this.api,
    required this.host,
    required this.testCall,
    required this.askOwnAddress,
    required this.isLive,
    required this.isPhone,
  });

  final Null9Api api;

  /// The name of the server.
  final String host;
  final TestCall testCall;
  final AskOwnAddress askOwnAddress;

  /// Whether this app hears of messages at once.
  final bool Function() isLive;
  final bool isPhone;

  SetupStep get step => _step;
  var _step = SetupStep.ready;

  SetupFindings get findings => _findings;
  var _findings = const SetupFindings();

  /// What is looked at now.
  SetupPart? get part => _step == SetupStep.running ? _part : null;
  SetupPart _part = SetupPart.address;

  /// With [SetupStep.asking].
  int get inCalls => _inCalls;
  var _inCalls = 0;

  /// With [SetupStep.tooSoon].
  Duration get wait => _wait;
  var _wait = Duration.zero;

  /// What the server said when it refused, such as to someone who is no host any more.
  ApiException? get problem => _problem;
  ApiException? _problem;

  var _isDisposed = false;
  Completer<void> _stop = Completer();

  bool get _isStopped => _stop.isCompleted;

  /// [evenAtHome] goes on with what can be tested in the same house.
  Future<void> start({bool evenAtHome = false}) async {
    if (_step == SetupStep.running) return;
    final stop = _stop = Completer();
    _findings = const SetupFindings();
    _problem = null;
    _look(SetupPart.address);
    final before = await _try(stop, api.lookAtSetup);
    if (stop.isCompleted) return;
    if (before == null) return _end(SetupStep.tooOld);
    _findings = _findings.copyWith(origin: before.origin);
    if (_findings.isInside) {
      if (isPhone && !evenAtHome) return _end(SetupStep.atHome);
    } else if (before.inCalls > 0) {
      _inCalls = before.inCalls;
      return _end(SetupStep.asking);
    }
    await _run(stop);
  }

  /// After [SetupStep.asking].
  Future<void> goOn({required bool withUpload}) async {
    if (_step != SetupStep.asking) return;
    _findings = _findings.copyWith(leavesOutUpload: !withUpload);
    final stop = _stop = Completer();
    await _run(stop);
  }

  Future<void> _run(Completer<void> stop) async {
    var hasStarted = false;
    try {
      _look(SetupPart.address);
      final place = await _try(stop, api.startSetupCheck);
      if (stop.isCompleted) return;
      hasStarted = true;
      await _measure(stop, place);
      if (!stop.isCompleted) _end(SetupStep.done);
    } finally {
      // Also when it was stopped while the server was still answering.
      if (hasStarted || _problem == null) {
        unawaited(
          api
              .endSetupCheck()
              .timeout(const Duration(seconds: 3))
              .onError<Object>((_, _) {}),
        );
      }
    }
  }

  Future<void> _measure(Completer<void> stop, CheckPlace? place) async {
    _look(SetupPart.certificate);
    final front = await _try(stop, api.lookAtFront);
    if (front == null || stop.isCompleted) return;
    _findings = _findings.copyWith(
      hasFront: true,
      certificate: front.certificate,
      passesLive: front.passesLive,
      isLive: isLive(),
    );

    if (place == null) {
      _findings = _findings.copyWith(
        voice: CallResult.noAnswer,
        secondWay: CallResult.noAnswer,
      );
    }
    if (_findings.isInside) {
      if (place != null) await _callInside(stop, place);
    } else {
      // What is wrong with the first way depends on this, so it runs at the same time.
      final host = switch (Uri.tryParse(place?.server ?? '')?.host) {
        null || '' => this.host,
        final host => host,
      };
      final ownAddress = askOwnAddress(host, stopped: stop.future);
      if (place != null) await _callBothWays(stop, place);
      if (stop.isCompleted) return;
      _look(SetupPart.ownAddress);
      final found = await ownAddress;
      if (stop.isCompleted) return;
      _findings = _findings.copyWith(findsOwnAddress: found);
    }
    if (stop.isCompleted) return;
    if (_findings.isInside || _findings.leavesOutUpload) {
      _findings = _findings.copyWith(hasUpload: true);
    } else {
      await _timeUpload(stop);
    }
  }

  Future<void> _callInside(Completer<void> stop, CheckPlace place) async {
    _look(SetupPart.voice);
    var result = await _call(stop, place, CallWay.udp);
    if (!stop.isCompleted && result == CallResult.blocked) {
      result = await _call(stop, place, CallWay.tcp);
    }
    if (stop.isCompleted) return;
    _findings = _findings.copyWith(voice: result);
  }

  Future<void> _callBothWays(Completer<void> stop, CheckPlace place) async {
    _look(SetupPart.voice);
    final voice = await _call(stop, place, CallWay.udp);
    if (stop.isCompleted) return;
    _findings = _findings.copyWith(voice: voice);
    _look(SetupPart.secondWay);
    final secondWay = await _call(stop, place, CallWay.tcp);
    if (stop.isCompleted) return;
    _findings = _findings.copyWith(secondWay: secondWay);
  }

  Future<CallResult> _call(
    Completer<void> stop,
    CheckPlace place,
    CallWay way,
  ) async {
    final result = await testCall.run(place, way, stopped: stop.future);
    if (result == CallResult.notPrivate && !stop.isCompleted) {
      _end(SetupStep.notPrivate);
      stop.complete();
    }
    return result;
  }

  Future<void> _timeUpload(Completer<void> stop) async {
    _look(SetupPart.upload);
    final meter = UploadMeter();
    try {
      await api.receiveSetupUpload(meter.add, stopped: stop.future);
    } on ApiException {
      // What arrived before still counts.
    }
    if (stop.isCompleted) return;
    _findings = _findings.copyWith(hasUpload: true, uploadMbps: meter.mbps);
  }

  /// Null when it failed, and then the check is over too, but for an answer that is null.
  Future<T?> _try<T>(Completer<void> stop, Future<T?> Function() ask) async {
    try {
      return await ask();
    } on ApiException catch (error) {
      if (stop.isCompleted) return null;
      _problem = error;
      if (error.problem == ApiProblem.tooFast) {
        _wait = Duration(seconds: error.waitSeconds ?? 120);
        _end(SetupStep.tooSoon);
      } else {
        _end(SetupStep.unfinished);
      }
      stop.complete();
      return null;
    }
  }

  void stop() {
    if (_isStopped || _step != SetupStep.running) return;
    _end(SetupStep.stopped);
    _stop.complete();
  }

  void _look(SetupPart part) {
    _part = part;
    _end(SetupStep.running);
  }

  void _end(SetupStep step) {
    _step = step;
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    if (!_isStopped) _stop.complete();
    super.dispose();
  }
}
