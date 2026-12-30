import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/media_gate.dart';
import 'package:null9/call/share_support.dart';

void main() {
  late MediaGate gate;
  setUp(() => gate = MediaGate());

  test('a track nobody has checked is closed', () {
    expect(gate.isOpen('a'), isFalse);
  });

  test('a track opens only once its encryption is confirmed', () {
    gate.add('a');
    expect(gate.isOpen('a'), isFalse);
    gate.confirm('a');
    expect(gate.isOpen('a'), isTrue);
  });

  test('confirming a track that was never added does not open it', () {
    gate.confirm('a');
    expect(gate.isOpen('a'), isFalse);
  });

  test('confirming one track leaves the others closed', () {
    gate
      ..add('a')
      ..add('b')
      ..confirm('a');
    expect(gate.isOpen('b'), isFalse);
  });

  test('a failed track closes and a later confirmation cannot reopen it', () {
    gate
      ..add('a')
      ..confirm('a')
      ..fail('a')
      ..confirm('a');
    expect(gate.isOpen('a'), isFalse);
  });

  test('a paused track closes until it is confirmed again', () {
    gate
      ..add('a')
      ..confirm('a')
      ..pause('a');
    expect(gate.isOpen('a'), isFalse);
    gate.confirm('a');
    expect(gate.isOpen('a'), isTrue);
  });

  test('pausing a failed track does not let it reopen', () {
    gate
      ..add('a')
      ..fail('a')
      ..pause('a')
      ..confirm('a');
    expect(gate.isOpen('a'), isFalse);
  });

  test('a track that is sent again must be confirmed again', () {
    gate
      ..add('a')
      ..confirm('a')
      ..add('a');
    expect(gate.isOpen('a'), isFalse);
  });

  test('a removed track is closed', () {
    gate
      ..add('a')
      ..confirm('a')
      ..remove('a');
    expect(gate.isOpen('a'), isFalse);
  });

  test('everything closes when the connection is rebuilt', () {
    gate
      ..add('a')
      ..confirm('a')
      ..clear();
    expect(gate.isOpen('a'), isFalse);
  });

  test('only codecs that the kit encrypts are allowed', () {
    for (final codec in ['audio/opus', 'video/VP8', 'video/H264']) {
      expect(isAllowedCodec(codec, played: {}), isTrue, reason: codec);
    }
    for (final codec in ['video/AV1', 'video/VP9', 'video/H265', '', 'opus']) {
      expect(isAllowedCodec(codec, played: {}), isFalse, reason: codec);
    }
    const played = {ShareFormat.av1};
    for (final codec in ['video/AV1', 'video/av1', 'video/VP8']) {
      expect(isAllowedCodec(codec, played: played), isTrue, reason: codec);
    }
    for (final codec in ['video/VP9', 'video/H265', 'audio/av1']) {
      expect(isAllowedCodec(codec, played: played), isFalse, reason: codec);
    }
  });
}
