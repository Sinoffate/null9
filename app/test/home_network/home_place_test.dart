import 'package:flutter_test/flutter_test.dart';
import 'package:null9/home_network/home_place.dart';

void main() {
  test('reads what people type', () {
    for (final (typed, read) in [
      ('192.168.1.20', '192.168.1.20:443'),
      (' 10.0.0.5:8443 ', '10.0.0.5:8443'),
      ('172.31.0.1', '172.31.0.1:443'),
      ('169.254.3.4', '169.254.3.4:443'),
      ('100.101.102.103', '100.101.102.103:443'),
      ('fd00::20', '[fd00::20]:443'),
      ('[fd00::20]:8443', '[fd00::20]:8443'),
    ]) {
      expect('${HomePlace.parse(typed)}', read);
      expect(HomePlace.parse(read), HomePlace.parse(typed));
    }
    expect('${HomePlace.parse('10.0.0.5', port: '8443')}', '10.0.0.5:8443');
  });

  test('takes no address that leads out of the network', () {
    for (final typed in [
      '',
      '8.8.8.8',
      '172.32.0.1',
      '100.128.0.1',
      '127.0.0.1',
      '::1',
      '2001:db8::1',
      'voice.example.org',
      '192.168.1.20:0',
      '192.168.1.20:65536',
      '192.168.1.20:443/path',
    ]) {
      expect(
        () => HomePlace.parse(typed),
        throwsFormatException,
        reason: typed,
      );
    }
    for (final port in ['', '0', '65536', 'x']) {
      expect(
        () => HomePlace.parse('10.0.0.5', port: port),
        throwsFormatException,
      );
    }
  });

  test('keeps a place, and reads nothing from something else', () {
    final kept = (
      place: HomePlace.parse('192.168.1.20:18443'),
      certificateEnds: DateTime.utc(2027, 3, 12),
    );
    expect(readKeptPlace(writeKeptPlace(kept)), kept);
    for (final text in [null, '', '{}', '[]', '{"address":1,"port":2}']) {
      expect(readKeptPlace(text), isNull);
    }
  });
}
