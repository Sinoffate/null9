import 'package:flutter_test/flutter_test.dart';
import 'package:null9/stream_log/stream_summary.dart';
import 'package:null9/stream_log/summary_words.dart';

void main() {
  test('says how long something took', () {
    expect(
      [
        for (final seconds in [0, 1, 40, 59, 60, 89, 90, 3569, 3570, 5400])
          lengthInWords(Duration(seconds: seconds)),
      ],
      [
        '0 seconds',
        '1 second',
        '40 seconds',
        '59 seconds',
        '1 minute',
        '1 minute',
        '2 minutes',
        '59 minutes',
        '1 hour',
        '1 hour 30 minutes',
      ],
    );
  });

  String smooth(int sent, int rough) => smoothInWords(
    PictureSummary(
      sent: Duration(seconds: sent),
      rough: Duration(seconds: rough),
      times: const [],
    ),
  );

  test('says how much of it was smooth', () {
    expect(smooth(3600, 120), 'Smooth for 58 of 60 minutes');
    expect(smooth(3600, 0), 'Smooth all the time');
    expect(smooth(600, 600), 'Not smooth at any time');
    // A little trouble is never rounded away, and neither is a little that went well.
    expect(smooth(3600, 12), 'Smooth for 59 of 60 minutes');
    expect(smooth(600, 590), 'Smooth for 1 of 10 minutes');
    expect(smooth(100, 20), 'Smooth for 80 of 100 seconds');
  });

  test('says when and why it was not', () {
    String say(PictureTrouble trouble) => roughTimeInWords(
      RoughTime(
        trouble: trouble,
        from: DateTime(2027, 1, 1, 21, 14),
        length: const Duration(minutes: 2),
      ),
      timeOf: (time) => '${time.hour}:${time.minute}',
      device: 'computer',
    );
    expect(
      [for (final trouble in PictureTrouble.values) say(trouble)],
      [
        'From 21:14, your stream was gone for 2 minutes.',
        'From 21:14, parts of the picture got lost on the way for 2 minutes.',
        'From 21:14, your connection was too slow for 2 minutes.',
        'From 21:14, your computer was too slow for 2 minutes.',
      ],
    );
  });

  test('says what helps, each thing once', () {
    expect(whatHelps(const {}, isPhone: false), isEmpty);
    expect(whatHelps({...PictureTrouble.values}, isPhone: false), [
      'A cable instead of Wi-Fi helps most. So does a lower resolution when you '
          'start a stream.',
      'A lower resolution or fewer frames per second help, and so does closing '
          'other programs.',
    ]);
    expect(whatHelps({PictureTrouble.loss}, isPhone: true), [
      'Being closer to your Wi-Fi helps.',
    ]);
  });
}
