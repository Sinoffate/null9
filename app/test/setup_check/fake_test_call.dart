import 'dart:async';

import 'package:null9/call/check_room.dart';
import 'package:null9/setup_check/findings.dart';
import 'package:null9/setup_check/test_call.dart';

class FakeTestCall implements TestCall {
  final results = {
    CallWay.udp: CallResult.through,
    CallWay.tcp: CallResult.through,
  };
  final ways = <CallWay>[];

  /// Set it to hold a call until it completes, or until the check stops.
  Completer<void>? hold;

  @override
  Future<CallResult> run(
    CheckPlace place,
    CallWay way, {
    required Future<void> stopped,
  }) async {
    ways.add(way);
    if (hold case final hold?) await Future.any([hold.future, stopped]);
    return results[way]!;
  }
}
