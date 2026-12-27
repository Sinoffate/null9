import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/voice_sound.dart';

void main() {
  test('takes only what works, whatever the server says', () {
    VoiceSound read(Object mode, int kbps) =>
        VoiceSound.fromJson({'mode': mode, 'kbps': kbps});
    expect(
      read('music', 128),
      const VoiceSound(mode: SoundMode.music, kbps: 128),
    );
    expect(read('pcmu', 96), const VoiceSound());
    expect(read('voice', 1).kbps, 32);
    expect(read('voice', 1 << 40).kbps, 256);
  });
}
