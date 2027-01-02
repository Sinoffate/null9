import 'package:flutter_test/flutter_test.dart';
import 'package:null9/seasons/season.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/state/shared_settings.dart';

import '../fake_settings_store.dart';

void main() {
  late Settings settings;
  setUp(
    () => settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true,
  );

  void choose(Season season, String from, String to) => settings
    ..setSeason(season, isOn: true)
    ..setFirstDayOf(season, YearDay.read(from)!)
    ..setLastDayOf(season, YearDay.read(to)!);
  Season? on(String day) => settings.seasonOn(YearDay.read(day)!);

  test('reads only days that there are', () {
    expect(YearDay.read('12-31')!.words, '31 December');
    expect(YearDay.read('02-29')!.words, '29 February');
    for (final wrong in [null, '', '02-30', '13-01', '00-10', '1-1', '01-00']) {
      expect(YearDay.read(wrong), isNull, reason: '$wrong');
    }
    for (var place = 0; place < YearDay.inYear; place++) {
      expect(YearDay.at(place).place, place);
    }
  });

  test('everything is off at first, and needs both days', () {
    expect(settings.hasAnySeason, isFalse);
    settings.setSeason(Season.snow, isOn: true);
    expect(on('01-10'), isNull);
    settings.setFirstDayOf(Season.snow, YearDay.read('01-01')!);
    expect(on('01-10'), isNull);
    settings.setLastDayOf(Season.snow, YearDay.read('01-31')!);
    expect(on('01-10'), Season.snow);
    settings.setSeason(Season.snow, isOn: false);
    expect(on('01-10'), isNull);
    expect(settings.lastDayOf(Season.snow)!.code, '01-31');
  });

  test('has both ends, also over the end of a year', () {
    choose(Season.snow, '12-01', '02-28');
    for (final day in ['12-01', '12-31', '01-01', '02-28']) {
      expect(on(day), Season.snow, reason: day);
    }
    for (final day in ['11-30', '02-29', '07-01']) {
      expect(on(day), isNull, reason: day);
    }
    choose(Season.petals, '04-03', '04-03');
    expect(on('04-03'), Season.petals);
    expect(on('04-04'), isNull);
  });

  test('of two on a day, the one with fewer days shows', () {
    choose(Season.snow, '12-01', '02-28');
    expect(settings.seasonOverlaps, isEmpty);
    choose(Season.fireworks, '12-31', '01-01');
    expect(on('12-30'), Season.snow);
    expect(on('12-31'), Season.fireworks);
    expect(on('01-01'), Season.fireworks);
    expect(settings.seasonOverlaps, [
      'On 31 December and 1 January you see the fireworks.',
    ]);
    choose(Season.fireworks, '02-27', '03-20');
    expect(settings.seasonOverlaps, [
      'On 27 February and 28 February you see the fireworks.',
    ]);
    choose(Season.fireworks, '12-25', '01-06');
    expect(settings.seasonOverlaps, [
      'From 25 December to 6 January you see the fireworks.',
    ]);
  });

  test('is only for people who try what comes later', () {
    choose(Season.snow, '01-01', '12-31');
    settings.triesLater = false;
    expect(settings.hasAnySeason, isFalse);
    expect(on('01-10'), isNull);
  });

  test('stays on this device', () {
    choose(Season.snow, '01-01', '12-31');
    expect(SharedSettings(settings).read({}), isEmpty);
  });
}
