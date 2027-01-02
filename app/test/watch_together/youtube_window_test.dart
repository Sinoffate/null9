import 'package:flutter_test/flutter_test.dart';
import 'package:null9/watch_together/youtube_window.dart';

void main() {
  test('only links to YouTube open', () {
    for (final good in [
      'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      'https://youtu.be/dQw4w9WgXcQ',
    ]) {
      expect(YoutubeWindow.readLink(good), Uri.parse(good));
    }
    for (final wrong in [
      null,
      7,
      'http://www.youtube.com/',
      'https://www.youtube.com.example.org/',
      'https://ann@www.youtube.com/',
      'https://www.youtube.com:8443/',
      'file:///etc/passwd',
      'https://www.youtube.com/${'a' * 2000}',
    ]) {
      expect(YoutubeWindow.readLink(wrong), null, reason: '$wrong');
    }
  });
}
