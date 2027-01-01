import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/host_info.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/own_login/accounts_page.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/own_login/signing_in.dart';
import 'package:null9/screens/account_page.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/updates/update_checks.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import 'fake_login_browser.dart';

const _code = '0123456789abcdef0123456789abcdef';
const _askCode = ApiException(ApiProblem.codeNeeded, 'Type a code.');

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeSessionStore store;
  late FakeLoginBrowser browser;
  late Settings settings;
  late AppModel app;

  setUp(() {
    api = FakeNull9Api()
      ..host = const HostInfo(loginService: LoginService('login.example.org'));
    live = FakeLive();
    store = FakeSessionStore();
    browser = FakeLoginBrowser();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> open(WidgetTester tester, {bool? isTied}) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view
      ..physicalSize = const Size(1280, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (isTied != null) {
      store.saved = SavedSession(
        ServerAddress.parse('voice.example.org'),
        'token',
        api.account,
        isTied: isTied,
      );
    }
    app = AppModel(
      store: store,
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
      loginBrowser: browser.browser,
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: FakeNotices(),
    );
    addTearDown(notifications.dispose);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        notifications: notifications,
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    if (isTied != null) {
      live.ready({'s1': 100});
      await tester.pumpAndSettle();
    }
    addTearDown(app.dispose);
  }

  Finder field(String label) => find.descendant(
    of: find.byWidgetPredicate((w) => w is LabelledField && w.label == label),
    matching: find.byType(EditableText),
  );
  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  bool isOn(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).onPressed != null;
  Future<void> press(WidgetTester tester, String label) async {
    await tester.ensureVisible(button(label));
    await tester.tap(button(label));
    await tester.pumpAndSettle();
  }

  Future<void> typeAddress(WidgetTester tester) async {
    await tester.enterText(field('Server address'), 'voice.example.org');
    await tester.tap(field('Username'));
    await tester.pumpAndSettle();
  }

  Future<void> comeBack(WidgetTester tester, [String ticket = 'T']) async {
    browser.comeBack(ticket);
    await tester.pumpAndSettle();
  }

  const signIn = 'Sign in with login.example.org';

  Future<void> goToLogin(WidgetTester tester) async {
    await typeAddress(tester);
    await press(tester, signIn);
    await press(tester, 'Open the browser');
  }

  group('signing in', () {
    testWidgets('names the host before the browser opens', (tester) async {
      await open(tester);
      expect(button(signIn), findsNothing);
      await typeAddress(tester);
      await press(tester, signIn);
      expect(find.text('Sign in at login.example.org?'), findsOneWidget);
      expect(
        find.textContaining('voice.example.org chose', findRichText: true),
        findsOneWidget,
      );
      expect(browser.opened, isEmpty);
      // A second Enter is "Cancel".
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(browser.opened, isEmpty);

      await press(tester, signIn);
      await press(tester, 'Open the browser');
      expect(browser.opened, hasLength(1));
      expect(find.text('Go on in your browser'), findsOneWidget);
      await comeBack(tester);
      expect(app.session, isNotNull);
      expect(app.session!.isTied, isTrue);
      expect(api.log, contains('sign in with ticket T'));
    });

    testWidgets('is not offered without the switch', (tester) async {
      settings.triesLater = false;
      await open(tester);
      await typeAddress(tester);
      expect(button(signIn), findsNothing);
      expect(api.log, isNot(contains('about')));
    });

    for (final (what, host) in [
      ('without a login service', const HostInfo()),
      (
        'on a new server',
        const HostInfo(
          needsSetup: true,
          loginService: LoginService('login.example.org'),
        ),
      ),
    ]) {
      testWidgets('is not offered $what', (tester) async {
        api.host = host;
        await open(tester);
        await typeAddress(tester);
        expect(find.textContaining('Sign in with'), findsNothing);
      });
    }

    testWidgets('another address takes the button away', (tester) async {
      await open(tester);
      await typeAddress(tester);
      await tester.enterText(field('Server address'), 'other.example.org');
      await tester.pumpAndSettle();
      expect(button(signIn), findsNothing);
    });

    testWidgets('opens nothing that is not safe', (tester) async {
      api.startedLogin = StartedLogin('a', Uri.parse('file:///bin/sh'));
      await open(tester);
      await goToLogin(tester);
      expect(browser.opened, isEmpty);
      expect(
        find.textContaining("login service can't be used", findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('says that the service does not answer', (tester) async {
      api.loginFailures.add(
        const ApiException(ApiProblem.loginDown, 'It is down.'),
      );
      await open(tester);
      await goToLogin(tester);
      expect(
        find.textContaining(
          "login.example.org doesn't answer",
          findRichText: true,
        ),
        findsOneWidget,
      );
      await press(tester, 'Try again');
      expect(browser.opened, hasLength(1));
    });

    testWidgets('helps without a browser', (tester) async {
      browser.isThere = false;
      await open(tester);
      await goToLogin(tester);
      expect(
        find.textContaining('No browser opened', findRichText: true),
        findsOneWidget,
      );
      expect(button('Copy the address'), findsOneWidget);
      await press(tester, 'Cancel');
      expect(browser.doors.single.isClosed, isTrue);
    });

    testWidgets('ends after ten minutes', (tester) async {
      await open(tester);
      await goToLogin(tester);
      await tester.pump(const Duration(minutes: 10, seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This try has ended', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('asks for the second step without the browser', (tester) async {
      await open(tester);
      await goToLogin(tester);
      api.loginFailures
        ..add(_askCode)
        ..add(const ApiException(ApiProblem.codeWrong, 'Wrong.'));
      await comeBack(tester);
      expect(find.text('Enter your code'), findsOneWidget);
      await tester.enterText(
        field('Code from your authenticator app'),
        '111111',
      );
      await press(tester, 'Sign in');
      expect(find.textContaining('That code is not right'), findsOneWidget);
      await press(tester, 'Sign in');
      expect(app.session, isNotNull);
      expect(browser.opened, hasLength(1));
      expect(api.log.where((one) => one.startsWith('sign in with')), [
        'sign in with ticket T',
        'sign in with a login and {code: 111111}',
        'sign in with a login and {code: 111111}',
      ]);
    });

    testWidgets('a wrong password gets a hint for everyone', (tester) async {
      await open(tester);
      await typeAddress(tester);
      // Only the sign-in fails, and not the question before it.
      api.signInFailure = const ApiException(
        ApiProblem.signedOut,
        'Wrong username or password.',
      );
      await tester.enterText(field('Password'), 'not it, sorry');
      await press(tester, 'Join server');
      expect(find.textContaining('use the button below'), findsOneWidget);
    });

    testWidgets('streamer mode hides the host', (tester) async {
      StreamerMode.setUse(settings, StreamerModeUse.always);
      await open(tester);
      await typeAddress(tester);
      await press(tester, 'Sign in with your login service');
      expect(find.text('Sign in at your login service?'), findsOneWidget);
      expect(find.textContaining('login.example.org'), findsNothing);
      await tester.tap(find.text('Show anyway'));
      await tester.pumpAndSettle();
      expect(find.text('login.example.org'), findsOneWidget);
      await press(tester, 'Open the browser');
      expect(find.text('Go on in your browser'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('example.org', findRichText: true),
        ),
        findsNothing,
      );
    });
  });

  group('someone new', () {
    Future<void> useInvite(WidgetTester tester) async {
      await press(tester, 'I have an invite');
      await tester.enterText(
        field('Invite or setup code'),
        'voice.example.org#c0de',
      );
      await press(tester, 'Continue');
      await tester.enterText(field('Username'), 'Lou');
    }

    testWidgets('makes an account with an invite', (tester) async {
      await open(tester);
      await useInvite(tester);
      expect(field('Password, at least 10 characters'), findsNothing);
      await press(tester, 'Make it with login.example.org');
      await press(tester, 'Open the browser');
      expect(
        api.log,
        contains('start a login for {username: lou, invite: c0de}'),
      );
      await comeBack(tester);
      expect(api.log, contains('sign in with ticket T as lou'));
      expect(app.session, isNotNull);
    });

    testWidgets('can still choose a password', (tester) async {
      await open(tester);
      await useInvite(tester);
      await press(tester, 'Choose a password instead');
      expect(field('Password, at least 10 characters'), findsOneWidget);
      expect(button('Make account'), findsOneWidget);
    });

    testWidgets('picks another name without the browser', (tester) async {
      await open(tester);
      await useInvite(tester);
      await press(tester, 'Make it with login.example.org');
      await press(tester, 'Open the browser');
      api.loginFailures.add(
        const ApiException(ApiProblem.usernameTaken, 'It is taken.'),
      );
      await comeBack(tester);
      expect(find.textContaining('took this name'), findsOneWidget);
      await tester.enterText(field('Username'), 'lou2');
      await press(tester, 'Make account');
      expect(api.log, contains('sign in with a login as lou2'));
      expect(browser.opened, hasLength(1));
      expect(app.session, isNotNull);
    });

    testWidgets('a name that is taken is said before the browser', (
      tester,
    ) async {
      api.loginFailures.add(
        const ApiException(ApiProblem.usernameTaken, 'It is taken.'),
      );
      await open(tester);
      await useInvite(tester);
      await press(tester, 'Make it with login.example.org');
      await press(tester, 'Open the browser');
      expect(find.text('It is taken.'), findsOneWidget);
      expect(browser.opened, isEmpty);
    });

    for (final isOpen in [true, false]) {
      testWidgets('without an account here, open: $isOpen', (tester) async {
        api.host = HostInfo(
          loginService: LoginService('login.example.org', isOpen: isOpen),
        );
        await open(tester);
        await goToLogin(tester);
        api.loginFailures.add(
          const ApiException(ApiProblem.noAccount, 'Nobody.'),
        );
        await comeBack(tester);
        expect(
          find.text('No account here is tied to this login'),
          findsOneWidget,
        );
        expect(
          button('Make an account'),
          isOpen ? findsOneWidget : findsNothing,
        );
        expect(
          button('I have an invite'),
          isOpen ? findsNothing : findsOneWidget,
        );
        if (!isOpen) return;
        await press(tester, 'Make an account');
        // Only an invite gets someone a password.
        expect(button('Choose a password instead'), findsNothing);
        await tester.enterText(field('Username'), 'lou');
        await press(tester, 'Make it with login.example.org');
        await press(tester, 'Open the browser');
        await comeBack(tester, 'U');
        expect(api.log, contains('sign in with ticket U as lou'));
      });
    }
  });

  testWidgets('a code from the host brings an account along', (tester) async {
    await open(tester, isTied: true);
    api.ended = ApiProblem.loginChanged;
    live.drop(4001);
    await tester.pumpAndSettle();
    api.ended = null;
    expect(find.textContaining('you need a code'), findsOneWidget);
    await press(tester, 'I have a code');
    await tester.enterText(field('Your code'), '0123-4567');
    await press(tester, 'Open the browser');
    expect(find.text('The code is longer than this.'), findsOneWidget);
    expect(browser.opened, isEmpty);
    await tester.enterText(
      field('Your code'),
      '0123-4567 89ab-cdef 0123-4567-89ab-cdef',
    );
    await press(tester, 'Open the browser');
    await press(tester, 'Open the browser');
    api.loginFailures.add(
      const ApiException(ApiProblem.hostCodeWrong, 'Wrong.'),
    );
    await comeBack(tester);
    expect(find.textContaining("This code doesn't work"), findsOneWidget);
    await press(tester, 'Go on');
    expect(api.log, contains('sign in with a login and $_code'));
    expect(app.session, isNotNull);
  });

  group('an account', () {
    Future<void> openAccount(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Null9 settings'));
      await tester.pumpAndSettle();
    }

    Future<void> openDeletion(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        button('Delete account'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(AccountPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await press(tester, 'Delete account');
    }

    testWidgets('is tied after all that ends was said', (tester) async {
      api.own = const OwnLogin();
      await open(tester, isTied: false);
      await openAccount(tester);
      await press(tester, 'Tie to login.example.org');
      for (final line in [
        'Your Null9 password stops working',
        'All your other devices are signed out',
        'Whoever runs login.example.org can get into this account',
        "You can't undo it yourself",
      ]) {
        expect(find.text(line), findsOneWidget);
      }
      await press(tester, 'Open the browser');
      expect(find.text('Type your Null9 password.'), findsOneWidget);
      expect(browser.opened, isEmpty);
      await tester.enterText(
        field('Your Null9 password, for the last time'),
        'wrong',
      );
      await press(tester, 'Open the browser');
      api.loginFailures.add(
        const ApiException(ApiProblem.forbidden, 'The password is wrong.'),
      );
      await comeBack(tester);
      expect(find.text('The password is wrong.'), findsOneWidget);
      await tester.enterText(
        field('Your Null9 password, for the last time'),
        'long enough',
      );
      await press(tester, 'Tie my account');
      expect(api.log, contains('tie with long enough and a login'));
      expect(browser.opened, hasLength(1));
      expect(find.byType(TieAccount), findsNothing);
      expect(
        find.textContaining('Your account is tied.', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Tied to login.example.org'), findsOneWidget);
    });

    testWidgets('stays as it is when the browser is closed', (tester) async {
      api.own = const OwnLogin();
      await open(tester, isTied: false);
      await openAccount(tester);
      await press(tester, 'Tie to login.example.org');
      await tester.enterText(
        field('Your Null9 password, for the last time'),
        'long enough',
      );
      await press(tester, 'Open the browser');
      await tester.tap(button('Cancel').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining("Your account isn't tied.", findRichText: true),
        findsOneWidget,
      );
      expect(api.log.where((one) => one.startsWith('tie')), isEmpty);
    });

    testWidgets('can not be tied as the last host', (tester) async {
      api.own = const OwnLogin(isLastHost: true);
      await open(tester, isTied: false);
      await openAccount(tester);
      expect(isOn(tester, 'Tie to login.example.org'), isFalse);
      expect(find.textContaining('the last account'), findsOneWidget);
    });

    testWidgets('shows nothing new without a login service', (tester) async {
      api.host = const HostInfo();
      await open(tester, isTied: false);
      await openAccount(tester);
      expect(find.text('Signing in'), findsNothing);
    });

    testWidgets('that is tied is deleted after a fresh sign-in', (
      tester,
    ) async {
      await open(tester, isTied: true);
      await openAccount(tester);
      await openDeletion(tester);
      expect(field('Password'), findsNothing);
      expect(find.text('First, confirm that it is you'), findsOneWidget);
      expect(isOn(tester, 'Delete my account'), isFalse);
      await press(tester, 'Confirm in the browser');
      expect(api.log.last, 'start a login to delete_account');
      expect(isOn(tester, 'Delete my account'), isFalse);
      await comeBack(tester);
      expect(api.log.last, 'confirm delete_account with ticket T');
      expect(find.text('It is you'), findsOneWidget);
      // Coming back does nothing by itself.
      expect(app.session, isNotNull);
      await press(tester, 'Delete my account');
      expect(api.log, contains('delete account with a login'));
      expect(app.session, isNull);
    });

    testWidgets('that is tied deletes a server', (tester) async {
      api.serverList = [
        ServerDetails(
          id: 's1',
          name: 'nullHybrid',
          seq: 100,
          ownerId: 'ann',
          channels: api.serverList.first.channels,
        ),
      ];
      await open(tester, isTied: true);
      await openAccount(tester);
      await openDeletion(tester);
      await press(tester, 'Delete server');
      expect(field('Password'), findsNothing);
      await press(tester, 'Confirm in the browser');
      expect(api.log.last, 'start a login to {delete_server: s1}');
      await comeBack(tester);
      expect(api.log.last, 'confirm {delete_server: s1} with ticket T');
      expect(api.log, isNot(contains(startsWith('delete server'))));
      await tester.tap(button('Delete server').last);
      await tester.pumpAndSettle();
      expect(api.log, contains('delete server s1 with a login'));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('that is tied hands over a server', (tester) async {
      api.serverList = [
        ServerDetails(
          id: 's1',
          name: 'nullHybrid',
          seq: 100,
          ownerId: 'ann',
          channels: api.serverList.first.channels,
        ),
      ];
      await open(tester, isTied: true);
      await openAccount(tester);
      await openDeletion(tester);
      await press(tester, 'Hand over');
      await tester.tap(find.text('Ben'));
      await tester.pumpAndSettle();
      await press(tester, 'Continue');
      expect(field('Password'), findsNothing);
      await press(tester, 'Confirm in the browser');
      expect(api.log.last, 'start a login to {give_server: s1}');
      await comeBack(tester);
      expect(api.log.last, 'confirm {give_server: s1} with ticket T');
      await tester.tap(button('Hand over').last);
      await tester.pumpAndSettle();
      expect(api.log, contains('hand s1 to $benId with a login'));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a fresh sign-in counts for five minutes', (tester) async {
      await open(tester, isTied: true);
      await openAccount(tester);
      await openDeletion(tester);
      await press(tester, 'Confirm in the browser');
      await comeBack(tester);
      await tester.pump(const Duration(minutes: 5, seconds: 1));
      await tester.pumpAndSettle();
      expect(isOn(tester, 'Delete my account'), isFalse);
      expect(
        find.textContaining('The time is up', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('someone else does not count', (tester) async {
      await open(tester, isTied: true);
      await openAccount(tester);
      await openDeletion(tester);
      await press(tester, 'Confirm in the browser');
      api.loginFailures.add(
        const ApiException(ApiProblem.someoneElse, 'Someone else.'),
      );
      await comeBack(tester);
      expect(isOn(tester, 'Delete my account'), isFalse);
      expect(
        find.textContaining('That was another login', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('that is tied changes its second step', (tester) async {
      await open(tester, isTied: true);
      await openAccount(tester);
      await press(tester, 'Turn on two-factor sign-in');
      expect(isOn(tester, 'Continue'), isFalse);
      await press(tester, 'Confirm in the browser');
      await comeBack(tester);
      await press(tester, 'Continue');
      expect(api.log, contains('start two-factor with a login'));
    });
  });

  testWidgets('a paused server comes back with what was written', (
    tester,
  ) async {
    await open(tester, isTied: true);
    final box = find.byType(EditableText).last;
    await tester.enterText(box, 'not sent yet');
    api.ended = ApiProblem.resting;
    live.drop(4003);
    await tester.pumpAndSettle();
    expect(find.text('nullHybrid is paused for you'), findsOneWidget);
    expect(find.text('not sent yet'), findsNothing);
    await press(tester, 'Sign in again');
    await press(tester, 'Open the browser');
    api.ended = null;
    await comeBack(tester);
    expect(find.text('nullHybrid is paused for you'), findsNothing);
    expect(find.text('You are back on nullHybrid.'), findsOneWidget);
    expect(find.text('not sent yet'), findsOneWidget);
    expect(api.token, 'token of the login');
  });

  testWidgets('the pause is said an hour before', (tester) async {
    await open(tester, isTied: true);
    live.push({
      'type': 'sign_in_rests',
      'at': DateTime(2027, 1, 1, 14, 20).toUtc().toIso8601String(),
    });
    await tester.pumpAndSettle();
    final note = find.textContaining('pauses for you at', findRichText: true);
    expect(note, findsOneWidget);
    await press(tester, 'All right');
    expect(note, findsNothing);
  });

  testWidgets('hosts see whose account is tied', (tester) async {
    await open(tester, isTied: false);
    Future<void> show() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: AccountsPage(key: UniqueKey(), session: app.session!),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show();
    expect(find.textContaining('no login service of its own'), findsOneWidget);

    api.tied = [
      TiedAccount(
        userId: 'u1',
        username: 'lou',
        tiedAt: DateTime(2026, 12, 30),
        isResting: false,
      ),
      TiedAccount(
        userId: 'u2',
        username: 'kim',
        tiedAt: DateTime(2026, 12, 30),
        isResting: true,
      ),
    ];
    await show();
    expect(
      find.textContaining('These people sign in at login.example.org'),
      findsOneWidget,
    );
    expect(find.textContaining('Tied since'), findsOneWidget);
    expect(find.text('Tied, paused on a device'), findsOneWidget);
    expect(find.textContaining('Also remove them in Null9'), findsOneWidget);
  });
}
