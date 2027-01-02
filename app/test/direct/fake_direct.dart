import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/direct/direct_gifts.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/two_factor/models.dart';
import 'package:null9/voice_messages/voice_draft.dart';

import '../fake_null9_api.dart' show said;

const tess = DirectPerson(id: 'tess', name: 'Tess', username: 'tess');
const mako = DirectPerson(id: 'mako', name: 'Mako', username: 'mako');
const vee = DirectPerson(id: 'vee', name: 'Vee', username: 'vee');

DirectDevice deviceOf(
  DirectPerson person, {
  DirectTrust trust = DirectTrust.notCompared,
  String key = '1',
}) => DirectDevice(
  userId: person.id,
  deviceKey: '${person.id}-$key',
  trust: trust,
);

/// Private conversations without keys or a server. A test says what is there.
class FakeDirect extends ChangeNotifier implements DirectMessages {
  final log = <String>[];

  @override
  DirectAccess access = DirectAccess.ready;

  @override
  List<FakeChat> chats = [];

  /// Those that nobody wrote in yet.
  final started = <FakeChat>[];
  final people = {
    for (final person in [tess, mako, vee]) person.id: person,
  };

  @override
  bool? connectDirectly = false;
  @override
  bool asksToConnect = false;
  @override
  Future<void> setConnectDirectly(bool isOn) async {
    await did('connect directly $isOn');
    change(() {
      connectDirectly = isOn;
      asksToConnect = false;
    });
  }

  final arriving = StreamController<DirectArrival>.broadcast();
  final clearing = StreamController<String>.broadcast();
  ApiException? problem;
  bool? hasErased;

  /// Why closing goes wrong.
  Exception? closeFailure;

  void change(void Function() how) {
    how();
    notifyListeners();
  }

  FakeChat add(FakeChat chat) {
    change(() => chats = [chat, ...chats]);
    return chat;
  }

  Future<void> did(String what) async {
    log.add(what);
    if (problem case final problem?) throw problem;
  }

  @override
  FakeChat chatWith(String userId) =>
      [...chats, ...started]
          .where((chat) => !chat.isGroup && chat.others.single.id == userId)
          .firstOrNull ??
      _start(FakeChat(others: [people[userId]!], direct: this, id: null));

  @override
  FakeChat newGroup(Set<String> userIds, {String name = ''}) => _start(
    FakeChat(
      others: [for (final id in userIds) people[id]!],
      isGroup: true,
      name: name,
      direct: this,
      id: null,
    ),
  );

  FakeChat _start(FakeChat chat) {
    started.add(chat);
    return chat;
  }

  @override
  Stream<DirectArrival> get arrivals => arriving.stream;

  @override
  Stream<String> get cleared => clearing.stream;

  List<DirectFound> found = [];

  @override
  Future<List<DirectFound>> search(String words) async {
    await did('search $words');
    return found;
  }

  @override
  late final FakeGifts gifts = FakeGifts(this);

  @override
  WhoMayWrite whoMayWrite = WhoMayWrite.accepted;

  @override
  Future<void> setWhoMayWrite(WhoMayWrite choice) async {
    await did('who may write ${choice.name}');
    change(() => whoMayWrite = choice);
  }

  @override
  List<OwnDevice> ownDevices = const [
    OwnDevice(
      sessionId: 'here',
      name: 'Computer',
      state: OwnDeviceState.approved,
      isThis: true,
    ),
  ];
  final codes = <String, String>{};

  @override
  Future<void> askToBeApproved() async {
    await did('ask to be approved');
    change(() => access = DirectAccess.waiting);
  }

  @override
  Future<void> beginApproval(OwnDevice device) =>
      did('begin approval ${device.sessionId}');

  @override
  String? ownCode(OwnDevice device) => codes[device.sessionId];

  @override
  Future<bool> confirmOwnCode(OwnDevice device, {required String seen}) async {
    await did('confirm own ${device.sessionId}');
    return codes[device.sessionId] == seen;
  }

  @override
  Future<List<OwnDevice>> endDevice(OwnDevice device) async {
    await did('end ${device.sessionId}');
    return letIn[device.sessionId] ?? const [];
  }

  /// The devices that only the one with this id had let in.
  final letIn = <String, List<OwnDevice>>{};

  @override
  List<DirectCopy> copies = const [];

  @override
  Future<void> copyTo(OwnDevice device) => did('copy to ${device.sessionId}');

  @override
  Future<void> closeCopy(DirectCopy copy) async {
    await did('close copy ${copy.sessionId}');
    change(() => copies = [...copies]..remove(copy));
  }

  @override
  DirectBackup backup = const DirectBackup(state: DirectBackupState.off);

  /// The codes that were shown, in order. Each is used only once.
  final shownCodes = <FakeBackupCode>[];

  @override
  FakeBackupCode makeBackupCode() {
    final code = FakeBackupCode();
    shownCodes.add(code);
    return code;
  }

  @override
  Future<void> turnOnBackup(NewBackupCode code) async {
    await did('turn on backup');
    change(() => backup = const DirectBackup(state: DirectBackupState.on));
  }

  DirectRestored restored = const DirectRestored(messages: 0);

  /// Holds back the messages from the backup until it completes.
  Completer<void>? holdRestore;

  @override
  Future<DirectRestored> restoreBackup({String? typed}) async {
    await did('restore with $typed');
    await holdRestore?.future;
    return restored;
  }

  @override
  Future<void> deleteBackup() async {
    await did('delete backup');
    change(() => backup = const DirectBackup(state: DirectBackupState.off));
  }

  @override
  Future<void> putOffBackup() => did('put off backup');

  @override
  Future<void> startOver(Identity who, {Proof? proof}) =>
      did('start over with ${said(who)}');

  @override
  Future<void> close({required bool erases}) async {
    hasErased = erases;
    if (closeFailure case final failure?) throw failure;
  }

  @override
  Future<Uint8List> readFile(String fileId, {required int limit}) async =>
      switch (contents[fileId]) {
        final content? => Uint8List.fromList(content),
        null => throw const ApiException(
          ApiProblem.notFound,
          'It is not here.',
        ),
      };

  /// What is in shared files, by their id.
  final contents = <String, List<int>>{};

  @override
  Future<void> downloadFile(
    String fileId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  }) => did('download $fileId');
}

int _keys = 0;

class FakeChat extends ChangeNotifier implements DirectChat {
  FakeChat({
    required this.others,
    required this.direct,
    this.isGroup = false,
    this.name = '',
    this.runBy,
    this.state = DirectState.open,
    this.unread = 0,
    this.lastAt,
    this.entries = const [],
    this.hold,
    String? id = '',
  }) {
    this.id = id == '' ? 'chat-$key' : id;
    devices = [
      const DirectDevice(
        userId: 'ann',
        deviceKey: 'ann-1',
        trust: DirectTrust.verified,
        isMine: true,
        isThis: true,
        name: 'Computer',
      ),
      for (final person in others) deviceOf(person),
    ];
  }

  final FakeDirect direct;
  @override
  final String key = '${_keys++}';
  @override
  String? id;
  @override
  bool isGroup;
  @override
  List<DirectPerson> others;
  @override
  String name;
  @override
  String? runBy;
  @override
  DirectState state;
  @override
  int unread;
  @override
  DateTime? lastAt;
  @override
  int newest = 0;
  @override
  bool notifies = true;
  @override
  List<DirectEntry> entries;
  @override
  bool isLoaded = false;
  @override
  bool hasOlder = false;
  @override
  List<FakeOutgoing> outgoing = [];
  @override
  String draft = '';
  @override
  final draftFiles = ValueNotifier<List<OutgoingFile>>([]);
  @override
  final voiceDraft = ValueNotifier<VoiceDraft?>(null);
  @override
  DirectHold? hold;
  @override
  late List<DirectDevice> devices;
  final codes = <String, DirectCode>{};

  /// How often the files were read.
  int fileReads = 0;

  void change(void Function() how) {
    how();
    notifyListeners();
    direct.notifyListeners();
  }

  Future<void> did(String what) => direct.did(what);

  @override
  Future<void> setNotifies(bool notifies) async {
    await did('notifies $notifies');
    change(() => this.notifies = notifies);
  }

  @override
  Future<void> open() async {
    direct.log.add('open $key');
    if (!isLoaded) change(() => isLoaded = true);
  }

  @override
  Future<void> loadOlder() async => direct.log.add('load older');

  @override
  Future<void> loadTo(String id) async => direct.log.add('load to $id');

  @override
  Future<List<DirectMessage>> messagesWithFiles({int? before}) async {
    fileReads++;
    return [
      for (final entry in entries.reversed)
        if (entry is DirectMessage &&
            entry.files.isNotEmpty &&
            entry.voiceLength == null &&
            (before == null || entry.number < before))
          entry,
    ].take(50).toList();
  }

  @override
  void send(
    String body, {
    String? replyTo,
    List<OutgoingFile> files = const [],
  }) {
    direct.log.add(
      ['send $body', if (replyTo != null) 'to $replyTo'].join(' '),
    );
    change(
      () => outgoing = [
        ...outgoing,
        FakeOutgoing(body, replyTo: replyTo, files: files),
      ],
    );
  }

  @override
  void retry(DirectOutgoing message) => direct.log.add('retry ${message.body}');

  @override
  void discard(DirectOutgoing message) => change(
    () => outgoing = [
      for (final one in outgoing)
        if (one != message) one,
    ],
  );

  @override
  Future<void> edit(DirectMessage message, String body) =>
      did('edit ${message.id} $body');

  @override
  Future<void> delete(DirectMessage message) => did('delete ${message.id}');

  @override
  Future<void> react(
    DirectMessage message,
    String emoji, {
    required bool reacted,
  }) => did('react ${message.id} $emoji $reacted');

  @override
  void markRead() {
    if (unread == 0) return;
    direct.log.add('read $key');
    // As a real one, it may be asked while the screen is being built.
    change(() => unread = 0);
  }

  @override
  Future<void> accept() async {
    await did('accept');
    change(() => state = DirectState.open);
  }

  @override
  Future<void> decline() async {
    await did('decline');
    direct.change(
      () => direct.chats = [
        for (final chat in direct.chats)
          if (chat != this) chat,
      ],
    );
  }

  @override
  Future<void> rename(String name) => did('rename $name');

  @override
  Future<void> add(Set<String> userIds) => did('add ${userIds.join(',')}');

  @override
  Future<void> takeOut(String userId) => did('take out $userId');

  @override
  Future<void> leave({required bool keepsMessages}) =>
      did('leave, keeps $keepsMessages');

  @override
  Future<void> emptyHere() => did('empty');

  @override
  DirectCode? codeOf(DirectDevice device) => codes[device.deviceKey];

  @override
  Future<bool> confirmCode(DirectDevice device, DirectCode seen) async {
    await did('confirm ${device.deviceKey}');
    return codes[device.deviceKey] == seen;
  }

  @override
  Future<void> goOn() async {
    await did('go on');
    change(() => hold = null);
  }

  @override
  Future<void> sendAnyway(HoldNewDevice hold) async {
    await did('send anyway');
    change(() => this.hold = null);
  }

  @override
  Future<void> letStay(HoldReturned hold) async {
    await did('let stay ${hold.people.map((one) => one.id).join(',')}');
    change(() => this.hold = null);
  }

  @override
  Future<void> removeUnknown(DirectDevice device) =>
      did('remove ${device.deviceKey}');
}

class FakeOutgoing implements DirectOutgoing {
  FakeOutgoing(
    this.body, {
    this.replyTo,
    this.files = const [],
    this.state = OutgoingState.sending,
    this.progress,
  });

  @override
  late final String id = 'outgoing-$body';
  @override
  final String body;
  @override
  final String? replyTo;
  @override
  final List<OutgoingFile> files;
  @override
  final DateTime createdAt = DateTime.now();
  @override
  GiftedKey? gift;
  @override
  OutgoingState state;
  @override
  double? progress;
}

/// The keys on their way, without any sending. A test says how far each one is.
class FakeGifts implements DirectGifts {
  FakeGifts(this._direct);

  final FakeDirect _direct;
  String? text;

  /// What became of each, by the person who won.
  final states = <String, GiftState>{};

  /// What [give] leads to, by the person who won.
  final answers = <String, GiftState>{};

  /// Everything that was sent, by the person who won.
  final given = <String, GiftedKey>{};
  final ids = <String, Set<String>>{};
  final found = <String, ({DirectChat chat, String messageId})>{};

  /// Thrown by everything while it is set.
  ApiException? problem;

  void _check() {
    if (problem case final problem?) throw problem;
  }

  void tell(String userId, GiftState state) =>
      _direct.change(() => states[userId] = state);

  @override
  Future<String?> kept() async {
    _check();
    return text;
  }

  @override
  Future<void> keep(String? text) async {
    _check();
    this.text = text;
  }

  @override
  Future<GiftState> give(
    String userId, {
    required String messageId,
    required GiftedKey gift,
    bool anyway = false,
  }) async {
    _check();
    (ids[userId] ??= {}).add(messageId);
    final answer = answers[userId] ?? GiftState.sent;
    if (answer == GiftState.asks && !anyway) return states[userId] = answer;
    given[userId] = gift;
    return states[userId] = answer == GiftState.asks ? GiftState.sent : answer;
  }

  @override
  Future<GiftState> look(String userId, String messageId) async {
    _check();
    return states[userId] ?? GiftState.none;
  }

  @override
  Future<bool> takeBack(String userId, String messageId) async {
    _check();
    if (states[userId] case GiftState.sent || GiftState.arrived) return false;
    states.remove(userId);
    return true;
  }

  @override
  Future<({DirectChat chat, String messageId})?> find(String giveawayId) async {
    _check();
    return found[giveawayId];
  }
}

/// A message at [minute] past 18:00 today.
DirectMessage wrote(
  DirectPerson? person,
  String body, {
  int number = 1,
  int minute = 40,
  String? replyTo,
  List<Reaction> reactions = const [],
  bool isEdited = false,
  DateTime? saidAt,
  GiftedKey? gift,
}) => DirectMessage(
  number,
  at(18, minute),
  id: 'm$number',
  authorId: person?.id ?? 'ann',
  body: body,
  replyTo: replyTo,
  reactions: reactions,
  isEdited: isEdited,
  gift: gift,
  saidAt: saidAt,
);

DateTime at(int hour, int minute) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, hour, minute);
}

class FakeBackupCode implements NewBackupCode {
  bool isDisposed = false;

  @override
  String get text => 'K7QM-2XPA-9TRD-HW4C-M3VE-6JYN-BF8S-T5GK';

  @override
  bool isGroup(int place, String typed) =>
      text.split('-')[place] == typed.trim().toUpperCase();

  @override
  void dispose() => isDisposed = true;
}
