import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/one_origin.dart';
import 'package:null9/plex/plex_account.dart';
import 'package:null9/plex/plex_api.dart';
import 'package:null9/requests/requests_view.dart';
import 'package:null9/requests/seerr_accounts.dart';
import 'package:null9/requests/seerr_api.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../fake_secret_store.dart';
import '../permissions/open_app.dart';

const _there = 'https://requests.example.com';
const _elsewhere = 'https://other.example.com';

/// Plex, where the person signs in at once.
class _Plex implements PlexApi {
  final log = <String>[];

  @override
  Future<PlexPin> makePin(String clientId) async {
    log.add('pin');
    return (id: 1, code: 'code', lasts: const Duration(minutes: 5));
  }

  @override
  Future<String?> tokenFor(PlexPin pin, String clientId) async => 'secret';

  @override
  Future<List<PlexServer>> servers(String clientId, String token) async => [];
}

class _Seerr implements SeerrApi {
  final log = <String>[];
  SeerrProblem? refusal;
  bool approves = false;
  List<MediaRequest> asked = [];

  @override
  String? session;

  @override
  Future<void> check() async => log.add('check');

  @override
  Future<SeerrUser> signIn(String token) async {
    log.add('sign in with $token');
    if (refusal case final refusal?) throw refusal;
    session = 'session';
    return me();
  }

  @override
  Future<SeerrUser> me() async => (id: 7, name: 'Ann at Plex');

  @override
  Future<void> signOut() async => log.add('sign out');

  @override
  Future<TitlePage> search(String words, {int page = 1}) async {
    log.add('search $words');
    return (
      titles: const [
        MediaTitle(isFilm: true, id: 1, name: 'A Film', year: '2026'),
        MediaTitle(isFilm: false, id: 2, name: 'A Series', stock: Stock.partly),
        MediaTitle(isFilm: true, id: 4, name: 'Here', stock: Stock.there),
      ],
      hasMore: false,
    );
  }

  @override
  Future<MediaTitle> title({required bool isFilm, required int id}) async =>
      MediaTitle(
        isFilm: isFilm,
        id: id,
        name: isFilm ? 'Film $id' : 'Show $id',
      );

  @override
  Future<List<Season>> seasons(int id) async => const [
    (number: 1, episodes: 8, stock: Stock.there),
    (number: 2, episodes: 1, stock: Stock.none),
    (number: 3, episodes: 8, stock: Stock.none),
  ];

  @override
  Future<bool> ask(MediaTitle title, {List<int> seasons = const []}) async {
    log.add('ask for ${title.name} $seasons');
    if (refusal case final refusal?) throw refusal;
    return approves;
  }

  @override
  Future<RequestPage> requests(SeerrUser user, {int skip = 0}) async =>
      (requests: asked, total: asked.length);

  @override
  Future<void> takeBack(MediaRequest request) async =>
      log.add('take back ${request.id}');

  @override
  Future<Uint8List> poster(String name) => throw const OriginException();

  @override
  void close() {}
}

/// Also lets the app ask Plex again, which it does after a pause without a frame.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 5));
  }
  await tester.pumpAndSettle();
}

void main() {
  late OpenApp it;
  late _Plex plex;
  late _Seerr seerr;
  late FakeSecretStore kept;
  late List<Uri> opened;

  setUp(() {
    it = OpenApp();
    plex = _Plex();
    seerr = _Seerr();
    kept = FakeSecretStore();
    opened = [];
    final account = it.plex = PlexAccount(
      settings: it.settings,
      store: FakeSecretStore(),
      api: plex,
      pause: const Duration(milliseconds: 1),
      openPage: (page) async {
        opened.add(page);
        return true;
      },
    );
    it.seerr = SeerrAccounts(plex: account, store: kept, makeApi: (_) => seerr);
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    it.api.serverList = [serverWith(seerrAddress: _there)];
  });

  final yes = find.text('I trust them, continue');

  Future<void> openPage(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Requests on Plex'));
  }

  Future<void> signIn(WidgetTester tester, {Size size = desktop}) async {
    await openPage(tester, size: size);
    await tapOn(tester, yes);
    await tapOn(tester, find.text('Sign in with Plex'));
    await _settle(tester);
  }

  Future<void> search(WidgetTester tester) async {
    await signIn(tester);
    await tester.enterText(field('Film or series'), ' film ');
    await tapOn(tester, find.widgetWithText(FilledButton, 'Search'));
  }

  testDesktop('asks about the address before anything leaves', (tester) async {
    await openPage(tester);
    expect(find.text(_there), findsOneWidget);
    expect(
      find.textContaining(
        'Whoever runs this address will receive a token that can open your entire '
        'Plex account: your libraries, your watch history and your devices.',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect([...seerr.log, ...plex.log, ?kept.saved], isEmpty);

    await tapOn(tester, yes);
    // Still nothing: they have to sign in to Plex first.
    expect([...seerr.log, ...plex.log], isEmpty);
    await tapOn(tester, find.text('Sign in with Plex'));
    await _settle(tester);
    expect(opened.single.host, 'app.plex.tv');
    expect(seerr.log, ['check', 'sign in with secret']);
    expect(find.text('Signed in as Ann at Plex'), findsOneWidget);
  });

  testDesktop('asks the same again when the address changes', (tester) async {
    await signIn(tester);
    seerr.log.clear();
    it.api.serverList = [serverWith(seerrAddress: _elsewhere, seq: 101)];
    await it.session.reload();
    await tester.pumpAndSettle();
    expect(find.text(_elsewhere), findsOneWidget);
    expect(yes, findsOneWidget);
    expect(
      find.textContaining('your entire Plex account', findRichText: true),
      findsOneWidget,
    );
    expect(seerr.log, isEmpty);
    expect(kept.saved, isNull);
  });

  testDesktop('nobody agrees to an address that is hidden', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await openPage(tester);
    expect(find.text(_there), findsNothing);
    expect(isEnabled(tester, 'I trust them, continue'), isFalse);
    await tapOn(tester, find.text('Show anyway'));
    expect(find.text(_there), findsOneWidget);
    expect(isEnabled(tester, 'I trust them, continue'), isTrue);
  });

  testDesktop('is only there with a Seerr and the switch', (tester) async {
    it.settings.triesNext = false;
    await it.open(tester);
    expect(find.text('Requests on Plex'), findsNothing);
    it.settings.triesNext = true;
    it.api.serverList = [serverWith(seq: 101)];
    await it.session.reload();
    await tester.pumpAndSettle();
    expect(find.text('Requests on Plex'), findsNothing);
  });

  testDesktop('asks for a film', (tester) async {
    await search(tester);
    expect(seerr.log.last, 'search film');
    expect(find.text('On the Plex server'), findsOneWidget);
    expect(find.text('Request'), findsOneWidget);
    await tapOn(tester, find.text('Request'));
    expect(seerr.log.last, 'ask for A Film []');
    expect(
      find.text('You asked for A Film. Someone has to approve it first.'),
      findsOneWidget,
    );
    expect(find.text('Asked for'), findsOneWidget);
    expect(find.text('Request'), findsNothing);
  });

  testDesktop('asks for the seasons that are missing', (tester) async {
    seerr.approves = true;
    await search(tester);
    await tapOn(tester, find.text('Choose seasons'));
    await tapOn(tester, find.text('Season 1'));
    await tapOn(tester, find.text('Season 3'));
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Request'),
      ),
    );
    expect(seerr.log.last, 'ask for A Series [3]');
    expect(
      find.text('A Series was approved and is on its way.'),
      findsOneWidget,
    );
  });

  testDesktop('says why a request was refused', (tester) async {
    await search(tester);
    seerr.refusal = const SeerrProblem('Too many.');
    await tapOn(tester, find.text('Request'));
    expect(find.text('Too many.'), findsOneWidget);
    expect(find.text('Request'), findsOneWidget);
  });

  testDesktop('lists requests and takes one back', (tester) async {
    MediaRequest one(int id, Progress progress, {bool isFilm = true}) => (
      id: id,
      isFilm: isFilm,
      titleId: id,
      seasons: isFilm ? [] : [1, 2],
      progress: progress,
    );
    seerr.asked = [
      one(1, Progress.waiting, isFilm: false),
      one(2, Progress.there),
    ];
    await signIn(tester);
    await tapOn(tester, find.text('My requests'));
    expect(find.text('Show 1'), findsOneWidget);
    expect(find.text('Seasons 1, 2'), findsOneWidget);
    expect(find.text('Film 2'), findsOneWidget);
    expect(find.text('Ready on the Plex server'), findsOneWidget);
    await tapOn(tester, find.text('Take back'));
    expect(seerr.log.last, 'take back 1');
    expect(find.text('Show 1'), findsNothing);
  });

  testDesktop('says why Seerr lets nobody in, and signs out', (tester) async {
    seerr.refusal = const SeerrProblem('No access.');
    await signIn(tester);
    expect(find.text('No access.'), findsOneWidget);
    seerr.refusal = null;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('Signed in as Ann at Plex'), findsOneWidget);
    await tapOn(tester, find.text('Sign out'));
    expect(find.textContaining('Seerr keeps the token'), findsOneWidget);
    await tapOn(tester, find.widgetWithText(FilledButton, 'Sign out'));
    expect(yes, findsOneWidget);
    expect(seerr.log.last, 'sign out');
    expect((it.plex!.isSignedIn, kept.saved), (false, null));
  });

  testDesktop('signing out of Null9 takes both sign-ins along', (tester) async {
    await signIn(tester);
    expect(kept.saved, contains(_there));
    await it.app.signOut();
    await tester.pumpAndSettle();
    expect((it.plex!.isSignedIn, kept.saved), (false, null));
    expect(seerr.log.last, 'sign out');
  });

  testWidgets('fits a phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await signIn(tester, size: phone);
    await tester.enterText(field('Film or series'), 'film');
    await tapOn(tester, find.widgetWithText(FilledButton, 'Search'));
    await tester.scrollUntilVisible(
      find.text('Choose seasons'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(RequestsView),
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axis == Axis.vertical,
            ),
          )
          .first,
    );
    await tapOn(tester, find.text('Choose seasons'));
    expect(find.text('Season 1'), findsOneWidget);
    expect(find.byType(RequestsView), findsOneWidget);
  });
}
