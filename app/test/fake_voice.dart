import 'package:global_keys/global_keys.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import 'voice_input/fake_microphone.dart';
import 'voice_input/fake_recorder.dart';

/// Microphone choices that are not kept, for [calls].
VoiceInput voiceFor(
  CallService calls, {
  HoldWatcher? watcher,
  MicrophoneTest? test,
  MessageRecorder? recorder,
  VoiceSettings settings = const VoiceSettings(),
  void Function(VoiceSettings settings)? save,
}) => VoiceInput(
  calls: calls,
  watcher: watcher,
  test: test ?? FakeTest(),
  recorder: recorder ?? FakeRecorder(),
  save: (settings) async => save?.call(settings),
  settings: settings,
);
