import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/voice_messages/voice_draft.dart';
import 'package:voice_messages/voice_messages.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';
import '../voice_input/fake_recorder.dart';

void main() {
  late FakeCallService calls;
  late FakeRecorder recorder;

  VoiceDraft newDraft({int maxBytes = 25000000}) =>
      VoiceDraft(voiceFor(calls, recorder: recorder), maxBytes: maxBytes);

  setUp(() {
    calls = FakeCallService();
    recorder = FakeRecorder();
  });

  test('becomes a file that says how long it is', () async {
    final draft = newDraft();
    addTearDown(draft.dispose);
    await draft.start();
    expect(draft.phase, DraftPhase.recording);
    recorder.hear(const Duration(seconds: 65));
    expect(draft.length, const Duration(seconds: 65));
    expect(draft.levels.value.last, closeTo(8000 / 32768, 0.01));
    final file = (await draft.finish())!;
    expect(recorder.isRecording, isFalse);
    expect(draft.phase, DraftPhase.ready);
    expect(file.name, 'voice-message-1m05s.ogg');
    final bytes = [for (final part in await file.open().toList()) ...part];
    expect(bytes, hasLength(file.size));
    expect(draft.message!.length, const Duration(seconds: 65));
  });

  test('ends at ten minutes, and is kept', () async {
    final draft = newDraft();
    addTearDown(draft.dispose);
    await draft.start();
    recorder.hear(const Duration(minutes: 11));
    expect(recorder.isRecording, isFalse);
    expect(await draft.finish(), isNotNull);
    expect(draft.end, DraftEnd.longest);
    expect(draft.length, longestVoiceMessage);
  });

  test('ends before the server would refuse the file', () async {
    final draft = newDraft(maxBytes: 100000);
    addTearDown(draft.dispose);
    await draft.start();
    recorder.hear(const Duration(minutes: 1));
    final file = (await draft.finish())!;
    expect(draft.end, DraftEnd.largest);
    expect(file.size, lessThanOrEqualTo(100000));
  });

  test('a call ends it, and it is kept', () async {
    final draft = newDraft();
    addTearDown(draft.dispose);
    await draft.start();
    recorder.hear(const Duration(seconds: 3));
    calls.state.value = const CallState(phase: CallPhase.joining);
    expect(recorder.isRecording, isFalse);
    expect(await draft.finish(), isNotNull);
    expect(draft.end, DraftEnd.call);
  });

  test('says so too when the person joins the call', () async {
    final voice = voiceFor(calls, recorder: recorder);
    final draft = VoiceDraft(voice, maxBytes: 25000000);
    addTearDown(draft.dispose);
    await draft.start();
    recorder.hear(const Duration(seconds: 3));
    expect(calls.state.value.phase, CallPhase.idle);
    // It lets go of the microphone before the call knows of it.
    await voice.join(
      CallAccess.parse(
        server: 'ws://127.0.0.1:7880',
        token: 'a.b.c',
        testKey: 'a key for this test',
      ),
    );
    expect(await draft.finish(), isNotNull);
    expect(draft.end, DraftEnd.call);
  });

  test('says why nothing was recorded', () async {
    recorder.problem = const CallException('No microphone.');
    final draft = newDraft();
    addTearDown(draft.dispose);
    await draft.start();
    expect((draft.phase, draft.problem), (DraftPhase.failed, 'No microphone.'));
    expect(await draft.finish(), isNull);

    recorder.problem = null;
    final empty = newDraft();
    addTearDown(empty.dispose);
    await empty.start();
    expect(await empty.finish(), isNull);
    expect(empty.problem, 'Nothing was recorded.');
  });

  test('never opens the microphone once it was stopped', () async {
    final draft = newDraft();
    addTearDown(draft.dispose);
    final starting = draft.start();
    draft.stop();
    await starting;
    expect(recorder.starts, 0);
    expect(draft.phase, DraftPhase.failed);
  });

  test('throwing it away closes the microphone', () async {
    final draft = newDraft();
    await draft.start();
    recorder.hear(const Duration(seconds: 1));
    draft.dispose();
    expect(recorder.isRecording, isFalse);
    expect(await draft.finish(), isNull);
  });
}
