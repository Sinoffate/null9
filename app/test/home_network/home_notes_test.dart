import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/health/machine_health.dart';
import 'package:null9/home_network/at_home.dart';
import 'package:null9/home_network/home_place.dart';
import 'package:null9/home_network/home_setting.dart';
import 'package:null9/home_network/home_ways.dart';

import '../health/health_samples.dart';
import '../permissions/open_app.dart';
import 'fake_ways.dart';

const _home = {'address': '192.168.1.20', 'port': 18443};

void main() {
  late OpenApp it;
  late FakeWays ways;

  setUp(() {
    ways = FakeWays();
    it = OpenApp()..homeWays = ways;
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> learns(WidgetTester tester, Object? at) async {
    it.live.push({'type': 'home_network', 'at': at});
    await tester.pumpAndSettle();
  }

  /// The internet goes. The next try is a while away, so that only a press connects again.
  Future<void> cut(WidgetTester tester) async {
    it.api.failure = ApiException.offline;
    it.live
      ..failure = ApiException.offline
      ..drop();
    await tester.pump();
    await tester.pump();
  }

  void reachable() {
    it.api.failure = null;
    it.live.failure = null;
  }

  Future<void> press(WidgetTester tester, String label) async {
    await tester.ensureVisible(button(label));
    await tester.tap(button(label));
    await tester.pump();
    await tester.pump();
  }

  testDesktop('looks at home only after a press, and then goes on', (
    tester,
  ) async {
    await it.open(tester);
    await learns(tester, _home);
    expect(button("I'm at home"), findsNothing);
    await cut(tester);
    expect(find.textContaining("NullHybrid doesn't answer."), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(ways.looked, isEmpty);

    reachable();
    await press(tester, "I'm at home");
    expect(ways.looked, ['voice.example.org at 192.168.1.20:18443']);
    it.live.ready({'s1': 100});
    await tester.pumpAndSettle();
    expect(find.textContaining('Chat is offline.'), findsNothing);
    expect(
      find.textContaining('Without internet, within your network.'),
      findsOneWidget,
    );

    await tapOn(tester, button("What doesn't work"));
    expect(find.text('Plex from outside.'), findsOneWidget);
    await tapOn(tester, button('Close'));
    await tapOn(tester, button('Got it'));
    expect(find.textContaining('Without internet,'), findsNothing);

    ways.end(HomeEnd.nameAnswers);
    await tester.pumpAndSettle();
    expect(find.textContaining('The internet is back.'), findsOneWidget);
    await tapOn(tester, button('Got it'));
    expect(find.textContaining('The internet is back.'), findsNothing);
  });

  testDesktop('says what it found instead of the server', (tester) async {
    await it.open(tester);
    await learns(tester, _home);
    await cut(tester);
    ways.answer = HomeAnswer.nobody;
    await press(tester, "I'm at home");
    expect(
      find.textContaining('NullHybrid is not in this network.'),
      findsOneWidget,
    );

    ways.answer = HomeAnswer.other;
    await press(tester, 'Look again');
    expect(find.textContaining('That was not nullHybrid.'), findsOneWidget);
    expect(find.textContaining('Nothing was sent to it.'), findsOneWidget);

    // A valid certificate does not change that.
    ways.certificateEnds = DateTime.now().add(const Duration(days: 20));
    await press(tester, 'Look again');
    expect(find.textContaining('That was not nullHybrid.'), findsOneWidget);

    ways.certificateEnds = DateTime(2026, 3, 12, 12);
    await press(tester, 'Look again');
    expect(
      find.textContaining('Its certificate ended on Mar 12, 2026.'),
      findsOneWidget,
    );

    reachable();
    await press(tester, 'Try now');
    it.live.ready({'s1': 100});
    await tester.pumpAndSettle();
    expect(find.textContaining('certificate'), findsNothing);
  });

  testDesktop('goes to an address that someone types', (tester) async {
    await it.open(tester);
    await cut(tester);
    expect(button("I'm at home"), findsNothing);
    await press(tester, 'Type its address');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(field(_addressField), '8.8.8.8');
    await press(tester, 'Look there');
    expect(
      find.text('Enter the address in the home network, like 192.168.1.20.'),
      findsOneWidget,
    );
    expect(ways.looked, isEmpty);

    reachable();
    await tester.enterText(field(_addressField), '10.0.0.5:8443');
    await press(tester, 'Look there');
    expect(ways.looked, ['voice.example.org at 10.0.0.5:8443']);
    it.live.ready({'s1': 100});
    await tester.pumpAndSettle();
    expect(find.textContaining('Without internet,'), findsOneWidget);
    expect(it.session.atHome!.known, isNull, reason: 'it is for now only');
  });

  testDesktop('works when Null9 starts without internet', (tester) async {
    it.settings.setHomePlace('ann', (
      place: HomePlace.fromJson(_home),
      certificateEnds: null,
    ));
    it.api.failure = ApiException.offline;
    await it.open(tester);
    expect(find.textContaining("The server doesn't answer."), findsOneWidget);
    reachable();
    await press(tester, "I'm at home");
    await tester.pump();
    it.live.ready({'s1': 100});
    await tester.pumpAndSettle();
    expect(find.textContaining('Without internet,'), findsOneWidget);
    expect(find.textContaining("doesn't answer"), findsNothing);
  });

  testDesktop('tells the host how long that lasts', (tester) async {
    await it.open(tester);
    await learns(tester, _home);
    ways.certificateEnds = DateTime(2027, 3, 12, 12);
    await cut(tester);
    reachable();
    await press(tester, "I'm at home");
    it.live.ready({'s1': 100});
    await tester.pumpAndSettle();
    expect(
      find.textContaining('It works until Mar 12, 2027.'),
      it.api.account.isAdmin ? findsOneWidget : findsNothing,
    );
  });

  testDesktop('forgets the address when it is off, and on leaving', (
    tester,
  ) async {
    await it.open(tester);
    await learns(tester, _home);
    expect('${it.session.atHome!.known}', '192.168.1.20:18443');
    await learns(tester, null);
    expect(it.session.atHome!.known, isNull);

    // An address on the internet is none at home, whatever the server says.
    await learns(tester, {'address': '203.0.113.7', 'port': 443});
    expect(it.session.atHome!.known, isNull);

    await learns(tester, _home);
    final leaving = it.app.signOut();
    await tester.pumpAndSettle();
    await leaving;
    expect(it.settings.homePlaceOf('ann'), isNull);
  });

  testDesktop('is behind the switch', (tester) async {
    it.settings.triesLater = false;
    await it.open(tester);
    await learns(tester, _home);
    expect(it.session.atHome!.known, isNull);
    await cut(tester);
    expect(find.textContaining('Chat is offline.'), findsOneWidget);
    expect(button("I'm at home"), findsNothing);
    expect(button('Type its address'), findsNothing);
  });

  testWidgets('a phone goes there too, over its Wi-Fi', (tester) async {
    await it.open(tester, size: phone);
    await learns(tester, _home);
    await cut(tester);
    ways.answer = HomeAnswer.nobody;
    await press(tester, "I'm at home");
    expect(
      find.textContaining('this device is connected to the same Wi-Fi'),
      findsOneWidget,
    );

    ways.answer = HomeAnswer.found;
    reachable();
    await press(tester, 'Look again');
    it.live.ready({'s1': 100});
    await tester.pumpAndSettle();
    expect(find.textContaining('Without internet,'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('the host', () {
    setUp(() {
      it.api
        ..health = MachineHealth.fromJson({
          ...healthJson(),
          'at': DateTime.now().toUtc().toIso8601String(),
        })
        ..homeSetting = const HomeSetting();
    });

    testDesktop('turns it on and off', (tester) async {
      await it.openSettings(tester, 'Health');
      await tapOn(tester, find.text('Works in the home network'));
      expect(
        find.textContaining('The apps of all members then remember'),
        findsOneWidget,
      );
      await tester.enterText(field('Address'), 'voice.example.org');
      await tapOn(tester, button('Turn it on'));
      expect(find.textContaining('like 192.168.1.20.'), findsOneWidget);
      await tester.enterText(field('Address'), '192.168.1.20');
      await tester.enterText(field('Port'), '18443');
      await tapOn(tester, button('Turn it on'));
      expect(it.api.log, contains('home network is 192.168.1.20:18443'));
      expect(find.textContaining('192.168.1.20:18443.'), findsOneWidget);

      await tapOn(tester, find.text('Works in the home network'));
      expect(it.api.log, contains('home network is off'));
      expect(find.textContaining('192.168.1.20:18443.'), findsNothing);
    });

    testDesktop("can't with a spare server, and reads why", (tester) async {
      it.api.homeSetting = const HomeSetting(hasSpare: true);
      await it.openSettings(tester, 'Health');
      expect(
        find.textContaining('Not together with a spare server.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Works in the home network'));
      expect(find.text('Let it work without internet?'), findsNothing);
    });

    testDesktop('sees nothing of it on an older server', (tester) async {
      it.api.homeSetting = null;
      await it.openSettings(tester, 'Health');
      expect(find.text('How people reach it'), findsNothing);
    });
  });
}

const _addressField = 'Address, and port if it has another one than 443';
