// ignore_for_file: implementation_imports
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart';
import 'package:null9/call/leavers.dart';

void main() {
  test('tells leaving from a lost connection', () {
    final leavers = Leavers();
    void say(ParticipantInfo_State state, [DisconnectReason? reason]) =>
        leavers.note(
          ParticipantInfo(
            identity: 'ben',
            state: state,
            disconnectReason: reason,
          ),
        );
    const lost = ParticipantInfo_State.DISCONNECTED;
    for (final reason in [
      null,
      DisconnectReason.CONNECTION_TIMEOUT,
      DisconnectReason.SIGNAL_CLOSE,
      DisconnectReason.DUPLICATE_IDENTITY,
    ]) {
      say(lost, reason);
      expect(leavers.gone, isEmpty, reason: '$reason');
    }
    say(lost, DisconnectReason.CLIENT_INITIATED);
    expect(leavers.gone, {'ben'});
    say(ParticipantInfo_State.ACTIVE);
    expect(leavers.gone, isEmpty);
    say(lost, DisconnectReason.PARTICIPANT_REMOVED);
    expect(leavers.gone, {'ben'});
  });
}
