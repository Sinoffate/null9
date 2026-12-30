import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/voice_messages/voice_file.dart';
import 'package:voice_messages/voice_messages.dart';

Duration? _claimed(String name, {int size = 1000}) =>
    claimedLength(SharedFile(id: 'f', name: name, size: size));

void main() {
  test('takes only names that Null9 gives', () {
    expect(
      _claimed('voice-message-1m05s.ogg'),
      const Duration(minutes: 1, seconds: 5),
    );
    expect(_claimed('voice-message-10m00s.ogg'), longestVoiceMessage);
    for (final name in [
      'voice-message-10m01s.ogg',
      'voice-message-1m60s.ogg',
      'voice-message-1m5s.ogg',
      'voice-message.ogg',
      'my voice-message-1m05s.ogg',
      'voice-message-1m05s.ogg.exe',
      'voice-message-1m05s.ogg\n',
    ]) {
      expect(_claimed(name), isNull, reason: name);
    }
    expect(
      _claimed('voice-message-1m05s.ogg', size: largestVoiceMessage + 1),
      isNull,
    );
  });

  test('says a length as a clock and in words', () {
    expect(clock(const Duration(seconds: 65)), '1:05');
    expect(lengthInWords(const Duration(seconds: 42)), '42 seconds');
    expect(lengthInWords(const Duration(seconds: 61)), '1 minute 1 second');
    expect(lengthInWords(const Duration(minutes: 2)), '2 minutes');
    expect(lengthInWords(Duration.zero), '0 seconds');
  });
}
