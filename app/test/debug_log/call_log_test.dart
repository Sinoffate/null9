import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/debug_log/call_entries.dart';
import 'package:null9/debug_log/call_log.dart';
import 'package:null9/debug_log/debug_log.dart';

import '../fake_call_service.dart';

const secret = 'hunter2';

void main() {
  late FakeCallService calls;
  late CallLog watch;
  late List<String> lines;

  setUp(() {
    lines = [];
    calls = FakeCallService();
    final log = DebugLog()
      ..onAdd = (entry) => lines.add(
        entry
            .write(DateTime.utc(2027))
            .trim()
            .substring(25)
            .replaceAll(RegExp(r'after=\d+ms'), 'after=#ms'),
      );
    watch = CallLog(calls, log);
  });
  tearDown(() => watch.dispose());

  CallState inCall({
    CallPhase phase = CallPhase.inCall,
    bool isMuted = false,
    MicrophoneProblem? microphone,
    bool isSharing = false,
    FormatInUse? format,
    String? shareNotice,
  }) => CallState(
    phase: phase,
    isMuted: isMuted,
    microphoneProblem: microphone,
    notPrivate: null,
    code: secret,
    people: const [
      CallPerson(
        id: secret,
        name: secret,
        deviceKey: secret,
        isMe: true,
        isMuted: false,
        isEncrypted: true,
      ),
    ],
    shares: [
      if (isSharing)
        const CallShare(
          id: secret,
          name: secret,
          isMine: true,
          isEncrypted: true,
        ),
    ],
    shareEncoder: isSharing ? ShareEncoder.nvenc : null,
    shareFormat: format,
    shareNotice: shareNotice,
  );

  test('a share leaves when its format changes', () {
    calls.state.value = inCall();
    lines.clear();
    for (final now in [ShareFormat.av1, ShareFormat.h264]) {
      calls.state.value = inCall(
        isSharing: true,
        format: (
          now: now,
          wish: ShareFormat.av1,
          isForViewers: now == ShareFormat.h264,
        ),
      );
    }
    expect(lines, [
      'share on=yes encoder=nvenc format=av1 wanted=av1 sound=no',
      'share on=yes encoder=nvenc format=h264 wanted=av1 for_viewers=yes sound=no',
    ]);
  });

  test('a call leaves how it went, and nothing about who or what', () {
    calls.state.value = const CallState(phase: CallPhase.joining);
    calls.state.value = inCall();
    calls.state.value = inCall(microphone: MicrophoneProblem.missing);
    calls.state.value = inCall(isSharing: true);
    calls.state.value = inCall(shareNotice: secret);
    calls.state.value = inCall(phase: CallPhase.reconnecting);
    calls.state.value = const CallState(notice: secret);
    expect(lines, [
      'call phase=joining after=#ms people=0 private=no',
      'call phase=inCall after=#ms people=1 private=yes',
      'call encryption private=yes',
      'microphone works=no problem=missing',
      'microphone works=yes',
      'share on=yes encoder=nvenc sound=no',
      'share on=no ended_by_itself=yes',
      'call phase=reconnecting after=#ms people=1 private=yes',
      'call phase=idle after=#ms ended_by_itself=yes',
    ]);
    expect('$lines', isNot(contains(secret)));
  });

  test('muting leaves nothing', () {
    calls.state.value = inCall();
    lines.clear();
    calls.state.value = inCall(isMuted: true);
    calls.state.value = inCall();
    expect(lines, isEmpty);
  });

  test('says when the connection gets bad and good again, once', () {
    const bad = CallDetails(
      ping: Duration(milliseconds: 300),
      received: VoiceWay(lost: 0.014),
    );
    calls.connection.value = const CallDetails();
    calls.connection.value = bad;
    calls.connection.value = const CallDetails(
      ping: Duration(milliseconds: 310),
    );
    calls.connection.value = const CallDetails(
      ping: Duration(milliseconds: 20),
    );
    expect(lines, [
      'call quality problem=ping ping=300ms lost_received_percent=1',
      'call quality ping=20ms',
    ]);
  });

  test('a refused call says why, without the text of the error', () {
    final text = CallRefused(
      ConnectException(
        secret,
        reason: ConnectionErrorReason.NotAllowed,
        statusCode: 401,
      ),
    ).write(DateTime.utc(2027));
    expect(text, contains('reason=NotAllowed status=401'));
    expect(text, isNot(contains(secret)));
  });
}
