/// Measures what the shares of others cost one app. The README says how to run it. It runs
/// twice at the same time: once as the people who share, once as the one who watches.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/voice_input/voice_settings.dart';

import 'load_numbers.dart';
import 'test_server.dart';
import 'watch_person.dart';

/// How many shares there are in each part of the measurement.
const _steps = [0, 4, 15];

/// So many people on one machine keep the processor busy.
const _patience = Duration(seconds: 90);

Future<WatchPerson> _join(TestCall call, {bool isSilent = false}) async {
  final one = await WatchPerson.start(
    await call.person(),
    // The pieces of sound from fifteen microphones that wait for a voice would take all of
    // the time of their one program.
    settings: isSilent
        ? const VoiceSettings(
            mode: VoiceMode.pushToTalk,
            noise: NoiseSuppression.off,
            microphoneAlerts: false,
          )
        : const VoiceSettings(threshold: 0),
  );
  await one.join(call.channel);
  await until(
    'they are in the call',
    () => one.service.state.value.isPrivate,
    one.describe,
    _patience,
  );
  return one;
}

Future<void> _send() async {
  final call = await TestCall.create();
  _write('call', call);
  final people = <WatchPerson>[];
  for (var i = 0; i < _steps.last; i++) {
    final one = await _join(call, isSilent: i > 0);
    if (i > 0) await one.service.setDeafened(true);
    people.add(one);
  }
  // Someone talks the whole time, so that it shows whether their sound arrives well.
  await people.first.service.setMuted(false);
  // All share before anyone watches: it takes much longer once the processor is busy.
  for (final one in people) {
    await one.share(maxKbps: 1200);
  }
  _write('on', [for (final one in people) one.id]);
  await wait('seen');
  exit(0);
}

/// Writes it in one go, because others wait for the file.
void _write(String name, Object what) {
  file('$name.part').writeAsStringSync(jsonEncode(what));
  file('$name.part').renameSync(file(name).path);
}

Future<Object?> _read(String name) async {
  await wait(name);
  return jsonDecode(file(name).readAsStringSync());
}

Future<TestCall> _call() async =>
    TestCall.from(await _read('call') as Map<String, Object?>);

/// Which pictures are on the screen: each in a tile, in a window that can be too small.
final _height = ValueNotifier<double>(720);

Widget _tiles(Watching watching) => Directionality(
  textDirection: TextDirection.ltr,
  child: ListenableBuilder(
    listenable: Listenable.merge([watching.state, _height]),
    builder: (context, _) {
      final shares = watching.state.value.watched;
      final width =
          MediaQuery.sizeOf(context).width / (shares.length > 4 ? 4 : 2);
      return Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: _height.value,
          child: _height.value == 0
              ? null
              : SingleChildScrollView(
                  child: Wrap(
                    children: [
                      for (final share in shares)
                        SizedBox(
                          key: ValueKey(share.id),
                          width: width,
                          height: width * 9 / 16,
                          child: watching.pictureOf(share),
                        ),
                    ],
                  ),
                ),
        ),
      );
    },
  ),
);

Future<void> _watch() async {
  final call = await _call();
  final who = await _join(call);
  final watching = who.watching;
  runApp(_tiles(watching));
  final sharers = (await _read('on') as List).cast<String>();
  var open = 0;
  for (final step in _steps) {
    for (final id in sharers.sublist(open, step)) {
      await until(
        'there is something to watch',
        () =>
            who.session.callers(call.channel)[id]?.watchGroups.isNotEmpty ??
            false,
        who.describe,
        _patience,
      );
      watching.watch(call.channel, id);
    }
    await until(
      'all are shown',
      () =>
          watching.state.value.watched.where((one) => one.hasPicture).length ==
          step,
      who.describe,
      _patience,
    );
    open = step;
    await measure(who, '$step shares of others');
    if (step == _steps.last) {
      _height.value = 150;
      await measure(who, '$step shares, one row on the screen');
      _height.value = 0;
      await measure(who, '$step shares, none on the screen');
    }
  }
  file('seen').createSync();
  exit(0);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await (Platform.environment['NULL9_LOAD_SENDS'] != null
        ? _send()
        : _watch());
  } on Object catch (error, trace) {
    stderr.writeln('$error\n$trace');
    exit(1);
  }
}
