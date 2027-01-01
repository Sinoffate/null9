import 'package:null9/headset/headset_system.dart';

/// Stands in for the part of the system that knows the buttons of headsets.
class FakeHeadset implements HeadsetSystem {
  FakeHeadset({this.playIsInstead = false});

  @override
  final bool playIsInstead;

  /// What it was asked for, in order: "call", "play" or "stop".
  final asked = <String>[];

  /// What it was told about muting.
  final muted = <bool>[];

  Future<void> Function(HeadsetSign sign)? _listener;

  @override
  set onSign(Future<void> Function(HeadsetSign sign)? listener) =>
      _listener = listener;

  Future<void> press({bool isPlay = false}) async =>
      _listener?.call(HeadsetPress(isPlay: isPlay));

  Future<void> mute(bool isMuted) async =>
      _listener?.call(HeadsetMute(isMuted: isMuted));

  @override
  Future<void> start({required bool usesPlay, required bool isMuted}) async {
    asked.add(usesPlay ? 'play' : 'call');
    muted.add(isMuted);
  }

  @override
  Future<void> stop() async => asked.add('stop');

  @override
  Future<void> tellMuted(bool isMuted) async => muted.add(isMuted);
}
