import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/network_changes.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/guests/guest_visit.dart';
import 'package:null9/guests/models.dart';

import '../fake_networks.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import 'fake_guest_api.dart';

const _me = FakeGuestApi.guestId;

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late FakeSecretStore store;
  late GuestVisit visit;
  late FakeAsync time;
  late DateTime begin;
  final contacted = <ServerAddress>[];
  final madeRoom = <String>[];

  final link = GuestLink.read(
    'https://voice.example.org/guest#AAAAAAAAAAAAAAAAAAAAAA',
  )!;

  late VisitTools tools;
  late FakeNetworks networks;

  /// Runs [body] in time that only passes when it says so.
  void run(String what, void Function() body) => test(what, () {
    FakeAsync().run((async) {
      time = async;
      begin = DateTime(2026, 12, 30, 19, 20);
      contacted.clear();
      madeRoom.clear();
      api = FakeNull9Api()..guests.expiresAt = DateTime(2026, 12, 30, 23, 20);
      live = FakeLive();
      calls = FakeCallService();
      store = FakeSecretStore();
      tools = VisitTools(
        makeApi: (address) {
          contacted.add(address);
          return api;
        },
        connect: (_, token) {
          expect(token, 'guest-token');
          return live.connect();
        },
        voice: voiceFor(calls),
        store: store,
        makeRoom: () async => madeRoom.add('room'),
        networks: networks = FakeNetworks(),
        now: () => begin.add(async.elapsed),
      );
      visit = GuestVisit(link, tools);
      body();
      visit.dispose();
      async.elapse(const Duration(minutes: 1));
    });
  });

  void settle() => time.elapse(Duration.zero);

  void people(Json all, {bool maySpeak = true}) {
    live.push({'type': 'people', 'may_speak': maySpeak, 'people': all});
    settle();
  }

  const ann = {'display_name': 'Ann', 'picture': null, 'is_guest': false};
  const me = {'display_name': 'Lou', 'is_guest': true, 'guest_of': 'ann'};

  void ready() {
    live.push({
      'type': 'ready',
      'channel_id': 'workshop',
      'user_id': _me,
      'session_id': FakeGuestApi.sessionId,
      'expires_at': '2026-12-30T22:20:00Z',
    });
    settle();
  }

  void enter() {
    unawaited(visit.goOn());
    settle();
    unawaited(visit.join('Lou'));
    settle();
    ready();
    people({'ann': ann, _me: me});
  }

  run('contacts nobody before the person says so', () {
    time.elapse(const Duration(minutes: 1));
    expect(visit.step, VisitStep.asking);
    expect(contacted, isEmpty);
    expect(api.log, isEmpty);
    unawaited(visit.goOn());
    settle();
    expect(contacted.single, link.address);
    expect(api.log, ['look AAAAAAAAAAAAAAAAAAAAAA']);
    expect(visit.step, VisitStep.offered);
    expect(visit.offer!.host.youngestAge, 16);
  });

  run('sees when someone starts to record, and when someone is there', () {
    api.guests.isSomeoneThere = false;
    unawaited(visit.goOn());
    settle();
    expect(visit.problem, VisitProblem.nobodyThere);
    api.guests
      ..isSomeoneThere = true
      ..isRecorded = true;
    time.elapse(const Duration(seconds: 5));
    expect(visit.problem, isNull);
    expect(visit.offer!.isRecorded, isTrue);
  });

  run('says why a pass is no good', () {
    for (final (error, problem) in [
      (ApiProblem.passNotValid, VisitProblem.notValid),
      (ApiProblem.notFound, VisitProblem.noGuests),
      (ApiProblem.offline, VisitProblem.notReached),
      (ApiProblem.tooFast, VisitProblem.tooOften),
    ]) {
      api.guests.lookFailure = ApiException(error, 'No.');
      final visit = GuestVisit(link, tools);
      unawaited(visit.goOn());
      settle();
      expect(visit.problem, problem);
      visit.dispose();
    }
  });

  run('keeps the page when the name is taken', () {
    unawaited(visit.goOn());
    settle();
    api.guests.joinFailure = const ApiException(ApiProblem.nameInUse, 'No.');
    unawaited(visit.join('Ben'));
    settle();
    expect(
      (visit.step, visit.problem),
      (VisitStep.offered, VisitProblem.nameTaken),
    );
    expect(madeRoom, isEmpty, reason: 'the other call goes on');
    visit.changedName();
    expect(visit.problem, isNull);
    expect(store.log, isEmpty);
  });

  run('joins muted, once every other call has been left', () {
    enter();
    expect(visit.step, VisitStep.inCall);
    expect(madeRoom, hasLength(1));
    expect(calls.joined!.identity, '$_me:${FakeGuestApi.sessionId}');
    expect(calls.state.value.isMuted, isTrue);
    final session = visit.session!;
    expect(session.isGuest, isTrue);
    expect(session.callChannel!.name, 'Workshop');
    expect(session.nameOf('ann'), 'Ann');
    expect(session.guestSignOf(_me)!.text, 'Guest of Ann');
    expect(session.guestSignOf('ann'), isNull);
    expect(session.callChannel!.may('speak'), isTrue);
    people({'ann': ann, _me: me}, maySpeak: false);
    expect(session.callChannel!.may('speak'), isFalse);
  });

  run('takes the call along to another network', () {
    enter();
    final before = live.attempts;
    networks.controller.add(NetworkKind.mobile);
    settle();
    expect(calls.moves, [NetworkKind.mobile]);
    expect(live.attempts, before + 1);
  });

  run('says nothing to the server that no guest may say', () {
    enter();
    final session = visit.session!;
    unawaited(calls.setMuted(false));
    settle();
    session.typing.typed(
      session.timelineOf(session.callChannel!),
      isEmpty: false,
    );
    settle();
    final kinds = {
      for (final sent in live.socket.sent.cast<Json>()) sent['type'],
    };
    expect(kinds.difference({'talking', 'voice_state'}), isEmpty);
    expect(api.log.where((what) => !what.startsWith('guest')), [
      startsWith('look'),
      startsWith('join'),
    ]);
  });

  run('hears of nothing but the call', () {
    enter();
    final session = visit.session!;
    live.push({'type': 'joined', 'server_id': 'other', 'seq': 1});
    live.push({'type': 'something_new', 'text': 'secret'});
    settle();
    expect(session.servers, hasLength(1));
    expect(session.liveStatus.value.isConnected, isTrue);
  });

  run('leaving uses up the pass and erases the key', () {
    enter();
    unawaited(visit.session!.leaveCall());
    settle();
    expect((visit.step, visit.end), (VisitStep.over, VisitEnd.left));
    expect(api.log, contains('guest leaves'));
    expect(store.saved, isNull);
    expect(store.log.last, 'clear');
    expect(calls.state.value.phase, CallPhase.idle);
    expect(visit.holdsCall, isFalse);
  });

  run('leaving works at once, also if the server does not answer', () {
    enter();
    api.guests.holdLeave = Completer();
    unawaited(visit.leave());
    settle();
    expect(calls.state.value.phase, CallPhase.idle);
    expect(store.log.last, 'clear');
    expect(visit.step, VisitStep.over);
    time.elapse(const Duration(seconds: 6));
    expect(visit.holdsCall, isFalse);
  });

  run('has nothing more to do with the calls here once it is over', () {
    enter();
    api.guests.holdLeave = Completer();
    unawaited(visit.leave());
    settle();
    expect(visit.holdsCall, isFalse, reason: 'only the server is still asked');
    visit.dispose();
    // This person joins a call of their own.
    calls.state.value = const CallState(phase: CallPhase.inCall);
    final (left, stopped) = (calls.leaveCount, calls.streaming.stops);
    api.guests.holdLeave!.complete();
    time.elapse(const Duration(seconds: 20));
    expect((calls.leaveCount, calls.streaming.stops), (left, stopped));
    expect(calls.state.value.phase, CallPhase.inCall);
  });

  run('an answer about the pass that comes too late changes nothing', () {
    unawaited(visit.goOn());
    settle();
    api.guests.holdLook = Completer();
    time.elapse(const Duration(seconds: 5));
    unawaited(visit.join('Lou'));
    settle();
    api.guests.lookFailure = const ApiException(ApiProblem.passNotValid, 'No.');
    api.guests.holdLook!.complete();
    settle();
    expect(visit.problem, isNull);
    expect(visit.step, VisitStep.inCall);
  });

  run('gives the pass back when it is closed while it joins', () {
    unawaited(visit.goOn());
    settle();
    api.guests.holdJoin = Completer();
    unawaited(visit.join('Lou'));
    settle();
    visit.dispose();
    api.guests.holdJoin!.complete();
    settle();
    expect(api.log, contains('guest leaves'));
    expect(store.saved, isNull);
    expect(calls.joined, isNull);
  });

  run('ends with the pass, by the clock of this device alone', () {
    enter();
    live
      ..failure = ApiException.offline
      ..drop();
    time.elapse(const Duration(hours: 3, minutes: 55, seconds: 1));
    expect(visit.notice, const EndsSoon());
    visit.dismissNotice();
    expect(visit.notice, isNull);
    time.elapse(const Duration(minutes: 4, seconds: 11));
    expect(visit.notice, const EndsNow(48));
    time.elapse(const Duration(seconds: 48));
    expect((visit.step, visit.end), (VisitStep.over, VisitEnd.expired));
    expect(calls.state.value.phase, CallPhase.idle);
    expect(store.saved, isNull);
    expect(store.log.last, 'clear');
    expect(api.log, isNot(contains('guest leaves')));
  });

  run('ends when the server closes with the end of the pass', () {
    enter();
    live.drop(4003);
    settle();
    expect((visit.step, visit.end), (VisitStep.over, VisitEnd.ended));
    expect(calls.state.value.phase, CallPhase.idle);
    expect(store.log.last, 'clear');
  });

  run('counts down when every member has left', () {
    enter();
    people({_me: me});
    time.elapse(const Duration(seconds: 9));
    expect(visit.notice, isA<IsAlone>());
    final first = (visit.notice! as IsAlone).seconds;
    time.elapse(const Duration(seconds: 5));
    expect((visit.notice! as IsAlone).seconds, first - 5);
    people({'ann': ann, _me: me});
    time.elapse(const Duration(seconds: 1));
    expect(visit.notice, isNull);
    people({_me: me});
    time.elapse(const Duration(seconds: 2));
    live.drop(4003);
    settle();
    expect(visit.end, VisitEnd.alone);
  });

  run('stays a guest when the call could not start', () {
    calls.joinError = const CallException('The encryption did not start.');
    enter();
    expect(visit.step, VisitStep.inCall);
    expect(visit.session!.callNotice, 'The encryption did not start.');
    calls.joinError = null;
    unawaited(visit.session!.retryCall());
    settle();
    expect(calls.state.value.phase, CallPhase.inCall);
    expect(calls.state.value.isMuted, isTrue);
  });

  group('after the app was closed', () {
    String saved({String ends = '2026-12-30T22:20:00Z'}) => jsonEncode({
      'address': 'voice.example.org',
      'token': 'guest-token',
      'user_id': _me,
      'session_id': FakeGuestApi.sessionId,
      'channel_id': 'workshop',
      'expires_at': ends,
      'server_name': 'nullHybrid',
      'channel_name': 'Workshop',
      'made_by': 'Ann',
      'name': 'Lou',
      'may_speak': true,
      'key': 'the-key',
    });

    GuestVisit? again() {
      GuestVisit? found;
      unawaited(GuestVisit.lastOne(tools).then((visit) => found = visit));
      settle();
      return found;
    }

    run('offers to go back, and joins muted', () {
      store.saved = saved();
      final last = again()!;
      expect(last.step, VisitStep.waiting);
      expect(contacted, isEmpty);
      unawaited(last.goBack());
      settle();
      ready();
      expect(last.step, VisitStep.inCall);
      expect(calls.state.value.isMuted, isTrue);
      last.dispose();
    });

    run('can be left without going back', () {
      store.saved = saved();
      final last = again()!;
      unawaited(last.leave());
      settle();
      expect(api.log, ['guest leaves', 'close']);
      expect(store.saved, isNull);
      last.dispose();
    });

    run('erases a pass that ended meanwhile, and contacts nobody', () {
      store.saved = saved(
        ends: begin
            .toUtc()
            .subtract(const Duration(hours: 1))
            .toIso8601String(),
      );
      final last = again()!;
      expect(
        (last.step, last.end),
        (VisitStep.over, VisitEnd.expiredMeanwhile),
      );
      expect(store.saved, isNull);
      expect(contacted, isEmpty);
      last.dispose();
    });

    run('erases what it can not read', () {
      store.saved = 'something else';
      expect(again(), isNull);
      expect(store.saved, isNull);
    });

    run('says when the key store keeps what it should erase', () {
      store.saved = saved();
      store.wasSaved = true;
      final last = again()!;
      store.isBroken = true;
      unawaited(last.leave());
      settle();
      expect(last.couldNotErase, isTrue);
      last.dispose();
    });
  });
}
