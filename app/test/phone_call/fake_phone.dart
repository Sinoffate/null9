import 'package:null9/phone_call/phone_system.dart';

/// Stands in for the phone that Null9 runs on.
class FakePhone implements PhoneSystem {
  /// In order: "start" or "stop".
  final asked = <String>[];

  void Function(bool isBusy)? _listener;

  @override
  set onBusy(void Function(bool isBusy)? listener) => _listener = listener;

  void ring() => _listener?.call(true);
  void hangUp() => _listener?.call(false);

  @override
  Future<void> start() async => asked.add('start');

  @override
  Future<void> stop() async => asked.add('stop');
}
