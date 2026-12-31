import 'dart:async';

import 'package:null9/notifications/system_notices.dart';

class FakeNotices implements SystemNotices {
  final visible = <int, Notice>{};
  late void Function(int id) click;

  /// Presses a button of a notice.
  late void Function(int id, String action) press;
  bool broken = false;
  Completer<void>? slow;

  @override
  Future<void> start({
    required void Function(int id) onOpened,
    required void Function(int id, String action) onAction,
  }) async {
    click = onOpened;
    press = onAction;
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
