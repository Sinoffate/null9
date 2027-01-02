import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:null9/incidents/incident.dart';
import 'package:null9/tabletop/dice.dart';
import 'package:null9/tabletop/turns.dart';
import 'package:null9/files/file_source.dart';
import 'package:null9/forms/channel_form.dart';
import 'package:null9/friends/friends.dart';
import 'package:null9/api/host_info.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/check_room.dart';
import 'package:null9/files/shared_filter.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/celebrations/celebration.dart';
import 'package:null9/games_in_common/models.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/game_servers/game_server.dart';
import 'package:null9/free_times/free_times.dart';
import 'package:null9/game_votes/game_vote.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/health/machine_health.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/direct/direct_api.dart';
import 'package:null9/permissions/http_permission_api.dart' show Ask;
import 'package:null9/own_login/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/predictions/prediction.dart';
import 'package:null9/sound_packs/sound_pack.dart';
import 'package:null9/theme/theme_file.dart';
import 'package:null9/status/person_status.dart';
import 'package:null9/rounds/round.dart';
import 'package:null9/teams/team_models.dart';
import 'package:null9/timer/call_timer.dart';
import 'package:null9/two_factor/models.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/server_version.dart';
import 'package:null9/watch_together/shared_video.dart';
import 'package:null9/welcome/models.dart';

import 'package:null9/ai/models.dart';

import 'ai/fake_ai_api.dart';
import 'fake_card_reader.dart';
import 'badges/fake_badge_api.dart';
import 'celebrations/fake_celebration_api.dart';
import 'game_shelf/fake_shelf_api.dart';
import 'guests/fake_guest_api.dart';

import 'permissions/fake_permission_api.dart';
import 'reports/fake_report_api.dart';
import 'game_news/fake_game_news_api.dart';
import 'tournaments/fake_tournament_api.dart';
import 'incidents/fake_incident_api.dart';
import 'tasks/fake_task_api.dart';

/// Mentions only count with an id like the ones that the server makes.
const benId = '0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01';

/// A poll as [FakeNull9Api] keeps it.
class FakePoll {
  FakePoll(this.question, this.asked)
    : endsAt = DateTime.now().add(Duration(minutes: asked.minutes)),
      votes = [for (final _ in asked.answers) []];

  final String question;
  final NewPoll asked;
  DateTime endsAt;
  bool isEnded = false;

  /// Who chose each answer.
  final List<List<String>> votes;
}

/// A vote on a game night as [FakeNull9Api] keeps it.
class FakeGameVote {
  FakeGameVote(this.asked)
    : channelId = asked.channelId,
      games = [for (final _ in asked.games) []],
      times = [for (final _ in asked.times) []];

  final NewGameVote asked;
  VoteState state = VoteState.open;
  NoEventReason? reason;
  VoteTie? tie;
  int? game, time;
  String? channelId, eventId;

  /// Who chose each.
  final List<List<String>> games, times;
}

class FakeDecision {
  FakeDecision({
    required this.seq,
    required this.channelId,
    required this.messageId,
    required this.by,
    required this.byName,
    required this.at,
  });

  final int seq;
  final String channelId;
  final String by;
  final String byName;
  final DateTime at;

  /// Null once it is deleted.
  String? messageId;
  String line = '';
  String? replacedBy;

  String get id => 'd$seq';
  DecisionMark get mark => DecisionMark(
    id: id,
    line: line,
    markedBy: by,
    markedByName: byName,
    replacedBy: replacedBy,
  );
}

/// How a log calls what shows that it is the person.
String said(Identity who) => switch (who) {
  Password(:final text) => text,
  FreshSignIn(:final login) => switch (login.toJson()['ticket']) {
    final ticket? => 'ticket $ticket',
    null => 'a login',
  },
};

/// A Null9 server in memory, as one person sees it.
class FakeNull9Api implements Null9Api, PartialFileSource {
  @override
  String? token;
  @override
  void Function(ApiProblem why)? onSignedOut;

  /// Why the server takes the token no more. Null while it does.
  ApiProblem? ended;

  @override
  late final FakePermissionApi permissions = FakePermissionApi(this);
  @override
  late final FakeGuestApi guests = FakeGuestApi(this);

  @override
  late final FakeBadgeApi badges = FakeBadgeApi(this);

  @override
  late final FakeCelebrationApi celebrations = FakeCelebrationApi(this);

  @override
  late final FakeShelfApi shelf = FakeShelfApi(this);

  /// A server that is older than private messages, unless a test says otherwise.
  Ask askDirect = (method, path, {body, query}) async =>
      throw const ApiException(ApiProblem.notFound, 'There is nothing here.');
  SendBytes sendDirect = (method, path, bytes) async =>
      throw const ApiException(ApiProblem.notFound, 'There is nothing here.');
  @override
  late final DirectApi direct = DirectApi(
    (method, path, {body, query}) =>
        askDirect(method, path, body: body, query: query),
    (method, path, bytes) => sendDirect(method, path, bytes),
  );

  @override
  late final FakeReportApi reports = FakeReportApi(this);

  @override
  late final FakeTournamentApi tournaments = FakeTournamentApi(this);

  @override
  late final FakeTaskApi tasks = FakeTaskApi(this);

  @override
  late final FakeIncidentApi incidents = FakeIncidentApi(this);

  @override
  late final FakeAiApi ai = FakeAiApi(this);

  @override
  late final FakeGameNewsApi gameNews = FakeGameNewsApi(this);

  static const ann = Account(
    id: 'ann',
    username: 'ann',
    displayName: 'Ann',
    isAdmin: true,
  );
  static const everything = {
    'view_channel',
    'send_messages',
    'attach_files',
    'add_reactions',
    'manage_messages',
    'connect',
    'speak',
    'share_screen',
  };

  Account account = ann;
  HostInfo host = const HostInfo(
    name: 'Ann',
    contact: 'ann@example.org',
    youngestAge: 16,
  );
  List<ServerDetails> serverList = [
    const ServerDetails(
      maxFileBytes: 25000000,
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      permissions: {'create_invites'},
      hasDice: true,
      hasStreamReactions: true,
      hasPredictions: true,
      hasVideos: true,
      channels: [
        Channel(
          id: 'workshop',
          name: 'Workshop',
          kind: ChannelKind.voice,
          permissions: everything,
        ),
        Channel(
          id: 'netcode',
          name: 'netcode',
          kind: ChannelKind.text,
          topic: 'Voice path, packet loss and delay',
          permissions: everything,
        ),
        Channel(
          id: 'releases',
          name: 'releases',
          kind: ChannelKind.text,
          permissions: {'view_channel'},
        ),
      ],
    ),
  ];

  /// A second voice channel beside Workshop.
  void addLounge({Set<String> permissions = everything}) {
    final server = serverList.first;
    serverList = [
      server.withChannels([
        ...server.channels,
        Channel(
          id: 'lounge',
          name: 'Lounge',
          kind: ChannelKind.voice,
          permissions: permissions,
        ),
      ]),
    ];
  }

  List<Member> memberList = const [
    Member(id: 'ann', username: 'ann', displayName: 'Ann'),
    Member(id: benId, username: 'ben', displayName: 'Ben'),
  ];

  /// Of a server that has others than [memberList].
  final membersOn = <String, List<Member>>{};
  final List<Message> posted = [];
  final List<String> log = [];

  /// Thrown by every request while it is set.
  ApiException? failure;

  /// Thrown when joining a call while it is set.
  ApiException? callFailure;

  /// Holds back every page of messages until it completes.
  Completer<void>? holdPages;

  /// Holds back the way into a call until it completes.
  Completer<void>? holdCall;

  /// Holds back every answer about a server until it completes.
  Completer<void>? holdServers;

  /// Holds back every list of members until it completes.
  Completer<void>? holdMembers;
  int pageSize = 50;
  int seq = 100;
  CallGrant grant = CallGrant(
    url: 'wss://calls.example',
    token: callToken('${ann.id}:1'),
  );

  /// Looks like a token for the call server that was given to [identity].
  static String callToken(String identity) =>
      'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': identity})))}.x';

  /// Puts a message in the history, as if someone had sent it.
  Message post(
    String channelId,
    String body, {
    String by = benId,
    String? nonce,
    String? root,
    List<SharedFile> files = const [],
    DiceRoll? roll,
    NewPoll? poll,
    List<LinkPreview> previews = const [],
    List<AskedDay>? freeTimes,
    NewGameVote? gameVote,
    FilledForm? form,
    WriteUp? writeUp,
    bool isInTimeline = false,
    Celebration? celebration,
    AiState? aiState,
    GamePost? news,
  }) {
    if (gameVote != null) {
      votesOnGames['m${seq + 1}'] = FakeGameVote(gameVote);
      body = 'Game night vote.\n\nUpdate Null9 to vote.';
    }
    if (freeTimes != null) {
      _asked['m${seq + 1}'] = (title: body, days: freeTimes);
      body = 'When are you free? $body\n\nUpdate Null9 to answer.';
    }
    if (poll != null) {
      _polls['m${seq + 1}'] = FakePoll(body, poll);
      body = '$body\n\nUpdate Null9 to vote.';
    }
    final names = {
      ...?emojiList?.byName.map((name, one) => MapEntry(name, one.id)),
    };
    final message = Message(
      id: 'm${++seq}',
      channelId: channelId,
      seq: seq,
      authorId: news == null && celebration == null ? by : deletedAccountId,
      authorName: news != null
          ? 'Game news'
          : celebration != null
          ? 'nullHybrid'
          : memberList.firstWhere((m) => m.id == by).displayName,
      body: body,
      nonce: nonce ?? 'n$seq',
      createdAt: DateTime(2026, 12, 26, 14).add(Duration(seconds: seq)),
      threadRootId: root,
      files: files,
      roll: roll,
      previews: previews,
      poll: _pollOf('m$seq'),
      freeTimes: freeTimesOf('m$seq'),
      gameVote: gameVoteOf('m$seq'),
      form: form,
      celebration: celebration,
      aiState: aiState,
      news: news,
      kind: news != null
          ? MessageKind.gameNews
          : celebration != null
          ? MessageKind.celebration
          : MessageKind.person,
      emoji: {
        for (final MapEntry(key: name, value: id) in names.entries)
          if (body.toLowerCase().contains(':$name:')) name: id,
      },
      writeUp: writeUp,
      isInTimeline: isInTimeline,
    );
    posted.add(message);
    if (root != null) {
      final at = posted.indexWhere((m) => m.id == root);
      posted[at] = posted[at].withReply(message);
    }
    return message;
  }

  void check(String what) => _check(what);

  /// What one request is refused with, by how it stands in the log.
  final Map<String, ApiException> failures = {};

  void _check(String what) {
    log.add(what);
    if (failures[what] case final failure?) throw failure;
    if (failure case final failure?) {
      if (failure.isSignedOut || failure.problem == ApiProblem.resting) {
        onSignedOut?.call(failure.problem);
      }
      throw failure;
    }
  }

  Future<MessagePage> _page(
    Iterable<Message> all,
    int? before,
    int? after,
  ) async {
    final found = [
      for (final message in all)
        if (message.seq < (before ?? 1 << 40) && message.seq > (after ?? 0))
          message,
    ];
    final hasMore = found.length > pageSize;
    final page = !hasMore
        ? found
        : after != null
        ? found.sublist(0, pageSize)
        : found.sublist(found.length - pageSize);
    await holdPages?.future;
    return MessagePage(page, hasMore: hasMore);
  }

  @override
  Future<SignedIn> signIn({
    required String username,
    required String password,
    Proof? proof,
  }) async {
    _check('sign in $username');
    if (signInFailure case final failure?) throw failure;
    _checkProof(proof);
    return SignedIn(account, 'token-of-$username');
  }

  /// The second step at sign-in. This code is always right.
  bool twoFactorOn = false;
  static const rightCode = '123456';
  static const recoveryCodeList = [
    'abcd-efgh-2345-mnop',
    'bcde-fghi-3456-nopq',
  ];
  int recoveryCodesLeft = 8;

  /// Whether the server knows security keys, and those of the account.
  bool knowsKeys = false;
  final List<SecurityKey> securityKeys = [];

  /// The same for smart cards. The one that [FakeCardReader] has is the first.
  bool knowsCards = false;
  final List<SecurityKey> cards = [];

  /// The name that the server says its keys are for.
  String keyName = 'voice.example.org';
  int _challenges = 0;

  /// What a key is asked for now. Every answer to it is right.
  String get challengeId => 'challenge-$_challenges';

  /// Thrown for the requests about the second step only.
  ApiException? twoFactorFailure;

  bool get _hasSecondStep =>
      twoFactorOn || securityKeys.isNotEmpty || cards.isNotEmpty;

  void _checkCode(String code) {
    if (twoFactorFailure case final failure?) throw failure;
    if (code != rightCode) {
      throw const ApiException(ApiProblem.codeWrong, 'Wrong code.');
    }
  }

  void _checkProof(Proof? proof) {
    if (!_hasSecondStep) return;
    if (twoFactorFailure case final failure?) throw failure;
    switch (proof) {
      case CodeProof(:final code):
        _checkCode(code);
      case KeyProof(:final challengeId):
        final isRight = challengeId == this.challengeId;
        _challenges++;
        if (!isRight) throw const ApiException(ApiProblem.keyWrong, 'Wrong.');
      case CardProof(:final challengeId):
        final isRight = challengeId == this.challengeId;
        _challenges++;
        if (!isRight) throw const ApiException(ApiProblem.cardWrong, 'Wrong.');
      case null:
        _challenges++;
        throw ApiException(
          ApiProblem.codeNeeded,
          'Update Null9.',
          secondStep: knowsKeys || knowsCards
              ? SecondStep(
                  hasApp: twoFactorOn,
                  key: securityKeys.isEmpty
                      ? null
                      : KeyChallenge(challengeId, {
                          'rpId': keyName,
                          'challenge': 'AAECAwQFBgcICQoLDA0ODw',
                          'allowCredentials': [
                            {'type': 'public-key', 'id': 'AQID'},
                          ],
                        }),
                  card: cards.isEmpty ? null : _cardChallenge,
                )
              : null,
        );
    }
  }

  CardChallenge get _cardChallenge => CardChallenge(
    id: challengeId,
    host: keyName,
    accountId: '00000000-0000-0000-0000-000000000001',
    challenge: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8',
    keys: {
      for (final (i, card) in cards.indexed) FakeCardReader.hashOf(i): card.id,
    },
  );

  /// Empty if there was a second step already.
  List<String> _codesFor({required bool isFirst}) =>
      isFirst ? recoveryCodeList : const [];

  @override
  Future<TwoFactorStatus> twoFactor() async {
    if (twoFactorFailure case final failure?) throw failure;
    return TwoFactorStatus(
      isAvailable: true,
      isOn: _hasSecondStep,
      recoveryCodesLeft: _hasSecondStep ? recoveryCodesLeft : 0,
      hasApp: twoFactorOn,
      canAddKeys: knowsKeys,
      keys: [...securityKeys],
      canAddCards: knowsCards,
      cards: [...cards],
    );
  }

  @override
  Future<AuthenticatorKey> startTwoFactor(Identity who, {Proof? proof}) async {
    _check('start two-factor with ${said(who)}');
    _checkProof(proof);
    return AuthenticatorKey('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567');
  }

  @override
  Future<List<String>> confirmTwoFactor(
    String code, {
    required bool signOutOthers,
  }) async {
    _check('confirm two-factor with $code, others out: $signOutOthers');
    _checkCode(code);
    final codes = _codesFor(isFirst: !_hasSecondStep);
    twoFactorOn = true;
    return codes;
  }

  @override
  Future<List<String>> newRecoveryCodes(Identity who, {Proof? proof}) async {
    _check('new recovery codes with ${said(who)}');
    _checkProof(proof);
    recoveryCodesLeft = 8;
    return recoveryCodeList;
  }

  @override
  Future<void> turnOffTwoFactor(Identity who, {Proof? proof}) async {
    _check('turn off two-factor with ${said(who)}');
    _checkProof(proof);
    twoFactorOn = false;
    securityKeys.clear();
    cards.clear();
  }

  @override
  Future<void> removeAuthenticatorApp(Identity who, {Proof? proof}) async {
    _check('remove the app with ${said(who)}');
    _checkProof(proof);
    twoFactorOn = false;
  }

  @override
  Future<KeyChallenge> startSecurityKey(Identity who, {Proof? proof}) async {
    _check('start a key with ${said(who)}');
    _checkProof(proof);
    _challenges++;
    return KeyChallenge(challengeId, {
      'rp': {'id': keyName, 'name': 'Null9'},
      'user': {'id': 'AQID', 'name': 'ann', 'displayName': 'Ann'},
      'challenge': 'AAECAwQFBgcICQoLDA0ODw',
      'pubKeyCredParams': [
        {'type': 'public-key', 'alg': -7},
      ],
    });
  }

  @override
  Future<List<String>> confirmSecurityKey(
    KeyProof answer, {
    required String name,
    required bool signOutOthers,
  }) async {
    _check('add the key $name, others out: $signOutOthers');
    if (answer.challengeId != challengeId) {
      throw const ApiException(ApiProblem.keyWrong, 'Wrong.');
    }
    final codes = _codesFor(isFirst: !_hasSecondStep);
    securityKeys.add(
      SecurityKey(
        id: 'k${securityKeys.length}',
        name: name,
        addedAt: DateTime(2026, 12, 29),
      ),
    );
    return codes;
  }

  @override
  Future<void> removeSecurityKey(
    String keyId,
    Identity who, {
    Proof? proof,
  }) async {
    _check('remove the key $keyId with ${said(who)}');
    _checkProof(proof);
    securityKeys.removeWhere((key) => key.id == keyId);
  }

  @override
  Future<CardChallenge> startCard(Identity who, {Proof? proof}) async {
    _check('start a card with ${said(who)}');
    _checkProof(proof);
    _challenges++;
    return _cardChallenge;
  }

  @override
  Future<List<String>> confirmCard(
    NewCard answer, {
    required String name,
    required bool signOutOthers,
  }) async {
    _check('add the card $name, others out: $signOutOthers');
    if (answer.challengeId != challengeId) {
      throw const ApiException(ApiProblem.cardWrong, 'Wrong.');
    }
    final codes = _codesFor(isFirst: !_hasSecondStep);
    cards.add(
      SecurityKey(
        id: 'c${cards.length}',
        name: name,
        addedAt: DateTime(2026, 12, 29),
      ),
    );
    return codes;
  }

  @override
  Future<void> removeCard(String cardId, Identity who, {Proof? proof}) async {
    _check('remove the card $cardId with ${said(who)}');
    _checkProof(proof);
    cards.removeWhere((card) => card.id == cardId);
  }

  @override
  Future<SignedIn> setUp({
    required String code,
    required String username,
    required String password,
    String? displayName,
  }) async {
    _check('set up with $code for $username as $displayName, $password');
    return SignedIn(account, 'token-of-$username');
  }

  @override
  Future<SignedIn> register({
    required String invite,
    required String username,
    required String password,
    String? displayName,
  }) async {
    _check('register $username as $displayName with $invite');
    return SignedIn(account, 'token-of-$username');
  }

  @override
  Future<StartedLogin> startLogin(
    String secretHash,
    WayBack back, {
    Newcomer? newcomer,
  }) async {
    _check(
      'start a login${newcomer == null ? '' : ' for ${newcomer.toJson()}'}',
    );
    _failLogin();
    return startedLogin;
  }

  /// Where the browser goes.
  StartedLogin startedLogin = StartedLogin(
    'attempt',
    Uri.parse('https://login.example.org/authorize?state=1'),
  );

  /// What goes wrong with the password at sign-in, and with nothing else.
  ApiException? signInFailure;

  /// What goes wrong with the next requests about the login service, one each.
  final loginFailures = <ApiException>[];

  void _failLogin() {
    if (loginFailures.isNotEmpty) throw loginFailures.removeAt(0);
  }

  @override
  Future<SignedIn> signInWithLogin(
    FinishedLogin login, {
    Newcomer? newcomer,
    String? code,
    Proof? proof,
  }) async {
    _check(
      'sign in with ${said(FreshSignIn(login))}'
      '${newcomer == null ? '' : ' as ${newcomer.username}'}'
      '${code == null ? '' : ' and $code'}'
      '${proof == null ? '' : ' and ${proof.toJson()}'}',
    );
    _failLogin();
    return SignedIn(account, 'token of the login');
  }

  @override
  Future<StartedLogin> startOwnLogin(
    String secretHash,
    WayBack back,
    LoginAim aim,
  ) async {
    _check('start a login to ${aim.toJson()}');
    _failLogin();
    return startedLogin;
  }

  @override
  Future<void> confirmLogin(FinishedLogin login, LoginAim aim) async {
    _check('confirm ${aim.toJson()} with ${said(FreshSignIn(login))}');
    _failLogin();
  }

  @override
  Future<String> tieAccount(
    FinishedLogin login, {
    required String password,
    Proof? proof,
  }) async {
    _check('tie with $password and ${said(FreshSignIn(login))}');
    onTie?.call();
    _failLogin();
    return 'token of the tie';
  }

  /// Runs before the server answers that the account is tied.
  void Function()? onTie;
  OwnLogin? own;
  List<TiedAccount>? tied;

  @override
  Future<OwnLogin?> ownLogin() async {
    _check('own login');
    return own;
  }

  @override
  Future<List<TiedAccount>?> tiedAccounts() async {
    _check('tied accounts');
    return tied;
  }

  @override
  Future<void> signOut() async {
    _check('sign out');
    await onSignOut?.call();
  }

  /// Runs before the server answers that the session is over.
  Future<void> Function()? onSignOut;

  @override
  Future<Account> me() async {
    _check('me');
    if (ended case final why?) {
      onSignedOut?.call(why);
      throw ApiException(why, 'The session is over.');
    }
    return account;
  }

  /// The files behind the ids of pictures.
  final Map<String, Uint8List> pictures = {};

  /// What people say about themselves.
  final Map<String, String> abouts = {};

  /// The samples behind the ids of join sounds.
  final Map<String, Uint8List> joinSounds = {};

  @override
  Future<Account> setJoinSound(Uint8List sound) async {
    _check('set join sound');
    final id = 'sound-${joinSounds.length}';
    joinSounds[id] = sound;
    return _changeMe(picture: account.picture, joinSound: () => id);
  }

  @override
  Future<Account> removeJoinSound() async {
    _check('remove join sound');
    return _changeMe(picture: account.picture, joinSound: () => null);
  }

  /// The files behind the ids of banners.
  final Map<String, Uint8List> banners = {};

  @override
  Future<Account> setLook({
    required String? nameEffect,
    required String? frame,
  }) async {
    _check('set look $nameEffect, $frame');
    return _changeMe(picture: account.picture, look: () => (nameEffect, frame));
  }

  @override
  Future<Account> setBanner(Uint8List banner) async {
    _check('set banner');
    final id = 'banner-${banners.length}';
    banners[id] = banner;
    return _changeMe(picture: account.picture, banner: () => id);
  }

  @override
  Future<Account> removeBanner() async {
    _check('remove banner');
    return _changeMe(picture: account.picture, banner: () => null);
  }

  @override
  Future<Uint8List> readBanner(String bannerId) async {
    _check('banner $bannerId');
    return banners[bannerId] ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  @override
  Future<Uint8List> readJoinSound(String soundId) async {
    _check('join sound $soundId');
    return joinSounds[soundId] ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  Account _changeMe({
    String? displayName,
    String? about,
    String? picture,
    String? Function()? joinSound,
    PersonStatus? status,
    (String?, String?) Function()? look,
    String? Function()? banner,
    bool? sharesGames,
  }) => account = Account(
    id: account.id,
    username: account.username,
    displayName: displayName ?? account.displayName,
    isAdmin: account.isAdmin,
    about: about ?? account.about,
    picture: picture,
    joinSound: joinSound == null ? account.joinSound : joinSound(),
    hasJoinSounds: account.hasJoinSounds,
    status: status ?? account.status,
    hasStatuses: account.hasStatuses,
    nameEffect: look == null ? account.nameEffect : look().$1,
    frame: look == null ? account.frame : look().$2,
    banner: banner == null ? account.banner : banner(),
    hasLooks: account.hasLooks,
    sharesGames: sharesGames ?? account.sharesGames,
  );

  /// Every status that was sent, in order.
  final List<PersonStatus> statuses = [];

  @override
  Future<Account> setStatus(PersonStatus status) async {
    _check('set status');
    statuses.add(status);
    return _changeMe(picture: account.picture, status: status);
  }

  /// What each person shares, by their id. Someone without any shares nothing.
  final Map<String, List<SharedGame>> gamesOf = {};

  @override
  Future<List<SharedGame>> myGames() async {
    _check('my games');
    return [...?gamesOf[account.id]];
  }

  @override
  Future<void> changeMyGames({
    List<SharedGame> add = const [],
    List<String> remove = const [],
  }) async {
    final (names, removed) = (add.map((game) => game.name), remove);
    _check('share games +${names.join(',')} -${removed.join(',')}');
    gamesOf[account.id] = [
      for (final game in gamesOf[account.id] ?? const <SharedGame>[])
        if (!remove.contains(game.name)) game,
      ...add,
    ];
    _changeMe(
      picture: account.picture,
      sharesGames: gamesOf[account.id]!.isNotEmpty,
    );
  }

  @override
  Future<void> stopSharingGames() async {
    _check('stop sharing games');
    gamesOf.remove(account.id);
    _changeMe(picture: account.picture, sharesGames: false);
  }

  @override
  Future<GameComparison> compareGames(
    String serverId,
    Set<String> userIds,
  ) async {
    _check('compare games with ${userIds.join(',')} on $serverId');
    final people = {account.id, ...userIds};
    bool shares(String id) => gamesOf[id]?.isNotEmpty ?? false;
    if (!shares(account.id)) {
      throw const ApiException(
        ApiProblem.conflict,
        'Share your own games first.',
      );
    }
    final owners = <String, Set<String>>{};
    for (final id in people) {
      for (final game in gamesOf[id] ?? const <SharedGame>[]) {
        (owners[game.name] ??= {}).add(id);
      }
    }
    return GameComparison(
      games: [
        for (final MapEntry(key: name, value: userIds) in owners.entries)
          if (userIds.length > 1) (name: name, userIds: userIds),
      ],
      notSharing: {...people.where((id) => !shares(id))},
    );
  }

  @override
  Future<Account> updateMe({String? displayName, String? about}) async {
    _check('call me $displayName, $about');
    return _changeMe(
      displayName: displayName,
      about: about,
      picture: account.picture,
    );
  }

  @override
  Future<Account> setPicture(Uint8List picture) async {
    _check('set picture');
    final id = 'own-${pictures.length}';
    pictures[id] = picture;
    return _changeMe(picture: id);
  }

  @override
  Future<Account> removePicture() async {
    _check('remove picture');
    return _changeMe();
  }

  @override
  Future<Profile> profile(String userId) async {
    _check('profile $userId');
    final member = memberList.firstWhere((member) => member.id == userId);
    return Profile(username: member.username, about: abouts[userId] ?? '');
  }

  @override
  Future<Uint8List> readPicture(String pictureId) async {
    _check('picture $pictureId');
    return pictures[pictureId] ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  /// Null for a server that is too old to have any.
  EmojiList? emojiList = EmojiList(const [], maxBytes: 1000000);
  final Map<String, Uint8List> emojiFiles = {};

  /// Adds one as if someone had done it.
  ServerEmoji putEmoji(String name, Uint8List picture, {String by = 'ann'}) {
    final emoji = ServerEmoji(
      id: 'e${emojiFiles.length + 1}',
      name: name,
      size: picture.length,
      addedBy: by,
      addedAt: DateTime(2026, 12, 3),
    );
    emojiFiles[emoji.id] = picture;
    _setEmoji([...emojiList!.all, emoji]);
    return emoji;
  }

  void _setEmoji(List<ServerEmoji> all) => emojiList = EmojiList(
    all..sort((a, b) => a.name.compareTo(b.name)),
    maxBytes: emojiList!.maxBytes,
  );

  @override
  Future<EmojiList?> serverEmoji(String serverId) async {
    _check('emoji of $serverId');
    return emojiList;
  }

  @override
  Future<ServerEmoji> addEmoji(
    String serverId,
    String name,
    Uint8List picture,
  ) async {
    _check('add emoji $name to $serverId');
    return putEmoji(name, picture, by: account.id);
  }

  @override
  Future<void> renameEmoji(String serverId, String emojiId, String name) async {
    _check('rename emoji $emojiId $name');
    _setEmoji([
      for (final one in emojiList!.all)
        one.id == emojiId
            ? ServerEmoji(
                id: one.id,
                name: name,
                size: one.size,
                addedBy: one.addedBy,
                addedAt: one.addedAt,
              )
            : one,
    ]);
  }

  @override
  Future<void> removeEmoji(String serverId, String emojiId) async {
    _check('remove emoji $emojiId');
    _setEmoji([
      for (final one in emojiList!.all)
        if (one.id != emojiId) one,
    ]);
  }

  GifList? gifList = GifList(const [], maxBytes: 1000000);
  final Map<String, Uint8List> gifFiles = {};

  /// Adds one as if someone had done it.
  ServerGif putGif(String name, Uint8List gif, {String by = 'ann'}) {
    final added = ServerGif(
      id: 'g${gifFiles.length + 1}',
      name: name,
      size: gif.length,
      addedBy: by,
      addedAt: DateTime(2026, 12, 3),
    );
    gifFiles[added.id] = gif;
    _setGifs([added, ...gifList!.all]);
    return added;
  }

  void _setGifs(List<ServerGif> all) =>
      gifList = GifList(all, maxBytes: gifList!.maxBytes);

  @override
  Future<GifList?> serverGifs(String serverId) async {
    _check('gifs of $serverId');
    return gifList;
  }

  @override
  Future<ServerGif> addGif(String serverId, String name, Uint8List gif) async {
    _check('add gif $name to $serverId');
    return putGif(name, gif, by: account.id);
  }

  @override
  Future<void> renameGif(String serverId, String gifId, String name) async {
    _check('rename gif $gifId $name');
    _setGifs([
      for (final one in gifList!.all)
        one.id == gifId
            ? ServerGif(
                id: one.id,
                name: name,
                size: one.size,
                addedBy: one.addedBy,
                addedAt: one.addedAt,
              )
            : one,
    ]);
  }

  @override
  Future<void> removeGif(String serverId, String gifId) async {
    _check('remove gif $gifId');
    _setGifs([
      for (final one in gifList!.all)
        if (one.id != gifId) one,
    ]);
  }

  @override
  Future<Uint8List> readGif(String gifId) async {
    _check('read gif $gifId');
    return gifFiles[gifId]!;
  }

  @override
  Future<String> shareGif(String channelId, String gifId) async {
    _check('share gif $gifId in $channelId');
    final id = 'f${++seq}';
    final gif = gifList!.all.firstWhere((one) => one.id == gifId);
    announced[id] = SharedFile(id: id, name: '${gif.name}.gif', size: gif.size);
    contents[id] = gifFiles[gifId]!;
    return id;
  }

  @override
  Future<Uint8List> readEmoji(String emojiId) async {
    _check('emoji picture $emojiId');
    return emojiFiles[emojiId] ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  /// Null for a server that is too old for this.
  Welcome? welcomeNow = const Welcome();

  @override
  Future<Welcome?> welcome(String serverId) async {
    _check('welcome of $serverId');
    return welcomeNow;
  }

  @override
  Future<void> setDailyMessage(
    String serverId, {
    required String heading,
    required String text,
    DateTime? endsAt,
  }) async {
    _check('write $heading, $text, $endsAt');
    welcomeNow = Welcome(
      message: DailyMessage(
        id: 'd${log.length}',
        heading: heading,
        text: text,
        authorName: account.displayName,
        createdAt: DateTime.now(),
        endsAt: endsAt,
      ),
    );
  }

  @override
  Future<void> removeDailyMessage(String serverId) async {
    _check('take the message down');
    welcomeNow = const Welcome();
  }

  @override
  Future<void> dailyMessageSeen(String serverId, String messageId) async {
    _check('seen $messageId');
  }

  /// Null for a server that is too old to keep any.
  List<ServerTheme>? themeList = [];
  final Map<String, Uint8List> themeFiles = {};

  @override
  Future<List<ServerTheme>?> serverThemes(String serverId) async {
    _check('themes of $serverId');
    return themeList;
  }

  @override
  Future<ServerTheme> shareTheme(String serverId, Uint8List theme) async {
    _check('share a theme on $serverId');
    final shared = ServerTheme(
      id: 't${themeFiles.length + 1}',
      name: readThemeHere(theme).name,
      sharedBy: account.id,
    );
    themeFiles[shared.id] = theme;
    themeList = [shared, ...themeList!];
    return shared;
  }

  @override
  Future<Uint8List> readServerTheme(
    String serverId,
    String themeId, {
    required int limit,
  }) async {
    _check('theme $themeId of $serverId');
    return themeFiles[themeId]!;
  }

  @override
  Future<void> removeServerTheme(String serverId, String themeId) async {
    _check('remove theme $themeId of $serverId');
    themeList = [...themeList!.where((theme) => theme.id != themeId)];
  }

  /// Null for a server that is too old to keep any.
  List<ServerSoundPack>? packList = [];
  final Map<String, Uint8List> packFiles = {};

  @override
  Future<List<ServerSoundPack>?> serverSoundPacks(String serverId) async {
    _check('sound packs of $serverId');
    return packList;
  }

  @override
  Future<ServerSoundPack> shareSoundPack(
    String serverId,
    Uint8List pack,
  ) async {
    _check('share a sound pack on $serverId');
    final shared = ServerSoundPack(
      id: 'p${packFiles.length + 1}',
      name: readSoundPackHere(pack).name,
      sharedBy: account.id,
    );
    packFiles[shared.id] = pack;
    packList = [shared, ...packList!];
    return shared;
  }

  @override
  Future<Uint8List> readServerSoundPack(
    String serverId,
    String packId, {
    required int limit,
  }) async {
    _check('sound pack $packId of $serverId');
    return packFiles[packId]!;
  }

  @override
  Future<void> removeServerSoundPack(String serverId, String packId) async {
    _check('remove sound pack $packId of $serverId');
    packList = [...packList!.where((pack) => pack.id != packId)];
  }

  @override
  Future<List<ServerSummary>> servers() async {
    _check('servers');
    return serverList;
  }

  @override
  Future<ServerDetails> server(String serverId) async {
    _check('server $serverId');
    final server = serverList.firstWhere((s) => s.id == serverId);
    await holdServers?.future;
    return server;
  }

  @override
  Future<List<Member>> members(String serverId) async {
    _check('members $serverId');
    await holdMembers?.future;
    return membersOn[serverId] ?? memberList;
  }

  /// Who can see a channel. Everyone, if a channel is not in it.
  final Map<String, Set<String>> viewerIds = {};

  @override
  Future<Set<String>> viewers(String channelId) async {
    _check('people $channelId');
    return viewerIds[channelId] ?? {for (final member in memberList) member.id};
  }

  @override
  Future<List<String>> moveIn(String serverId, Json moveIn) async {
    _check('move in $serverId');
    movedIn = moveIn;
    return [
      for (final (index, _) in (moveIn['roles'] as List).indexed)
        'moved-$index',
    ];
  }

  /// What was last moved in from an old server.
  Json? movedIn;

  @override
  Future<ServerSummary> createServer(String name, {Json? moveIn}) async {
    _check('create server $name');
    movedIn = moveIn;
    final roles = (moveIn?['roles'] as List? ?? const []).cast<Json>();
    final server = ServerDetails(
      id: 's-$name',
      name: name,
      seq: seq,
      ownerId: account.id,
      permissions: {...everything, 'create_invites', 'give_roles'},
      roles: [
        for (final (index, role) in roles.indexed)
          Role(
            id: 'made-$index',
            name: '${role['name']}',
            position: roles.length - index,
          ),
        const Role(id: 'made-everyone', name: 'everyone', position: 0),
      ],
    );
    serverList = [...serverList, server];
    return server;
  }

  /// Null as from an old server.
  ServerVersion? version = const ServerVersion(
    AppVersion(0, 3, 0),
    isReleased: true,
  );

  @override
  Future<ServerVersion?> serverVersion() async {
    _check('version');
    return version;
  }

  /// Null for a server from before it could say.
  MachineHealth? health;
  List<HealthRow> healthRows = const [];

  @override
  Future<MachineHealth?> machineHealth() async {
    _check('health');
    return health;
  }

  @override
  Future<List<HealthRow>> healthHistory() async {
    _check('health history');
    return healthRows;
  }

  /// Runs when the server is asked to update.
  void Function()? onUpdateServer;

  @override
  Future<void> updateServer(Identity who, {Proof? proof}) async {
    _check('update the server with ${said(who)}');
    _checkProof(proof);
    onUpdateServer?.call();
  }

  bool invitePage = true;

  @override
  Future<bool> hasInvitePage() async => invitePage;

  @override
  Future<HostInfo> about() async {
    _check('about');
    return host;
  }

  /// Runs before the server answers that the account is gone.
  void Function()? onDeleteAccount;

  /// Holds back that answer until it completes.
  Completer<void>? holdDeletion;

  @override
  Future<void> deleteAccount(Identity who, {Proof? proof}) async {
    log.add('delete account with ${said(who)}');
    onDeleteAccount?.call();
    await holdDeletion?.future;
    if (failure case final failure?) throw failure;
  }

  @override
  Future<void> handOver(
    String serverId,
    String userId,
    Identity who, {
    Proof? proof,
  }) async {
    _check('hand $serverId to $userId with ${said(who)}');
    _checkProof(proof);
    serverList = [
      for (final server in serverList)
        server.id == serverId
            ? ServerDetails(
                id: server.id,
                name: server.name,
                seq: server.seq,
                ownerId: userId,
                channels: server.channels,
              )
            : server,
    ];
  }

  @override
  Future<void> deleteServer(
    String serverId,
    Identity who, {
    Proof? proof,
  }) async {
    _check('delete server $serverId with ${said(who)}');
    _checkProof(proof);
    serverList = [
      for (final server in serverList)
        if (server.id != serverId) server,
    ];
  }

  @override
  Future<String> createInvite(
    String serverId, {
    required int maxUses,
    required int expiresInHours,
    String? roleId,
  }) async {
    _check(
      'invite to $serverId for $maxUses, $expiresInHours hours'
      '${roleId == null ? '' : ' as $roleId'}',
    );
    return 'c0de';
  }

  @override
  Future<String> acceptInvite(String code) async {
    _check('accept $code');
    serverList = [
      ...serverList,
      ServerDetails(id: 's2', name: 'Friday raids', seq: seq),
    ];
    return 's2';
  }

  @override
  Future<MessagePage> messages(
    String channelId, {
    int? before,
    int? after,
    int? limit,
  }) async {
    _check('messages $channelId');
    final all = posted.where(
      (m) => m.channelId == channelId && m.threadRootId == null,
    );
    return _page(
      limit == null || after != null ? all : all.take(limit),
      before,
      after,
    );
  }

  @override
  Future<MessagePage> replies(
    String rootId, {
    int? before,
    int? after,
    int? limit,
  }) async {
    _check('replies $rootId');
    return _page(posted.where((m) => m.threadRootId == rootId), before, after);
  }

  /// The threads that the person follows, by the message that started them.
  final Set<String> followed = {};
  final Map<String, int> threadReads = {};

  FollowedThread _thread(String rootId) {
    final replies = posted.where((m) => m.threadRootId == rootId);
    final fresh = replies.where(
      (m) => m.seq > (threadReads[rootId] ?? 0) && m.authorId != account.id,
    );
    return FollowedThread(
      root: posted.firstWhere((m) => m.id == rootId),
      lastSeq: replies.last.seq,
      unread: fresh.length,
      mentions: fresh.where((m) => m.mentions(account.id)).length,
    );
  }

  @override
  Future<ThreadPage> threads(String serverId, {int? before}) async {
    _check('threads $serverId');
    final all = [for (final id in followed) _thread(id)]
        .where((thread) => thread.lastSeq < (before ?? 1 << 40))
        .toList();
    all.sort((a, b) => b.lastSeq - a.lastSeq);
    return ThreadPage(
      all.take(pageSize).toList(),
      hasMore: all.length > pageSize,
    );
  }

  /// What a page of ended streams holds at most.
  int streamPage = 50;

  /// Whether the server is too old for streams.
  bool hasNoStreams = false;
  List<int>? serverKey = const [9];

  @override
  Future<StreamList> streams(String serverId, {int? before}) async {
    // Every load asks for them, so the log leaves them out.
    if (failure case final failure?) throw failure;
    if (hasNoStreams) {
      throw const ApiException(ApiProblem.notFound, 'That was not found.');
    }
    final all = posted.where((m) => m.isStream).toList().reversed;
    final ended = all
        .where((m) => m.streamEndedAt != null && m.seq < (before ?? 1 << 40))
        .toList();
    return StreamList(
      running: [...all.where((m) => m.streamEndedAt == null)],
      ended: ended.take(streamPage).toList(),
      hasMore: ended.length > streamPage,
    );
  }

  @override
  Future<StartedStream> startStream(
    String channelId, {
    required String title,
    required String nonce,
    bool tellFollowers = false,
    bool isPlanned = true,
  }) async {
    _check(
      'stream $title in $channelId${tellFollowers ? ', telling followers' : ''}'
      '${isPlanned ? '' : ', not the planned one'}',
    );
    final message = Message(
      id: 'stream-$nonce',
      channelId: channelId,
      seq: ++seq,
      authorId: account.id,
      authorName: account.displayName,
      body: title,
      nonce: nonce,
      createdAt: DateTime.now(),
      isStream: true,
    );
    posted.add(message);
    return StartedStream(message, serverKey: serverKey);
  }

  @override
  Future<void> endStream(String streamId) async => _check('end $streamId');

  @override
  Future<Message> startVideo(
    String channelId, {
    required String title,
    required String nonce,
    required String youtubeId,
    required Duration position,
    required bool viewersControl,
  }) async {
    _check(
      'video $title $youtubeId at ${position.inSeconds} s in $channelId'
      '${viewersControl ? '' : ', only for the starter'}',
    );
    final message = Message(
      id: 'video-$youtubeId',
      channelId: channelId,
      seq: ++seq,
      authorId: account.id,
      authorName: account.displayName,
      body: title,
      nonce: nonce,
      createdAt: DateTime.now(),
      isStream: true,
      videoFrom: 'youtube',
    );
    posted.add(message);
    return message;
  }

  /// The running videos by their id.
  final videoList = <String, SharedVideo>{};

  @override
  Future<SharedVideo> video(String videoId) async {
    _check('video $videoId');
    return videoList[videoId]!;
  }

  @override
  Future<SharedVideo> setPlayback(
    String videoId, {
    required int revision,
    required bool isPlaying,
    required Duration position,
  }) async {
    _check(
      '${isPlaying ? 'play' : 'pause'} $videoId at ${position.inSeconds} s',
    );
    final video = videoList[videoId]!;
    if (video.revision != revision) {
      throw const ApiException(ApiProblem.stale, 'Someone else was faster.');
    }
    return videoList[videoId] = SharedVideo(
      id: videoId,
      youtubeId: video.youtubeId,
      startedBy: video.startedBy,
      changedBy: account.id,
      viewersControl: video.viewersControl,
      isPlaying: isPlaying,
      position: position,
      movedAt: video.movedAt.add(const Duration(seconds: 1)),
      revision: revision + 1,
      viewers: video.viewers,
    );
  }

  @override
  Future<void> letViewersControl(
    String videoId, {
    required bool mayThey,
  }) async => _check('viewers control $videoId: $mayThey');

  /// By channel.
  final counterLists = <String, List<Counter>>{};

  /// Holds the answer to the next questions for counters back.
  Completer<void>? countersWait;

  @override
  Future<List<Counter>> counters(String channelId) async {
    _check('counters $channelId');
    final answer = counterLists[channelId] ?? const [];
    await countersWait?.future;
    return answer;
  }

  @override
  Future<Counter> addCounter(
    String channelId, {
    required String name,
    int number = 0,
  }) async {
    _check('add counter $name $number in $channelId');
    return Counter(id: 'counter-$name', name: name, number: number);
  }

  @override
  Future<void> count(String counterId, CounterStep step) async =>
      _check('count $counterId ${step.name}');

  @override
  Future<void> changeCounter(
    String counterId, {
    String? name,
    int? number,
  }) async => _check('change counter $counterId $name $number');

  @override
  Future<void> removeCounter(String counterId) async =>
      _check('remove counter $counterId');

  @override
  Future<Message> showCounter(
    String streamId,
    String counterId,
    CounterCorner corner,
  ) async {
    _check('show $counterId on $streamId ${corner.name}');
    return posted.firstWhere((m) => m.id == streamId);
  }

  @override
  Future<Message> hideCounter(String streamId) async {
    _check('hide the counter on $streamId');
    return posted.firstWhere((m) => m.id == streamId);
  }

  @override
  Future<void> follow(String rootId, {required bool isFollowing}) async {
    _check('follow $rootId $isFollowing');
    isFollowing ? followed.add(rootId) : followed.remove(rootId);
  }

  /// What the app added, in order.
  final addedPreviews = <(String, String, FoundPreview)>[];

  @override
  Future<void> addLinkPreview(
    String messageId,
    String url,
    FoundPreview preview,
  ) async {
    _check('preview of $url for $messageId');
    addedPreviews.add((messageId, url, preview));
  }

  @override
  Future<void> removeLinkPreview(String messageId, String previewId) async =>
      _check('remove preview $previewId of $messageId');

  final linkPictures = <String, Uint8List>{};

  @override
  Future<Uint8List> readLinkPicture(String previewId) async {
    _check('link picture $previewId');
    return linkPictures[previewId] ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  @override
  Future<Message> message(String messageId) async {
    _check('message $messageId');
    return posted.firstWhere((m) => m.id == messageId);
  }

  @override
  Future<MessagePage> search(
    String serverId,
    String query, {
    int? before,
  }) async {
    _check('search $query');
    final inPictures = {
      for (final MapEntry(key: id, value: words) in words.entries)
        if (words.contains(query)) id,
    };
    final page = await _page(
      posted.where(
        (m) =>
            m.body.contains(query) ||
            m.files.any((file) => inPictures.contains(file.id)),
      ),
      before,
      null,
    );
    return MessagePage(
      page.messages.reversed.toList(),
      hasMore: page.hasMore,
      foundInPictures: inPictures,
    );
  }

  @override
  Future<String> createChannel(
    String serverId, {
    required String name,
    required ChannelKind kind,
    String? groupId,
    List<PermissionOverride> overrides = const [],
    VoiceSound? sound,
    bool addsToGroup = false,
  }) async {
    _check('create $name ${kind.name}');
    permissions
      ..madeWith = (groupId, overrides)
      ..addedToGroup = addsToGroup;
    _setChannels(
      serverId,
      (channels) => [
        ...channels,
        Channel(
          id: name,
          name: name,
          kind: kind,
          sound: sound ?? const VoiceSound(),
          permissions: everything,
        ),
      ],
    );
    return name;
  }

  @override
  Future<String> makeTemporaryChannel(
    String serverId, {
    required String groupId,
    required String name,
    int? maxPeople,
  }) async {
    _check('make temporary $name in $groupId for $maxPeople');
    _setChannels(
      serverId,
      (channels) => [
        ...channels,
        Channel(
          id: name,
          name: name,
          kind: ChannelKind.voice,
          groupId: groupId,
          followsGroup: true,
          temporary: Temporary(madeBy: account.id, maxPeople: maxPeople),
          // As in its group.
          permissions: {
            for (final server in serverList)
              for (final group in server.groups)
                if (group.id == groupId) ...group.permissions,
          },
        ),
      ],
    );
    return name;
  }

  @override
  Future<void> renameTemporaryChannel(String channelId, String name) async =>
      _check('rename temporary $channelId $name');

  @override
  Future<void> limitTemporaryChannel(String channelId, int? maxPeople) async =>
      _check('limit temporary $channelId $maxPeople');

  void _setChannels(
    String serverId,
    List<Channel> Function(List<Channel> channels) change,
  ) => serverList = [
    for (final server in serverList)
      if (server.id == serverId)
        server.withChannels(change(server.channels))
      else
        server,
  ];

  @override
  Future<Message> send(
    String channelId, {
    required String body,
    required String nonce,
    String? threadRootId,
    List<String> fileIds = const [],
    NewPoll? poll,
    List<AskedDay>? freeTimes,
    NewGameVote? gameVote,
    FilledIn? form,
    bool asksAi = false,
  }) async {
    _check(
      gameVote != null
          ? 'vote in $channelId ${gameVote.toJson()}'
          : asksAi
          ? 'ask $body'
          : 'send $body',
    );
    for (final message in posted) {
      if (message.nonce == nonce) return message;
    }
    if (asksAi) {
      if (ai.refusal case final refusal?) throw refusal;
    }
    final filled = form == null ? null : _checkForm(channelId, form);
    fileIds = [...fileIds, ...?filled?.fileIds.cast<String>()];
    final sent = post(
      channelId,
      body,
      by: account.id,
      nonce: nonce,
      root: threadRootId,
      aiState: asksAi ? AiState.waiting : null,
      files: [for (final id in fileIds) announced.remove(id)!],
      poll: poll,
      freeTimes: freeTimes,
      gameVote: gameVote,
      form: filled,
    );
    if (losesNextAnswer) {
      losesNextAnswer = false;
      throw const ApiException(ApiProblem.offline, 'No answer.');
    }
    return sent;
  }

  final Map<String, ({String title, List<AskedDay> days})> _asked = {};

  /// What people answered, by message and person.
  final Map<String, Map<String, List<String>>> freeAnswers = {};

  /// The events that were planned from a message.
  final Map<String, ({String id, DateTime startsAt})> eventsFrom = {};

  /// The messages whose answers were deleted.
  final Set<String> deletedAnswers = {};

  /// The next answer of this person, and how often it changed.
  final Map<String, int> _freeVersions = {};

  FreeTimes? freeTimesOf(String messageId, {bool withAnswers = false}) {
    final asked = _asked[messageId];
    if (asked == null) return null;
    final answers = freeAnswers[messageId] ?? const {};
    String name(String id) =>
        memberList.firstWhere((member) => member.id == id).displayName;
    return FreeTimes(
      title: asked.title,
      days: asked.days,
      endsAt: asked.days.last.endsAt,
      answered: answers.length,
      people: [for (final id in answers.keys) (id: id, name: name(id))],
      isMine: answers.containsKey(account.id),
      event: eventsFrom[messageId],
      areAnswersDeleted: deletedAnswers.contains(messageId),
      version: withAnswers && answers.containsKey(account.id)
          ? 'v${_freeVersions[messageId] ?? 0}'
          : null,
      answers: [
        if (withAnswers)
          for (final MapEntry(key: id, value: marks) in answers.entries)
            FreeAnswer(
              id: id,
              name: name(id),
              marks: readMarks(marks, asked.days),
            ),
      ],
    );
  }

  /// As if [userId] answered this, or took it back.
  Message answerFree(String messageId, String userId, List<String>? marks) {
    final answers = freeAnswers[messageId] ??= {};
    if (marks == null) {
      answers.remove(userId);
    } else {
      answers[userId] = marks;
    }
    if (userId == account.id) {
      _freeVersions[messageId] = (_freeVersions[messageId] ?? 0) + 1;
    }
    return _change(messageId, null);
  }

  @override
  Future<FreeTimes> freeTimes(String messageId) async {
    _check('free times $messageId');
    return freeTimesOf(messageId, withAnswers: true)!;
  }

  @override
  Future<FreeTimes> answerFreeTimes(
    String messageId,
    Marks? marks, {
    required String? insteadOf,
  }) async {
    final days = marks == null ? null : writeMarks(marks);
    _check('answer $messageId ${days?.join(' ')}');
    final now = freeTimesOf(messageId, withAnswers: true)!;
    if (now.version != insteadOf) {
      throw const ApiException(ApiProblem.answerChanged, 'Look again.');
    }
    answerFree(messageId, account.id, days);
    return freeTimesOf(messageId, withAnswers: true)!;
  }

  /// The forms of each channel.
  final Map<String, List<ChannelForm>> formsIn = {};

  /// What the next filled in form is refused with, by the id of the field.
  Map<String, String> wrongFields = const {};

  FilledForm _checkForm(String channelId, FilledIn sent) {
    final form = formsIn[channelId]!
        .where((one) => one.id == sent.id && one.version == sent.version)
        .firstOrNull;
    if (form == null) throw _formChanged;
    if (wrongFields.isNotEmpty) {
      final fields = wrongFields;
      wrongFields = const {};
      throw ApiException(ApiProblem.refused, 'Wrong.', fields: fields);
    }
    return FilledForm(form.name, [
      for (final field in form.fields)
        if (sent.answers[field.id] case final value?)
          FormAnswer(field.name, field.kind, value),
    ]);
  }

  static const _formChanged = ApiException(
    ApiProblem.formChanged,
    'This form was just changed or removed.',
  );

  /// Keeps [form] as the server would, and puts it into the list of channels.
  ChannelForm putForm(String channelId, ChannelForm form) {
    final kept = ChannelForm(
      id: form.id.isEmpty ? 'form${++seq}' : form.id,
      version: form.version + 1,
      name: form.name,
      fields: [
        for (final field in form.fields)
          AskedField(
            id: field.id.isEmpty ? 'field${++seq}' : field.id,
            kind: field.kind,
            name: field.name,
            hint: field.hint,
            isRequired: field.isRequired,
            choices: field.choices,
          ),
      ],
    );
    final all = formsIn[channelId] ??= [];
    final at = all.indexWhere((one) => one.id == kept.id);
    at < 0 ? all.add(kept) : all[at] = kept;
    listForms(channelId);
    return kept;
  }

  /// Makes the list of channels name the forms that [channelId] has now.
  void listForms(String channelId, {bool? isFormOnly}) {
    serverList = [
      for (final server in serverList)
        server.withChannels([
          for (final one in server.channels)
            one.id != channelId
                ? one
                : Channel(
                    id: one.id,
                    name: one.name,
                    kind: one.kind,
                    groupId: one.groupId,
                    permissions: one.permissions,
                    slowModeSeconds: one.slowModeSeconds,
                    slowModeWait: one.slowModeWait,
                    isFormOnly: isFormOnly ?? one.isFormOnly,
                    forms: [
                      for (final form in formsIn[channelId] ?? <ChannelForm>[])
                        (id: form.id, version: form.version, name: form.name),
                    ],
                  ),
        ]),
    ];
  }

  @override
  Future<List<ChannelForm>> forms(String channelId) async {
    _check('forms $channelId');
    return [...?formsIn[channelId]];
  }

  @override
  Future<ChannelForm> createForm(String channelId, ChannelForm form) async {
    _check('create form ${form.name}');
    return putForm(channelId, form);
  }

  @override
  Future<ChannelForm> changeForm(ChannelForm form) async {
    _check('change form ${form.name}');
    for (final MapEntry(key: channelId, value: all) in formsIn.entries) {
      for (final one in all) {
        if (one.id == form.id && one.version == form.version) {
          return putForm(channelId, form);
        }
      }
    }
    throw _formChanged;
  }

  @override
  Future<void> deleteForm(String formId) async {
    _check('delete form $formId');
    for (final MapEntry(key: channelId, value: all) in formsIn.entries) {
      if (all.every((form) => form.id != formId)) continue;
      all.removeWhere((form) => form.id == formId);
      listForms(channelId);
      return;
    }
  }

  final Map<String, FakePoll> _polls = {};

  /// Takes the next message, but fails as if the answer never came.
  bool losesNextAnswer = false;

  /// Holds back the answers to votes until it completes.
  Completer<void>? holdVotes;

  Poll? _pollOf(String messageId) {
    final poll = _polls[messageId];
    if (poll == null) return null;
    return Poll(
      question: poll.question,
      several: poll.asked.several,
      endsAt: poll.endsAt,
      isEnded: poll.isEnded,
      voters: {...poll.votes.expand((people) => people)}.length,
      answers: [
        for (final (at, text) in poll.asked.answers.indexed)
          PollAnswer(
            text: text,
            votes: poll.votes[at].length,
            mine: poll.votes[at].contains(account.id),
            people: [
              for (final id in poll.votes[at])
                (
                  id: id,
                  name: memberList.firstWhere((m) => m.id == id).displayName,
                ),
            ],
          ),
      ],
    );
  }

  /// As if [userId] chose this in the poll of a message.
  Message castVote(String messageId, String userId, Set<int> answers) {
    for (final (at, people) in _polls[messageId]!.votes.indexed) {
      if (!answers.contains(at)) {
        people.remove(userId);
      } else if (!people.contains(userId)) {
        people.add(userId);
      }
    }
    return _change(messageId, null);
  }

  Message closePoll(String messageId, {DateTime? at}) {
    _polls[messageId]!
      ..isEnded = true
      ..endsAt = at ?? DateTime.now();
    return _change(messageId, null);
  }

  @override
  Future<Message> vote(String messageId, Set<int> answers) async {
    _check('vote $messageId ${(answers.toList()..sort()).join(' ')}'.trim());
    await holdVotes?.future;
    if (failure case final failure?) throw failure;
    return castVote(messageId, account.id, answers);
  }

  @override
  Future<Poll> votes(String messageId) async {
    _check('votes $messageId');
    return _pollOf(messageId)!;
  }

  @override
  Future<Message> endPoll(String messageId) async {
    _check('end poll $messageId');
    return closePoll(messageId);
  }

  /// The votes on a game night, by message.
  final Map<String, FakeGameVote> votesOnGames = {};

  GameVote? gameVoteOf(String messageId) {
    final vote = votesOnGames[messageId];
    if (vote == null) return null;
    List<({String id, String name})> people(List<String> ids) => [
      for (final id in ids)
        (id: id, name: memberList.firstWhere((m) => m.id == id).displayName),
    ];
    return GameVote(
      games: [
        for (final (at, name) in vote.asked.games.indexed)
          VotedGame(
            name,
            votes: vote.games[at].length,
            mine: vote.games[at].contains(account.id),
            people: people(vote.games[at]),
          ),
      ],
      times: [
        for (final (at, time) in vote.asked.times.indexed)
          VotedTime(
            time,
            votes: vote.times[at].length,
            mine: vote.times[at].contains(account.id),
            people: people(vote.times[at]),
          ),
      ],
      endsAt: vote.asked.endsAt,
      state: vote.state,
      reason: vote.reason,
      voters: {
        for (final ids in [...vote.games, ...vote.times]) ...ids,
      }.length,
      tie: vote.tie,
      game: vote.game,
      time: vote.time,
      channelId: vote.channelId,
      eventId: vote.eventId,
    );
  }

  /// As if [userId] chose this in a vote on a game night.
  Message castGameVote(String messageId, String userId, VoteChoice choice) {
    final vote = votesOnGames[messageId]!;
    for (final (options, chosen) in [
      (vote.games, choice.games),
      (vote.times, choice.times),
    ]) {
      for (final (at, people) in options.indexed) {
        people.remove(userId);
        if (chosen.contains(at)) people.add(userId);
      }
    }
    return _change(messageId, null);
  }

  /// Changes a vote on a game night, as the server does when it counts.
  Message changeGameVote(
    String messageId,
    void Function(FakeGameVote vote) change,
  ) {
    change(votesOnGames[messageId]!);
    return _change(messageId, null);
  }

  static String _places(Set<int> places) => (places.toList()..sort()).join(',');

  @override
  Future<Message> voteOnGames(String messageId, VoteChoice choice) async {
    _check(
      'game vote $messageId '
      'games ${_places(choice.games)} times ${_places(choice.times)}',
    );
    await holdVotes?.future;
    if (failure case final failure?) throw failure;
    return castGameVote(messageId, account.id, choice);
  }

  @override
  Future<GameVote> gameVote(String messageId) async {
    _check('game votes $messageId');
    return gameVoteOf(messageId)!;
  }

  @override
  Future<Message> endGameVote(String messageId) async {
    _check('end game vote $messageId');
    return changeGameVote(messageId, (vote) => vote.state = VoteState.ended);
  }

  @override
  Future<Message> decideGameVote(
    String messageId, {
    required int? game,
    required int? time,
  }) async {
    _check('decide $messageId game $game time $time');
    return changeGameVote(
      messageId,
      (vote) => vote
        ..state = VoteState.won
        ..game = game ?? vote.tie!.games.single
        ..time = time ?? vote.tie!.times.single,
    );
  }

  final List<String> rollNonces = [];

  @override
  Future<Message> sendRoll(
    String channelId, {
    required String dice,
    required String nonce,
    String? threadRootId,
  }) async {
    rollNonces.add(nonce);
    _check('send roll $dice');
    final roll = nextRoll!;
    final words = [roll.dice, if (roll.whatFor.isNotEmpty) roll.whatFor];
    return post(
      channelId,
      'Rolled ${words.join(' ')}: ${roll.total}',
      by: account.id,
      nonce: nonce,
      root: threadRootId,
      roll: roll,
    );
  }

  /// Who reacted with what to each message.
  final Map<String, Map<String, List<Member>>> _reacted = {};

  List<Reaction> _reactions(String messageId) => [
    for (final MapEntry(key: emoji, value: people)
        in (_reacted[messageId] ?? const {}).entries)
      Reaction(
        emoji: emoji,
        customId: customReactions[emoji],
        count: people.length,
        mine: people.any((person) => person.id == account.id),
        people: [
          for (final person in people)
            (id: person.id, name: person.displayName),
        ],
      ),
  ];

  /// The ids of the server's emoji that people reacted with, by what is shown.
  final Map<String, String> customReactions = {};

  /// Changes a reaction as if [userId] had done it.
  Message setReaction(
    String messageId,
    String emoji,
    String userId, {
    required bool reacted,
  }) {
    final kinds = _reacted.putIfAbsent(messageId, () => {});
    final people = kinds.putIfAbsent(emoji, () => [])
      ..removeWhere((person) => person.id == userId);
    if (reacted) people.add(memberList.firstWhere((m) => m.id == userId));
    kinds.removeWhere((_, people) => people.isEmpty);
    return _change(messageId, null);
  }

  @override
  Future<Message> react(
    String messageId,
    String emoji, {
    required bool reacted,
    String? customId,
    String? userId,
  }) async {
    _check(
      '${reacted ? 'react' : 'take back'} $emoji '
      '${customId == null ? '' : '$customId '}${userId ?? 'own'}',
    );
    if (customId != null) customReactions[emoji] = customId;
    return setReaction(
      messageId,
      emoji,
      userId ?? account.id,
      reacted: reacted,
    );
  }

  @override
  Future<List<Reaction>> reactions(String messageId) async {
    _check('reactions $messageId');
    return _reactions(messageId);
  }

  /// What is pinned, the newest pin first, and who did it.
  final List<({String messageId, String by})> pinned = [];

  /// Holds back every list of pins until it completes.
  Completer<void>? holdPins;

  /// Pins or unpins a message as if [userId] had done it.
  Message setPinned(String messageId, String userId, {required bool isPinned}) {
    pinned.removeWhere((pin) => pin.messageId == messageId);
    if (isPinned) pinned.insert(0, (messageId: messageId, by: userId));
    return _change(messageId, null);
  }

  @override
  Future<Message> pin(String messageId, {required bool pinned}) async {
    _check('${pinned ? 'pin' : 'unpin'} $messageId');
    return setPinned(messageId, account.id, isPinned: pinned);
  }

  /// What stops the channel from being told of a copy.
  ApiException? copyFailure;

  @override
  Future<CopySize> copySize(
    String channelId, {
    DateTime? since,
    DateTime? until,
    int? largest,
  }) async {
    _check('copy size $channelId');
    final roots = [
      for (final m in posted)
        if (m.channelId == channelId &&
            m.threadRootId == null &&
            !(since != null && m.createdAt.isBefore(since)) &&
            !(until != null && !m.createdAt.isBefore(until)))
          m,
    ];
    final ids = {for (final m in roots) m.id};
    final all = [
      ...roots,
      for (final m in posted)
        if (ids.contains(m.threadRootId)) m,
    ];
    final files = [for (final m in all) ...m.files];
    final fit = files.where((f) => largest == null || f.size <= largest);
    final pictures = fit.where((f) => f.name.endsWith('.png'));
    return CopySize(
      messages: all.where((m) => !m.isDeleted).length,
      pictures: pictures.length,
      others: fit.length - pictures.length,
      bytes: fit.fold(0, (sum, f) => sum + f.size),
      leftOut: files.length - fit.length,
      leftOutBytes: files
          .where((f) => !fit.contains(f))
          .fold(0, (sum, f) => sum + f.size),
      firstSeq: roots.firstOrNull?.seq,
      lastSeq: roots.lastOrNull?.seq,
    );
  }

  @override
  Future<Message> announceCopy(
    String channelId, {
    required String nonce,
  }) async {
    _check('announce copy $channelId');
    if (copyFailure case final failure?) throw failure;
    if (posted.where((m) => m.nonce == nonce).firstOrNull case final told?) {
      return told;
    }
    final line = Message(
      id: 'copy$nonce',
      channelId: channelId,
      seq: posted.fold(100, (most, m) => m.seq > most ? m.seq : most) + 1,
      authorId: account.id,
      authorName: account.displayName,
      body: 'Saved a copy of this channel',
      nonce: nonce,
      createdAt: DateTime.now(),
      isSavedCopy: true,
    );
    posted.add(line);
    return line;
  }

  @override
  Future<List<Pin>> pins(String channelId) async {
    _check('pins $channelId');
    final now = [
      for (final (:messageId, :by) in pinned)
        if (posted.firstWhere((m) => m.id == messageId) case final message
            when message.channelId == channelId)
          Pin(
            message,
            by: by,
            byName: memberList.firstWhere((m) => m.id == by).displayName,
          ),
    ];
    await holdPins?.future;
    return now;
  }

  /// What takes up space, on the server and on the whole machine.
  ServerSpace spaceNow = const ServerSpace(total: FilesTotal(0, 0));
  MachineSpace? machineNow;

  /// The files that could be cleared.
  List<OldFile> oldOnes = [];

  /// Makes the sums wait.
  Completer<void>? holdSpace;

  @override
  Future<ServerSpace> space(String serverId) async {
    _check('space $serverId');
    await holdSpace?.future;
    return spaceNow;
  }

  @override
  Future<(List<OldFile>, bool)> oldFiles(
    String serverId, {
    required int largerThan,
    required int olderThan,
    String? channelId,
  }) async {
    _check('old files $largerThan $olderThan ${channelId ?? 'everywhere'}');
    return (
      [
        for (final file in oldOnes)
          if (file.size > largerThan &&
              (channelId == null || file.channelId == channelId))
            file,
      ],
      false,
    );
  }

  @override
  Future<FilesTotal> clearFiles(
    String serverId,
    List<String> ids, {
    List<String> pinnedIds = const [],
  }) async {
    _check('clear ${ids.join(' ')}, pinned ${pinnedIds.join(' ')}');
    final gone = [
      for (final file in oldOnes)
        if (ids.contains(file.id)) file,
    ];
    oldOnes = [...oldOnes.where((file) => !gone.contains(file))];
    return FilesTotal(
      gone.length,
      gone.fold(0, (all, file) => all + file.size),
    );
  }

  @override
  Future<FilesTotal> bringBack(String serverId, String clearingId) async {
    _check('bring back $clearingId');
    return const FilesTotal(2, 1000);
  }

  @override
  Future<MachineSpace> machineSpace() async {
    _check('machine space');
    return machineNow!;
  }

  @override
  Future<FilesTotal> freeCleared(String upTo) async {
    _check('free $upTo');
    return const FilesTotal(2, 1000);
  }

  /// How many messages a page of shared files and links holds.
  int sharedPageSize = 50;

  @override
  Future<SharedPage> sharedIn(
    String channelId, {
    SharedKind? kind,
    String? authorId,
    String name = '',
    String? before,
  }) async {
    _check(
      [
        'shared $channelId',
        ?kind?.id,
        ?authorId,
        if (name != '') name,
      ].join(' '),
    );
    final filter = SharedFilter(kind: kind, authorId: authorId, name: name);
    final all = [
      for (final message in posted.reversed)
        if (message.channelId == channelId) ?filter.entryOf(message),
    ];
    final from = before == null
        ? 0
        : all.indexWhere((entry) => entry.message.id == before) + 1;
    final page = all.skip(from).take(sharedPageSize).toList();
    final isEnd = from + page.length >= all.length;
    return SharedPage(page, next: isEnd ? null : page.last.message.id);
  }

  @override
  Future<List<SharedBy>> sharedBy(String channelId) async {
    _check('shared by $channelId');
    return [
      for (final id in {
        for (final message in posted)
          if (message.channelId == channelId &&
              const SharedFilter().entryOf(message) != null)
            message.authorId,
      })
        SharedBy(
          id: id,
          name: posted.lastWhere((m) => m.authorId == id).authorName,
        ),
    ];
  }

  /// What was decided, the newest first.
  final List<FakeDecision> decided = [];

  /// Marks a message as if [userId] had done it.
  FakeDecision setDecided(
    String messageId,
    String userId, {
    String line = '',
    String? replaces,
    DateTime? at,
  }) {
    var made = decided.where((one) => one.messageId == messageId).firstOrNull;
    if (made == null) {
      made = FakeDecision(
        seq: decided.length + 1,
        channelId: posted.firstWhere((m) => m.id == messageId).channelId,
        messageId: messageId,
        by: userId,
        byName: memberList.firstWhere((m) => m.id == userId).displayName,
        at: at ?? DateTime.now(),
      );
      decided.insert(0, made);
    }
    made.line = line;
    for (final one in decided) {
      if (one.replacedBy == made.id) one.replacedBy = null;
      if (one.id == replaces) one.replacedBy = made.id;
    }
    _markAgain();
    return made;
  }

  void _markAgain() {
    for (final message in [...posted]) {
      if (!message.isDeleted) _change(message.id, null);
    }
  }

  Decision _decision(FakeDecision one) => Decision(
    one.mark,
    seq: one.seq,
    markedAt: one.at,
    replaces: decided.where((o) => o.replacedBy == one.id).firstOrNull?.id,
    message: posted.where((m) => m.id == one.messageId).firstOrNull,
  );

  @override
  Future<DecisionPage> decisions(String channelId, {int? before}) async {
    _check('decisions $channelId${before == null ? '' : ' before $before'}');
    final all = [
      for (final one in decided)
        if (one.channelId == channelId && one.seq < (before ?? 1 << 40))
          _decision(one),
    ];
    return DecisionPage(
      all.take(pageSize).toList(),
      hasMore: all.length > pageSize,
    );
  }

  @override
  Future<Decision> decide(
    String messageId, {
    required String line,
    String? replaces,
  }) async {
    _check('decide $messageId "$line" replaces $replaces');
    final old = decided.where((one) => one.messageId == messageId).firstOrNull;
    if (old != null && old.by != account.id) {
      throw const ApiException(
        ApiProblem.conflict,
        'Someone else already marked this as decided.',
      );
    }
    return _decision(
      setDecided(messageId, account.id, line: line, replaces: replaces),
    );
  }

  @override
  Future<void> removeDecision(String decisionId) async {
    _check('remove decision $decisionId');
    final gone = decided.firstWhere((one) => one.id == decisionId);
    decided.remove(gone);
    for (final one in decided) {
      if (one.replacedBy == gone.id) one.replacedBy = gone.replacedBy;
    }
    _markAgain();
  }

  /// Without a [body], only the reactions, the pin and the decision are different.
  Message _change(String messageId, String? body, {bool isDeleted = false}) {
    if (isDeleted) {
      pinned.removeWhere((pin) => pin.messageId == messageId);
      for (final one in decided) {
        if (one.messageId == messageId) one.messageId = null;
      }
    }
    final at = posted.indexWhere((m) => m.id == messageId);
    final old = posted[at];
    return posted[at] = Message(
      id: old.id,
      channelId: old.channelId,
      seq: old.seq,
      authorId: old.authorId,
      authorName: old.authorName,
      body: body ?? old.body,
      nonce: old.nonce,
      createdAt: old.createdAt,
      threadRootId: old.threadRootId,
      isEdited: body == null ? old.isEdited : !isDeleted,
      isDeleted: isDeleted,
      files: isDeleted ? const [] : old.files,
      emoji: isDeleted ? const {} : old.emoji,
      reactions: isDeleted ? const [] : _reactions(messageId),
      replyCount: old.replyCount,
      lastReplyAt: old.lastReplyAt,
      lastReplyBy: old.lastReplyBy,
      isPinned: pinned.any((pin) => pin.messageId == messageId),
      decision: isDeleted
          ? null
          : decided
                .where((one) => one.messageId == messageId)
                .firstOrNull
                ?.mark,
      poll: isDeleted ? null : _pollOf(messageId),
      freeTimes: isDeleted ? null : freeTimesOf(messageId),
      gameVote: isDeleted ? null : gameVoteOf(messageId),
      form: isDeleted ? null : old.form,
      writeUp: isDeleted ? null : old.writeUp,
      isInTimeline: old.isInTimeline,
    );
  }

  /// Empties what someone wrote, as when they delete their account.
  void eraseAuthor(String userId) {
    for (final (at, old) in posted.indexed.toList()) {
      if (old.authorId != userId) continue;
      posted[at] = Message(
        id: old.id,
        channelId: old.channelId,
        seq: old.seq,
        authorId: deletedAccountId,
        authorName: 'Deleted account',
        body: '',
        nonce: old.nonce,
        createdAt: old.createdAt,
        threadRootId: old.threadRootId,
        isDeleted: true,
        replyCount: old.replyCount,
        lastReplyAt: old.lastReplyAt,
        lastReplyBy: old.lastReplyBy,
      );
    }
  }

  @override
  Future<Message> edit(String messageId, String body) async {
    _check('edit $messageId');
    return _change(messageId, body);
  }

  @override
  Future<void> delete(String messageId) async {
    _check('delete $messageId');
    _change(messageId, '', isDeleted: true);
  }

  @override
  Future<void> markRead(String channelId, int seq) async =>
      _check('read $channelId $seq');

  @override
  Future<void> markThreadRead(String rootId, int seq) async =>
      _check('read thread $rootId $seq');

  /// Files that no message has yet.
  final Map<String, SharedFile> announced = {};

  /// Runs before each part of an upload is taken.
  Future<void> Function()? onUpload;

  @override
  Future<String> announceFile(
    String channelId, {
    required String name,
    required int size,
    PictureShape? spoiler,
  }) async {
    _check('announce $name');
    final id = 'f${++seq}';
    announced[id] = SharedFile(
      id: id,
      name: name,
      size: size,
      spoiler: spoiler,
    );
    return id;
  }

  @override
  Future<void> uploadFile(
    String fileId,
    int size,
    Stream<List<int>> content,
  ) async {
    _check('upload $fileId');
    final bytes = <int>[];
    await for (final part in content) {
      await onUpload?.call();
      bytes.addAll(part);
    }
    if (bytes.length != size) throw StateError('Wrong size');
    contents[fileId] = bytes;
  }

  /// The words in each picture, by the id of its file.
  final Map<String, String> words = {};

  /// Why the server takes no words.
  ApiException? wordsFailure;

  @override
  Future<void> setPictureWords(String fileId, String words) async {
    _check('words $fileId');
    if (wordsFailure case final failure?) throw failure;
    this.words[fileId] = words;
  }

  @override
  Future<String> pictureWords(String fileId) async {
    _check('show words $fileId');
    return words[fileId] ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  @override
  Future<void> removePictureWords(String fileId) async {
    _check('remove words $fileId');
    words.remove(fileId);
  }

  @override
  Future<void> uploadBackupPart(
    String partId,
    int size,
    Stream<List<int>> content,
  ) => uploadFile(partId, size, content);

  @override
  Future<void> downloadBackupPart(
    String partId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  }) => downloadFile(partId, target, size: size, onProgress: onProgress);

  @override
  Future<void> cancelFile(String fileId) async {
    _check('cancel $fileId');
    announced.remove(fileId);
  }

  @override
  Future<void> downloadFile(
    String fileId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  }) async {
    final content = await readFile(fileId, limit: 1 << 40);
    onProgress?.call(content.length);
    target.writeAsBytesSync(content);
  }

  /// Answers at once, like a very fast connection.
  /// Null as on an old server.
  CheckPlace? checkPlace = const CheckPlace(
    server: 'wss://calls.example.org',
    sendToken: 'send',
    hearToken: 'hear',
  );

  @override
  Future<CheckPlace?> startSoundCheck() async {
    _check('start a sound check');
    return checkPlace;
  }

  @override
  Future<void> endSoundCheck() async => _check('end the sound check');

  @override
  Future<void> testUpload(
    int size,
    Stream<List<int>> content, {
    required Future<void> stopped,
  }) async {}

  @override
  Future<Uint8List> readStart(String fileId, {required int bytes}) async {
    final all = await readFile(fileId, limit: 1 << 40);
    return all.length > bytes ? all.sublist(0, bytes) : all;
  }

  /// The content of each shared file, by its id.
  final Map<String, List<int>> contents = {};

  /// What the content of files waits for.
  Completer<void>? holdFiles;

  @override
  Future<Uint8List> readFile(String fileId, {required int limit}) async {
    _check('read $fileId');
    await holdFiles?.future;
    final content = contents[fileId];
    if (content == null) {
      throw const ApiException(ApiProblem.notFound, 'Not found.');
    }
    return Uint8List.fromList(content);
  }

  @override
  Future<CallGrant> joinCall(String channelId) async {
    _check('call $channelId');
    if (callFailure case final failure?) throw failure;
    await holdCall?.future;
    return grant;
  }

  /// What comes of moving people into teams or back. Whoever is not in it was moved.
  Map<String, MoveResult> moveResults = {};

  @override
  Future<Map<String, MoveResult>> splitCall(
    String channelId,
    List<Team> teams,
  ) async {
    _check('split $channelId ${teams.join('; ')}');
    return {
      for (final team in teams)
        for (final id in team.people) id: moveResults[id] ?? MoveResult.moved,
    };
  }

  @override
  Future<Map<String, MoveResult>> endTeams(String channelId) async {
    _check('end teams $channelId');
    return moveResults;
  }

  @override
  Future<void> answerTeams(String channelId, {required bool go}) async =>
      _check('answer teams $channelId $go');

  @override
  Future<void> showTeams(String channelId, List<Team> teams) async =>
      _check('show teams $channelId ${teams.join('; ')}');

  @override
  Future<void> hideTeams(String channelId) async =>
      _check('hide teams $channelId');

  @override
  Future<void> setPrioritySpeaker(String channelId, {required bool on}) async =>
      _check('priority $channelId $on');

  /// What there is of the table of any call.
  TableDetails tableNow = (
    gameMaster: null,
    turns: const TurnList(),
    rolls: const [],
  );

  /// How often the table can't be loaded.
  int tableFailures = 0;

  /// Holds back the table until it completes.
  Completer<void>? holdTable;

  /// What the server rolls next.
  DiceRoll? nextRoll;

  /// Whether someone else changed the list of turns meanwhile.
  bool turnsClash = false;

  @override
  Future<TableDetails> table(String channelId) async {
    _check('table $channelId');
    if (tableFailures > 0) {
      tableFailures--;
      throw ApiException.offline;
    }
    final now = tableNow;
    await holdTable?.future;
    return now;
  }

  @override
  Future<DiceRoll> rollDice(
    String channelId,
    String dice, {
    bool hidden = false,
  }) async {
    _check('roll $channelId $dice${hidden ? ' hidden' : ''}');
    return nextRoll!;
  }

  @override
  Future<void> setGameMaster(String channelId, {required bool on}) async =>
      _check('game master $channelId $on');

  @override
  Future<TurnList> setTurns(String channelId, TurnList turns) async {
    // A star is for whoever has the turn.
    final names = [
      for (final turn in turns.turns)
        '${turn.name}${turn.id == turns.currentId ? '*' : ''}',
    ].join(', ');
    _check('turns $channelId ${turns.revision} $names');
    if (turnsClash) throw _clash;
    return TurnList.fromJson({
      ...turns.toJson(),
      'revision': turns.revision + 1,
    });
  }

  static const _clash = ApiException(
    ApiProblem.conflict,
    'Someone else just changed the turns. Look at them again.',
  );

  /// What [nextTurn] answers with.
  TurnList turnsAfter = const TurnList();

  @override
  Future<TurnList> nextTurn(String channelId, {required int revision}) async {
    _check('next $channelId $revision');
    if (turnsClash) throw _clash;
    return TurnList.fromJson({
      ...turnsAfter.toJson(),
      'revision': revision + 1,
    });
  }

  @override
  Future<void> setHand(String channelId, {required bool isUp}) async =>
      _check('hand $channelId $isUp');

  @override
  Future<void> lowerHand(String channelId, String userId) async =>
      _check('lower $channelId $userId');

  @override
  Future<void> setBreak(String channelId, {required bool isOn}) async =>
      _check('break $channelId $isOn');

  /// What goes on in the call, as [round] and [startReadyCheck] answer it.
  Round? currentRound;

  @override
  Future<Round?> round(String channelId) async {
    _check('round $channelId');
    return currentRound;
  }

  @override
  Future<Round> startReadyCheck(String channelId) async {
    _check('ready check $channelId');
    return currentRound!;
  }

  @override
  Future<void> sayReady(
    String channelId,
    String roundId, {
    required bool isReady,
  }) async => _check('ready $channelId $roundId $isReady');

  @override
  Future<void> stopRound(String channelId, String roundId) async =>
      _check('stop round $channelId $roundId');

  /// What answers about the line on a voice channel are instead of success.
  ApiException? lineFailure;

  void _checkLine(String what) {
    _check(what);
    if (lineFailure case final failure?) throw failure;
  }

  @override
  Future<void> setCallLine(String channelId, String text) async =>
      _checkLine('line $channelId $text');

  @override
  Future<void> removeCallLine(String channelId) async =>
      _checkLine('remove line $channelId');

  /// By the server's clock.
  int Function() clock = () => 1767000000000;

  @override
  Future<int> serverTime() async {
    if (failure case final failure?) throw failure;
    return clock();
  }

  @override
  Future<void> startTimer(String channelId, TimerPlan plan) async =>
      _check('timer $channelId ${plan.toJson()}');

  @override
  Future<void> stopTimer(String channelId) async =>
      _check('stop timer $channelId');

  /// What the next answer about knocking is instead of success.
  ApiException? knockFailure;

  /// Where the own knock stands. Null once it is over.
  OwnKnockNews? ownKnockNow;
  List<Knock> knocking = [];

  void _checkKnock(String what) {
    _check(what);
    if (knockFailure case final failure?) throw failure;
  }

  @override
  Future<void> knock(String channelId, {String message = ''}) async =>
      _checkKnock('knock $channelId $message');

  @override
  Future<void> takeKnockBack(String channelId) async =>
      _checkKnock('take knock back $channelId');

  @override
  Future<OwnKnockNews?> ownKnock(String channelId) async {
    _check('own knock $channelId');
    return ownKnockNow;
  }

  @override
  Future<List<Knock>> knocks(String channelId) async {
    _check('knocks $channelId');
    return knocking;
  }

  @override
  Future<void> letIn(String channelId, String userId) async =>
      _checkKnock('let in $channelId $userId');

  @override
  Future<void> poke(
    String serverId,
    String userId, {
    String message = '',
  }) async => _check('poke $serverId $userId $message');

  @override
  Future<void> setAcceptsPokes(bool on) async {
    _check('accepts pokes $on');
    notifications = notifications.copyWith(acceptsPokes: on);
  }

  /// What people plan on every server.
  List<PlannedEvent> planned = [];

  PlannedEvent _replaced(PlannedEvent changed) {
    planned = [
      for (final event in planned)
        if (event.id != changed.id) event,
      changed,
    ];
    return changed;
  }

  PlannedEvent _copy(
    PlannedEvent old, {
    List<String>? people,
    bool? reminder,
  }) => _replaced(
    PlannedEvent(
      id: old.id,
      channelId: old.channelId,
      title: old.title,
      words: old.words,
      startsAt: old.startsAt,
      endsAt: old.endsAt,
      madeBy: old.madeBy,
      mayChange: old.mayChange,
      isStream: old.isStream,
      people: people ?? old.people,
      reminder: reminder,
      post: old.post,
    ),
  );

  @override
  Future<void> removeEventPost(String eventId) async =>
      _check('remove post $eventId');

  PlannedEvent _planned(String id, EventPlan plan) => _replaced(
    PlannedEvent(
      id: id,
      channelId: plan.channelId,
      title: plan.title,
      words: plan.words,
      startsAt: plan.startsAt,
      endsAt: plan.endsAt,
      madeBy: account.id,
      mayChange: true,
      isStream: plan.isStream,
      people:
          planned.where((one) => one.id == id).firstOrNull?.people ?? const [],
    ),
  );

  static String _told(EventPlan plan) =>
      plan.setsPost ? ', told in ${plan.postIn}' : '';

  PlannedEvent _event(String id) => planned.firstWhere((one) => one.id == id);

  /// Null as on an older server.
  GameServerPanel? gameServerPanel;

  /// Null where the host has not turned it on.
  List<GameServerChoice>? choices;

  /// How often someone asked for [gameServerPanel]. It happens all the time, so it is not in
  /// the log.
  int gameServerLooks = 0;

  @override
  Future<GameServerPanel> gameServers(String serverId) async {
    gameServerLooks++;
    if (failure case final failure?) throw failure;
    return gameServerPanel ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  @override
  Future<List<GameServerChoice>?> gameServerChoices(String serverId) async {
    _check('game server choices $serverId');
    return choices;
  }

  @override
  Future<void> chooseGameServers(String serverId, List<String> ids) async {
    _check('show game servers $ids on $serverId');
    choices = [
      for (final one in choices!)
        GameServerChoice(
          id: one.id,
          name: one.name,
          game: one.game,
          isAsked: one.isAsked,
          canRestart: one.canRestart,
          isChosen: ids.contains(one.id),
        ),
    ];
  }

  @override
  Future<void> restartGameServer(String serverId, String id) async =>
      _check('restart $id on $serverId');

  @override
  Future<List<PlannedEvent>> plannedEvents(String serverId) async {
    _check('events $serverId');
    return planned;
  }

  @override
  Future<PlannedEvent> planEvent(
    String serverId,
    EventPlan plan, {
    required String nonce,
  }) async {
    _check(
      'plan $serverId ${plan.title} in ${plan.channelId}'
      '${plan.isStream ? ' as a stream' : ''}${_told(plan)}',
    );
    if (plan.fromMessage case final message?) {
      eventsFrom[message] = (id: nonce, startsAt: plan.startsAt);
      _change(message, null);
    }
    return _planned(nonce, plan);
  }

  @override
  Future<PlannedEvent> changeEvent(String eventId, EventPlan plan) async {
    _check('change $eventId ${plan.title}${_told(plan)}');
    return _planned(eventId, plan);
  }

  @override
  Future<void> callOffEvent(String eventId) async {
    _check('call off $eventId');
    final old = _event(eventId);
    _replaced(
      PlannedEvent(
        id: old.id,
        channelId: old.channelId,
        title: old.title,
        startsAt: old.startsAt,
        people: old.people,
        reminder: old.reminder,
        isCalledOff: true,
        calledOffBy: account.id,
        isStream: old.isStream,
      ),
    );
  }

  @override
  Future<PlannedEvent> answerEvent(
    String eventId, {
    required bool isComing,
  }) async {
    _check('coming $eventId $isComing');
    final old = _event(eventId);
    return _copy(
      old,
      reminder: isComing ? true : null,
      people: [
        ...old.people.where((id) => id != account.id),
        if (isComing) account.id,
      ],
    );
  }

  @override
  Future<PlannedEvent> setEventReminder(
    String eventId, {
    required bool on,
  }) async {
    _check('reminder $eventId $on');
    return _copy(_event(eventId), reminder: on);
  }

  @override
  Future<void> setEventReminders(bool on) async {
    _check('event reminders $on');
    notifications = notifications.copyWith(eventReminders: on);
  }

  WhisperChoices whispers = const WhisperChoices();

  /// What [predictions] answers, by channel.
  final predictionsIn = <String, List<Prediction>>{};

  /// Holds back the answers to [predictions] until it completes.
  Completer<void>? holdPredictions;

  @override
  Future<List<Prediction>> predictions(String channelId) async {
    _check('predictions $channelId');
    final found = [...?predictionsIn[channelId]];
    await holdPredictions?.future;
    return found;
  }

  @override
  Future<void> askPrediction(String channelId, NewPrediction asked) async =>
      _check('ask $channelId ${asked.toJson()}');

  @override
  Future<void> guess(
    String channelId,
    String predictionId, {
    required int answer,
    required int points,
  }) async => _check('guess $channelId $predictionId $answer $points');

  @override
  Future<void> closePrediction(String channelId, String predictionId) async =>
      _check('close $channelId $predictionId');

  @override
  Future<void> settlePrediction(
    String channelId,
    String predictionId,
    int answer,
  ) async => _check('settle $channelId $predictionId $answer');

  @override
  Future<void> callOffPrediction(String channelId, String predictionId) async =>
      _check('call off $channelId $predictionId');

  @override
  Future<WhisperChoices> whisperChoices() async {
    _check('whisper choices');
    return whispers;
  }

  @override
  Future<void> setWhispersOn({required bool on}) async =>
      _check('whispers on $on');

  @override
  Future<void> setWhispersBlocked(
    String userId, {
    required bool blocked,
  }) async => _check('whispers blocked $userId $blocked');

  /// Null as on a server that is too old for friends.
  FriendLists? friendLists;

  @override
  Future<FriendLists> friends() async {
    _check('friends');
    return friendLists ??
        (throw const ApiException(ApiProblem.notFound, 'Not found.'));
  }

  @override
  Future<void> addFriend(String userId) async => _check('add friend $userId');

  @override
  Future<void> removeFriend(String userId) async =>
      _check('remove friend $userId');

  @override
  Future<WhisperGrant> whisperTo(String channelId) async {
    _check('whisper $channelId');
    return WhisperGrant(url: grant.url, token: grant.token);
  }

  @override
  Future<ShareGrant> shareInCall(
    String channelId, {
    bool withSound = false,
  }) async {
    _check('share $channelId${withSound ? ' with sound' : ''}');
    return const ShareGrant(url: 'wss://share.example', token: 'share token');
  }

  @override
  Future<ShareGrant> watchCall(String channelId) async {
    _check('watch $channelId');
    return const ShareGrant(url: 'wss://watch.example', token: 'watch token');
  }

  @override
  Future<ShareGrant> speakToViewers(String channelId) async {
    _check('speak to viewers $channelId');
    return const ShareGrant(url: 'wss://voice.example', token: 'voice token');
  }

  @override
  Future<String> sessionId() async {
    _check('session id');
    return 'this-session';
  }

  NotificationSettings notifications = const NotificationSettings();

  /// Holds back the notification settings until it completes.
  Completer<void>? holdNotifications;

  @override
  Future<NotificationSettings> notificationSettings() async {
    _check('notifications');
    final answer = notifications;
    await holdNotifications?.future;
    return answer;
  }

  /// What the person's devices have in common, as JSON.
  Map<String, Object?> shared = {};

  /// What was sent, one for each time.
  final sharedChanges = <Map<String, Object?>>[];

  /// Thrown instead of keeping or giving any of it.
  ApiException? sharedFailure;

  @override
  Future<Map<String, Object?>> sharedSettings() async {
    if (sharedFailure ?? failure case final failure?) throw failure;
    return jsonDecode(jsonEncode(shared)) as Map<String, Object?>;
  }

  @override
  Future<void> changeSharedSettings(Map<String, Object?> settings) async {
    if (sharedFailure ?? failure case final failure?) throw failure;
    sharedChanges.add(settings);
    shared = {...shared, ...settings};
  }

  @override
  Future<void> setDoNotDisturb(bool on) async {
    _check('do not disturb $on');
    notifications = notifications.copyWith(doNotDisturb: on);
  }

  @override
  Future<void> setServerNotifications(
    String serverId,
    NotifyLevel level,
  ) async {
    _check('notify $serverId ${level.name}');
    notifications = notifications.withServer(serverId, level);
  }

  @override
  Future<void> setChannelNotifications(
    String channelId,
    NotifyLevel? level,
  ) async {
    _check('notify $channelId ${level?.name}');
    notifications = notifications.withChannel(channelId, level);
  }

  /// What each whiteboard shows, by its id.
  final Map<String, (BoardDetails, List<Json>)> boardList = {};

  BoardDetails _setBoard(
    String boardId, {
    String? name,
    bool? hasGrid,
    bool? isKept,
    bool? isOpen,
    (String?,)? background,
  }) {
    final (old, shapes) = boardList[boardId]!;
    final board = BoardDetails(
      id: old.id,
      channelId: old.channelId,
      name: name ?? old.name,
      openedBy: old.openedBy,
      hasGrid: hasGrid ?? old.hasGrid,
      isKept: isKept ?? old.isKept,
      isOpen: isOpen ?? old.isOpen,
      background: background == null ? old.background : background.$1,
      createdAt: old.createdAt,
    );
    boardList[boardId] = (board, shapes);
    return board;
  }

  @override
  Future<List<BoardDetails>> boards(String channelId) async {
    _check('boards $channelId');
    return [
      for (final (board, _) in boardList.values)
        if (board.channelId == channelId) board,
    ];
  }

  @override
  Future<(BoardDetails, List<Json>)> board(String boardId) async {
    _check('board $boardId');
    return boardList[boardId]!;
  }

  /// A new whiteboard is open already, but the answer waits for this.
  Completer<void>? holdBoard;

  @override
  Future<BoardDetails> makeBoard(String channelId, String name) async {
    _check('make board $channelId $name');
    final board = BoardDetails(
      id: 'b${boardList.length + 1}',
      channelId: channelId,
      name: name,
      openedBy: account.id,
      hasGrid: false,
      isKept: false,
      isOpen: true,
      background: null,
      createdAt: DateTime(2026, 12, 12, 18),
    );
    boardList[board.id] = (board, const []);
    await holdBoard?.future;
    return board;
  }

  @override
  Future<void> changeBoard(
    String boardId, {
    String? name,
    bool? hasGrid,
  }) async {
    _check('change board $boardId ${name ?? hasGrid}');
    _setBoard(boardId, name: name, hasGrid: hasGrid);
  }

  @override
  Future<void> keepBoard(String boardId) async {
    _check('keep board $boardId');
    _setBoard(boardId, isKept: true);
  }

  @override
  Future<void> setBoardBackground(String boardId, String? fileId) async {
    _check('board background $boardId $fileId');
    _setBoard(boardId, background: (fileId,));
  }

  @override
  Future<BoardDetails> openBoard(String boardId) async {
    _check('open board $boardId');
    return _setBoard(boardId, isOpen: true);
  }

  @override
  Future<void> closeBoard(String boardId) async {
    _check('close board $boardId');
    if (_setBoard(boardId, isOpen: false).isKept) return;
    boardList.remove(boardId);
  }

  @override
  Future<void> deleteBoard(String boardId) async {
    _check('delete board $boardId');
    boardList.remove(boardId);
  }

  @override
  Future<void> muteServer(String serverId, bool on) async {
    _check('mute $serverId $on');
    notifications = notifications.withServerMuted(serverId, on);
  }

  @override
  Future<void> muteChannel(String channelId, bool on) async {
    _check('mute $channelId $on');
    notifications = notifications.withChannelMuted(channelId, on);
  }

  @override
  Future<void> followStreams(String userId, bool on) async {
    _check('follow streams of $userId $on');
    notifications = notifications.withStreamFollow(userId, on);
  }

  @override
  void close() => log.add('close');
}
