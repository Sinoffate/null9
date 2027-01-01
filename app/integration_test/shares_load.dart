/// Measures what the shares of others cost one app. The README says how to run it. It runs
/// twice at the same time: once as the people who share, once as the one who watches.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:null9/call/watching.dart';

import 'load_numbers.dart';
import 'test_server.dart';
import 'watch_person.dart';

/// How many shares there are in each part of the measurement.
const _steps = [0, 4, 15];

Future<WatchPerson> _join(TestCall call) async {
  final one = await WatchPerson.start(await call.person());
  await one.join(call.channel);
  await until('they are in the call', () => one.service.state.value.isPrivate);
  return one;
}

Future<void> _send() async {
  final call = await TestCall.create();
  file('call.part').writeAsStringSync(jsonEncode(call));
  file('call.part').renameSync(file('call').path);
  final people = <WatchPerson>[];
  for (var i = 0; i < _steps.last; i++) {
    people.add(await _join(call));
  }
  // Someone talks the whole time, so that it shows whether their sound arrives well.
  await people.first.service.setMuted(false);
  var sharing = 0;
  for (final step in _steps) {
    while (sharing < step) {
      await people[sharing++].share(maxKbps: 1200);
    }
    file('on$step')
      ..writeAsStringSync(
        jsonEncode([for (final one in people.take(step)) one.id]),
      )
      ..createSync();
    await wait('seen$step');
  }
  exit(0);
}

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
  await wait('call');
  final call = TestCall.from(
    jsonDecode(file('call').readAsStringSync()) as Map<String, Object?>,
  );
  final who = await _join(call);
  final watching = who.watching;
  runApp(_tiles(watching));
  final open = <String>{};
  for (final step in _steps) {
    await wait('on$step');
    await Future<void>.delayed(const Duration(seconds: 1));
    final sharers = jsonDecode(file('on$step').readAsStringSync()) as List;
    for (final id in sharers.cast<String>().where(open.add)) {
      await until(
        'there is something to watch',
        () =>
            who.session.callers(call.channel)[id]?.watchGroups.isNotEmpty ??
            false,
      );
      watching.watch(call.channel, id);
    }
    await until(
      'all are shown',
      () =>
          watching.state.value.watched.where((one) => one.hasPicture).length ==
          step,
      who.describe,
    );
    await measure(who, '$step shares of others');
    if (step == _steps.last) {
      _height.value = 150;
      await measure(who, '$step shares, one row on the screen');
      _height.value = 0;
      await measure(who, '$step shares, none on the screen');
    }
    file('seen$step').createSync();
  }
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
