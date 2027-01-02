import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cover.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/pause_card/card_design.dart';
import 'package:null9/pause_card/pause_card.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';

const _share = CallShare(id: 'x', name: 'Ana', isMine: true, isEncrypted: true);

Future<Uint8List> _png(int width, int height, Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// The color of a pixel of [picture].
Color _at(CoverPicture picture, int x, int y) {
  final i = (y * picture.width + x) * 4;
  final [red, green, blue, alpha] = picture.pixels.sublist(i, i + 4);
  return Color.fromARGB(alpha, red, green, blue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeCallService calls;
  late FakeSettingsStore store;
  late Settings settings;
  late PauseCard card;

  setUp(() {
    calls = FakeCallService();
    store = FakeSettingsStore();
    settings = Settings(store);
    card = PauseCard(calls);
  });

  void share() => calls.state.value = const CallState(
    phase: CallPhase.inCall,
    shares: [_share],
  );

  test('covers at once with the color, and then with the words', () async {
    share();
    final covered = card.cover(settings);
    expect(calls.cards.single!.picture, isNull);
    expect(calls.cards.single!.keepsSound, isFalse);
    await covered;
    expect(calls.cards, hasLength(2));
    final picture = calls.cards.last!.picture!;
    expect((picture.width, picture.height), (1920, 1080));
    final color = CardDesign.of(settings).color;
    expect(_at(picture, 0, 0), color);
    final hasWords = [
      for (var y = 0; y < picture.height; y += 20) _at(picture, 960, y),
    ].any((one) => one != color);
    expect(hasWords, isTrue);
  });

  test('covers once if the card is drawn already', () async {
    share();
    await card.getReady(settings);
    expect(calls.cards, isEmpty);
    await card.cover(settings);
    expect(calls.cards.single!.picture, isNotNull);
    // But not with the card from before a change.
    card.uncover();
    CardDesign.setWords(settings, 'Lunch');
    await card.cover(settings);
    expect(calls.cards, hasLength(4));
  });

  test('takes the card away, also while it is still being drawn', () async {
    share();
    final covered = card.cover(settings);
    card.uncover();
    await covered;
    expect(calls.cards.last, isNull);
    expect(calls.state.value.covering, Covering.off);
  });

  test('does nothing without a share, or for a stream from OBS', () async {
    await card.cover(settings);
    expect(card.canCover, isFalse);
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [_share],
      isStreaming: true,
    );
    await card.cover(settings);
    expect(card.canCover, isFalse);
    expect(calls.cards, isEmpty);
  });

  test('covers a stream', () async {
    void show(StreamPhase phase) => calls.streaming.state.value = StreamState(
      phase: phase,
      channelId: 'here',
    );
    show(StreamPhase.starting);
    expect(card.canCover, isFalse);
    show(StreamPhase.live);
    await card.cover(settings);
    expect(calls.streaming.cards.last!.picture, isNotNull);
    expect(calls.cards, isEmpty);
    expect(card.covering, Covering.coming);
    card.uncover();
    expect(card.covering, Covering.off);
  });

  test('a card without words needs no picture', () async {
    share();
    CardDesign.setWords(settings, '');
    CardDesign.setColor(settings, const Color(0xFF102030));
    CardDesign.setKeepingSound(settings, keeps: true);
    await card.cover(settings);
    final cover = calls.cards.single!;
    expect(cover.picture, isNull);
    expect(
      (cover.color.red, cover.color.green, cover.color.blue),
      (0x10, 0x20, 0x30),
    );
    expect(cover.keepsSound, isTrue);
  });

  test('shows all of a picture of their own, on the color', () async {
    share();
    CardDesign.setColor(settings, const Color(0xFF102030));
    final file = await _png(300, 300, const Color(0xFF00FF00));
    await CardDesign.setPicture(settings, file);
    // It is there after a restart too.
    final again = Settings(
      FakeSettingsStore(jsonEncode(_kept(settings)))
        ..pictures.addAll(store.pictures),
    );
    await again.load();
    await card.cover(again);
    final picture = calls.cards.last!.picture!;
    expect(_at(picture, 0, 540), const Color(0xFF102030));
    expect(_at(picture, 960, 540), const Color(0xFF00FF00));
    expect(_at(picture, 960, 0), const Color(0xFF00FF00));
  });

  test('falls back to the words if the picture is gone', () async {
    share();
    await CardDesign.setPicture(
      settings,
      await _png(10, 10, const Color(0xFF00FF00)),
    );
    store.pictures.clear();
    await card.cover(settings);
    final picture = calls.cards.last!.picture!;
    expect(_at(picture, 0, 0), CardDesign.of(settings).color);
  });

  test('refuses what is no picture', () async {
    await expectLater(
      CardDesign.setPicture(settings, Uint8List.fromList([1, 2, 3])),
      throwsA(isA<CardPictureProblem>()),
    );
    expect(CardDesign.of(settings).picture, isNull);
  });
}

Map<String, Object?> _kept(Settings settings) => {
  'choices': {
    for (final name in settings.choicesWith('pause.'))
      name: settings.choice<Object>(name),
  },
};
