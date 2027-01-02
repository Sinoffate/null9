import '../call/check_room.dart';
import 'findings.dart';

/// Each has a port of its own.
enum CallWay { udp, tcp }

/// A call of a moment in which nobody else is, to see whether a way is open. It has neither
/// sound nor a picture, and leaves the call alone that the person may be in.
abstract interface class TestCall {
  /// Never longer than some seconds. Ends early once [stopped] completes, and is gone when
  /// it answers.
  Future<CallResult> run(
    CheckPlace place,
    CallWay way, {
    required Future<void> stopped,
  });
}
