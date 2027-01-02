import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/host_info.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import 'fake_login_browser.dart';

const _service = LoginService('login.example.org');
const _login = FinishedLogin('a1', 's', 'T');

Matcher _problem(ApiProblem problem) => throwsA(
  isA<ApiException>().having((error) => error.problem, 'problem', problem),
);

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeSessionStore store;
  late FakeLoginBrowser browser;
  late AppModel app;
  final tokens = <String>[];
  final address = ServerAddress.parse('voice.example.org');

  setUp(() {
    tokens.clear();
    api = FakeNull9Api()..host = const HostInfo(loginService: _service);
    live = FakeLive();
    store = FakeSessionStore();
    browser = FakeLoginBrowser();
    app = AppModel(
      store: store,
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      connectLive: (_, token) {
        tokens.add(token);
        return live.connect();
      },
      settings: Settings(FakeSettingsStore()),
      loginBrowser: browser.browser,
    );
  });

  Future<void> open(WidgetTester tester, {bool isTied = true}) async {
    store.saved = SavedSession(address, 'token', api.account, isTied: isTied);
    await app.start();
    await tester.pump();
    live.ready({'s1': 100});
    await tester.pump();
    addTearDown(app.dispose);
  }

  Future<void> pause(WidgetTester tester) async {
    api.ended = ApiProblem.resting;
    live.drop(4003);
    await tester.pump();
  }

  testWidgets('someone signs in, and the app remembers how', (tester) async {
    final trip = await app.startLogin(address, _service);
    browser.comeBack();
    await app.signInWithLogin(address, (await trip.back)!);
    addTearDown(app.dispose);
    expect(app.session!.isTied, isTrue);
    expect(store.saved!.token, 'token of the login');
    expect(SavedSession.decode(store.saved!.encode())!.isTied, isTrue);
  });

  for (final (why, words) in [
    (ApiProblem.loginEnded, 'login service ended'),
    (ApiProblem.accountTied, 'was tied'),
    (ApiProblem.loginChanged, 'a code from the person'),
    (ApiProblem.signedOut, 'You were signed out.'),
  ]) {
    testWidgets('it says why the sign-in ended: ${why.name}', (tester) async {
      await open(tester);
      api.ended = why;
      live.drop(4001);
      await tester.pump();
      expect(app.session, isNull);
      expect(store.saved, isNull);
      expect(app.notice, contains(words));
      expect(
        app.loginToOffer?.needsCode,
        why == ApiProblem.signedOut ? isNull : why == ApiProblem.loginChanged,
      );
    });
  }

  for (final code in [4003, 4001, null]) {
    testWidgets('a paused session keeps its token and goes on: $code', (
      tester,
    ) async {
      await open(tester);
      final session = app.session!;
      api.ended = ApiProblem.resting;
      if (code != null) {
        live.drop(code);
      } else {
        // A request can be the first to hear of it.
        await expectLater(api.me(), _problem(ApiProblem.resting));
      }
      await tester.pump();
      expect(session.isResting, isTrue);
      expect(app.session, same(session));
      expect(store.saved!.token, 'token');
      final asked = live.attempts;
      await tester.pump(const Duration(seconds: 31));
      expect(session.isResting, isTrue);
      expect(live.attempts, asked);
      api.ended = null;
      await tester.pump(const Duration(seconds: 31));
      expect(session.isResting, isFalse);
      expect(live.attempts, asked + 1);
      expect(tokens.last, 'token');
    });
  }

  for (final closes in [true, false]) {
    final how = closes ? 'a 4003' : 'a 401 at the opening';
    testWidgets('no network right after $how ends nothing', (tester) async {
      await open(tester);
      final session = app.session!;
      api
        ..ended = ApiProblem.resting
        ..failure = ApiException.offline;
      if (closes) {
        live.drop(4003);
      } else {
        live.failure = const ApiException(ApiProblem.signedOut, 'No.');
        live.drop();
        await tester.pump(const Duration(seconds: 2));
      }
      await tester.pump();
      expect(app.session, same(session));
      expect(session.isResting, isFalse);
      expect(store.saved!.token, 'token');

      // The next question gets its answer.
      api.failure = null;
      live.failure = const ApiException(ApiProblem.signedOut, 'No.');
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(session.isResting, isTrue);
      live.failure = null;
      api.ended = null;
      await tester.pump(const Duration(seconds: 31));
      expect(session.isResting, isFalse);
      expect(app.session, same(session));
    });
  }

  testWidgets('a paused session can also end', (tester) async {
    await open(tester);
    await pause(tester);
    api.ended = ApiProblem.loginEnded;
    await tester.pump(const Duration(seconds: 31));
    expect(app.session, isNull);
    expect(app.notice, contains('login service ended'));
  });

  testWidgets('a pause ends the call', (tester) async {
    await open(tester);
    final session = app.session!;
    await session.joinCall(session.voiceChannels.first);
    await tester.pump();
    expect(session.callChannel, isNotNull);
    await pause(tester);
    expect(session.callChannel, isNull);
  });

  testWidgets('a session that is paused at the start goes on', (tester) async {
    api.ended = ApiProblem.resting;
    store.saved = SavedSession(address, 'token', api.account, isTied: true);
    await app.start();
    await tester.pump();
    addTearDown(app.dispose);
    expect(app.session!.isResting, isTrue);
    api.ended = null;
    await tester.pump(const Duration(seconds: 31));
    expect(app.session!.isResting, isFalse);
    expect(app.session!.server, isNotNull);
  });

  testWidgets('signing in again goes on with a new token', (tester) async {
    await open(tester);
    await pause(tester);
    api.ended = null;
    await app.session!.signInAgain(_login);
    await tester.pump();
    expect(app.session!.isResting, isFalse);
    expect(api.token, 'token of the login');
    expect(store.saved!.token, 'token of the login');
    expect(store.saved!.isTied, isTrue);
    expect(tokens.last, 'token of the login');
  });

  testWidgets('the login of someone else changes nothing', (tester) async {
    await open(tester);
    await pause(tester);
    api.account = const Account(
      id: 'ben',
      username: 'ben',
      displayName: 'Ben',
      isAdmin: false,
    );
    await expectLater(
      app.session!.signInAgain(_login),
      _problem(ApiProblem.someoneElse),
    );
    expect(api.log.last, 'sign out');
    expect(api.token, 'token');
    expect(store.saved!.token, 'token');
    expect(app.session!.isResting, isTrue);
  });

  testWidgets('tying goes on here, though the old token ends first', (
    tester,
  ) async {
    await open(tester, isTied: false);
    final session = app.session!;
    api.onTie = () {
      api.onSignedOut!(ApiProblem.accountTied);
      live.drop(4001);
    };
    await session.tieAccount(_login, password: 'long enough');
    await tester.pump();
    expect(app.session, same(session));
    expect(session.isTied, isTrue);
    expect(store.saved!.token, 'token of the tie');
    expect(store.saved!.isTied, isTrue);
    expect(tokens.last, 'token of the tie');
  });

  testWidgets('tying that fails changes nothing', (tester) async {
    await open(tester, isTied: false);
    api.loginFailures.add(
      const ApiException(ApiProblem.forbidden, 'The password is wrong.'),
    );
    await expectLater(
      app.session!.tieAccount(_login, password: 'wrong'),
      _problem(ApiProblem.forbidden),
    );
    await tester.pump();
    expect(app.session!.isTied, isFalse);
    expect(store.saved!.token, 'token');
  });

  testWidgets('tying whose answer got lost ends here', (tester) async {
    await open(tester, isTied: false);
    api
      ..loginFailures.add(ApiException.offline)
      ..onTie = () => api.ended = ApiProblem.accountTied;
    await expectLater(
      app.session!.tieAccount(_login, password: 'long enough'),
      _problem(ApiProblem.offline),
    );
    await tester.pump();
    expect(app.session, isNull);
    expect(app.notice, contains('was tied'));
  });

  testWidgets('the pause is announced, until it is off', (tester) async {
    await open(tester);
    final at = DateTime.utc(2027, 1, 1, 14, 20);
    live.push({'type': 'sign_in_rests', 'at': at.toIso8601String()});
    await tester.pump();
    expect(app.session!.restsAt, at);
    api.own = OwnLogin(restsAt: at);
    await tester.pump(const Duration(minutes: 1));
    expect(app.session!.restsAt, at);
    api.own = const OwnLogin();
    await tester.pump(const Duration(minutes: 1));
    expect(app.session!.restsAt, isNull);
  });
}
