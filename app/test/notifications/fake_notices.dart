import 'dart:async';

import 'package:null9/notifications/system_notices.dart';

class FakeNotices implements SystemNotices {
  final visible = <int, Notice>{};
  late void Function(int id) click;
  bool broken = false;
  Completer<void>? slow;

  late void Function(int id, String key) press;

  @override
  Future<void> start({
    required void Function(int id) onOpened,
    required void Function(int id, String key) onButton,
  }) async {
    click = onOpened;
    press = onButton;
  }

  @override
  Future<void> show(Notice notice) async {
    if (broken) throw StateError('no notification service');
    await slow?.future;
    visible[notice.id] = notice;
  }

  @override
  Future<void> clear(int id) async => visible.remove(id);

  @override
  Future<void> clearAll() async => visible.clear();
}
