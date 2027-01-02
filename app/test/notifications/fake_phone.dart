import 'package:null9/notifications/phone.dart';

class FakePhone implements Phone {
  late Future<void> Function({required bool isNewNetwork}) wake;
  late void Function() stop;
  late void Function() stopListening;
  bool isHeld = false;
  bool refuses = false;
  int releases = 0;
  int questions = 0;
  bool? hidesWhenLocked;
  Duration? wakesIn;
  Duration? offTime;
  List<Duration> awake = [];
  PhoneState allows = const PhoneState(mayNotify: true, mayUseBattery: true);

  @override
  void listen({
    required Future<void> Function({required bool isNewNetwork}) onWake,
    required void Function() onStopped,
    required void Function() onStopListening,
  }) {
    wake = onWake;
    stop = onStopped;
    stopListening = onStopListening;
  }

  @override
  Future<bool> hold() async => isHeld = !refuses;

  @override
  Future<void> release() async {
    releases++;
    isHeld = false;
  }

  @override
  Future<PhoneState> state() async => allows;

  @override
  Future<void> askToNotify() async => questions++;

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<void> openBatterySettings() async {}

  @override
  Future<void> stayAwake(Duration time) async => awake.add(time);

  @override
  Future<void> wakeIn(Duration? time) async => wakesIn = time;

  @override
  Future<void> hideWhenLocked(bool hide) async => hidesWhenLocked = hide;

  @override
  Future<Duration?> screenOffTime() async => offTime;
}
