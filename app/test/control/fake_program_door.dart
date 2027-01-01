import 'dart:async';

import 'package:null9/control/program_door.dart';
import 'package:null9/control/request_desk.dart';

/// Reads lines as the real one does, without a connection.
class FakeProgramDoor implements ProgramDoor {
  final desk = RequestDesk();

  /// Whether the place for it is free.
  bool isFree = true;
  bool isOpen = false;
  int openings = 0;

  late Future<String> Function(ProgramRequest request) _onRequest;
  late void Function(String program) _onFlood;
  late void Function() _onGone;

  @override
  Future<bool> open({
    required Future<String> Function(ProgramRequest request) onRequest,
    required void Function(String program) onFlood,
    required void Function() onGone,
  }) async {
    openings++;
    _onRequest = onRequest;
    _onFlood = onFlood;
    _onGone = onGone;
    await null;
    return isOpen = isFree;
  }

  /// What a program gets that has [key].
  Future<String> ask(String key, String words) async {
    if (!isOpen) throw StateError('Nobody listens');
    final request = desk.read(
      'null9 1 ${bareKey(key)} $words',
      onFlood: _onFlood,
    );
    return request == null ? ProgramDoor.refused : await _onRequest(request);
  }

  void breakDown() {
    isOpen = false;
    _onGone();
  }

  @override
  void allow(Map<String, String> keys) => desk.keys = keys;
  @override
  void forgive(String program) => desk.forgive(program);
  @override
  Future<void> close() async => isOpen = false;
}
