import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/setup_check/findings.dart';
import 'package:null9/setup_check/setup_check.dart';
import 'package:null9/setup_check/test_call.dart';

import '../fake_null9_api.dart';
import 'fake_test_call.dart';

void main() {
  late FakeNull9Api api;
  late FakeTestCall call;
  late List<String> asked;
  var isPhone = false;
  setUp(() {
    api = FakeNull9Api()..setupUpload = [2000000, 3000000];
    call = FakeTestCall();
    asked = [];
    isPhone = false;
  });

  SetupCheck make() {
    final check = SetupCheck(
      api: api,
      host: 'voice.example.org',
      testCall: call,
      askOwnAddress: (host, {required stopped}) async {
        asked.add(host);
        return true;
      },
      isLive: () => true,
      isPhone: isPhone,
    );
    addTearDown(check.dispose);
    return check;
  }

  test('tries every way, one after the other, and closes the room', () async {
    final check = make();
    final seen = <SetupPart>[];
    check.addListener(() {
      if (check.part case final part? when !seen.contains(part)) seen.add(part);
    });
    await check.start();
    expect(check.step, SetupStep.done);
    expect(seen, [
      for (final part in SetupPart.values)
        // It is known together with the certificate.
        if (part != SetupPart.live) part,
    ]);
    expect(call.ways, [CallWay.udp, CallWay.tcp]);
    expect(asked, ['calls.example.org']);
    final findings = check.findings;
    expect(findings.done, 7);
    expect(findings.uploadMbps, isNotNull);
    expect(api.log, [
      'look at the setup',
      'start a setup check',
      'look at the front',
      'receive the upload',
      'end the setup check',
    ]);
  });

  test('asks first when people are in calls', () async {
    api.setup = (origin: Origin.outside, inCalls: 3);
    final check = make();
    await check.start();
    expect((check.step, check.inCalls), (SetupStep.asking, 3));
    expect(api.log, ['look at the setup']);
    await check.goOn(withUpload: false);
    expect(check.step, SetupStep.done);
    expect(check.findings.leavesOutUpload, isTrue);
    expect(api.log, isNot(contains('receive the upload')));
  });

  test('tries less in the same house, and leaves the upload out', () async {
    api.setup = (origin: Origin.sameHouse, inCalls: 3);
    call.results[CallWay.udp] = CallResult.blocked;
    final check = make();
    await check.start();
    // Nobody is asked, because nothing is measured.
    expect(check.step, SetupStep.done);
    expect(check.findings.voice, CallResult.through);
    expect(check.findings.done, 5);
    expect(asked, isEmpty);
    expect(api.log, isNot(contains('receive the upload')));
  });

  test('a phone in the same house turns off Wi-Fi first', () async {
    api.setup = (origin: Origin.sameHouse, inCalls: 0);
    isPhone = true;
    final check = make();
    await check.start();
    expect(check.step, SetupStep.atHome);
    expect(api.log, ['look at the setup']);
    await check.start(evenAtHome: true);
    expect(check.step, SetupStep.done);
  });

  test('stops at once when someone else is in the room', () async {
    call.results[CallWay.udp] = CallResult.notPrivate;
    final check = make();
    await check.start();
    expect(check.step, SetupStep.notPrivate);
    expect(call.ways, [CallWay.udp]);
    expect(api.log, isNot(contains('receive the upload')));
    expect(api.log.last, 'end the setup check');
  });

  test('keeps what is done when the person stops it', () async {
    call.hold = Completer();
    final check = make();
    final run = check.start();
    await pumpEventQueue();
    expect(check.part, SetupPart.voice);
    check.stop();
    expect(check.step, SetupStep.stopped);
    await run;
    expect(check.step, SetupStep.stopped);
    expect(check.findings.done, 3);
    expect(api.log.last, 'end the setup check');
    // It can begin again.
    call.hold = null;
    await check.start();
    expect(check.step, SetupStep.done);
  });

  test('leaving the page stops it', () async {
    call.hold = Completer();
    final check = SetupCheck(
      api: api,
      host: 'voice.example.org',
      testCall: call,
      askOwnAddress: (_, {required stopped}) => stopped.then((_) => false),
      isLive: () => true,
      isPhone: false,
    );
    final run = check.start();
    await pumpEventQueue();
    check.dispose();
    await run;
    expect(call.ways, [CallWay.udp]);
    expect(api.log.last, 'end the setup check');
  });

  test('checks the rest when the part for calls does not answer', () async {
    api.setupPlace = null;
    final check = make();
    await check.start();
    expect(check.step, SetupStep.done);
    expect(call.ways, isEmpty);
    expect(asked, ['voice.example.org']);
    expect(check.findings.voice, CallResult.noAnswer);
    expect(check.findings.findsOwnAddress, isTrue);
  });

  test('says when the server is too old, busy or away', () async {
    api.setup = null;
    final old = make();
    await old.start();
    expect(old.step, SetupStep.tooOld);

    api
      ..setup = (origin: Origin.outside, inCalls: 0)
      ..failure = const ApiException(
        ApiProblem.tooFast,
        'Too many.',
        waitSeconds: 90,
      );
    final soon = make();
    await soon.start();
    expect(soon.step, SetupStep.tooSoon);
    expect(soon.wait, const Duration(seconds: 90));

    api.failure = ApiException.offline;
    final away = make();
    await away.start();
    expect(away.step, SetupStep.unfinished);
    expect(away.findings.done, 0);
  });
}
