import 'dart:async';

import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/incidents/incident.dart';
import 'package:null9/incidents/incident_api.dart';

import '../fake_null9_api.dart';

/// What broke on a [FakeIncidentApi].
class FakeIncident {
  FakeIncident({
    required this.id,
    required this.line,
    required this.nonce,
    required this.beganAt,
    required this.inCharge,
    required this.held,
    this.hasVoice = true,
    this.isNew = false,
  });

  final String id;
  final String line;
  final String nonce;
  final DateTime beganAt;

  /// What this person may do in its text channel while it is broken.
  final Set<String> held;
  String? inCharge;
  DateTime? endedAt;
  bool hasVoice;
  bool isNew;
  final List<TimelineEntry> entries = [];

  String get channelId => 'text-$id';
  String get voiceId => 'voice-$id';
}

/// Keeps what broke as the server does, and notes each request in the log of the whole fake.
class FakeIncidentApi implements IncidentApi {
  FakeIncidentApi(this._server);

  final FakeNull9Api _server;

  /// By id.
  final Map<String, FakeIncident> all = {};

  /// Which message tells how each one went.
  final Map<String, String> writeUps = {};

  /// When each typed entry happened, as the app said.
  final List<DateTime?> times = [];

  /// Thrown by every request about them while it is set.
  ApiException? failure;

  /// Makes the next change work, and then loses its answer.
  bool losesNextAnswer = false;

  /// What happens just before the next one ends.
  void Function()? beforeEnd;

  /// Tells the app of a message that changed, as the server does.
  void Function(Message message)? onMessage;
  int _count = 0;
  int _entries = 0;

  void _note(String what) {
    _server.check(what);
    if (failure case final failure?) throw failure;
  }

  void _answer() {
    if (!losesNextAnswer) return;
    losesNextAnswer = false;
    throw ApiException.offline;
  }

  String _nameOf(String id) =>
      _server.memberList.firstWhere((member) => member.id == id).displayName;

  /// Someone opens the channels for something that broke. Mako does by default.
  FakeIncident add(
    String line, {
    String by = 'mako',
    String? inCharge,
    Duration ago = Duration.zero,
    String nonce = '',
    bool isNew = false,
    bool hasVoice = true,
    Set<String> held = FakeNull9Api.everything,
  }) {
    final at = DateTime.now().subtract(ago);
    final made = FakeIncident(
      id: 'i${++_count}',
      line: line,
      nonce: nonce,
      beganAt: at,
      inCharge: inCharge ?? by,
      held: held,
      hasVoice: hasVoice,
      isNew: isNew,
    );
    all[made.id] = made;
    note(made, EntryKind.opened, by: by, at: at, person: made.inCharge);
    tellChannels();
    return made;
  }

  TimelineEntry note(
    FakeIncident one,
    EntryKind kind, {
    required String by,
    DateTime? at,
    String? person,
    Message? message,
    String words = '',
  }) {
    final entry = TimelineEntry(
      id: 'e${++_entries}',
      kind: kind,
      at: at ?? DateTime.now(),
      addedBy: by,
      addedByName: _nameOf(by),
      personName: person == null ? null : _nameOf(person),
      message: message,
      words: words,
    );
    one.entries
      ..add(entry)
      ..sort((a, b) => a.at.compareTo(b.at));
    return entry;
  }

  Incident read(FakeIncident one) => Incident(
    id: one.id,
    channelId: one.channelId,
    voiceChannelId: one.hasVoice ? one.voiceId : null,
    beganAt: one.beganAt,
    endedAt: one.endedAt,
    inCharge: one.inCharge,
    inChargeName: one.inCharge == null ? null : _nameOf(one.inCharge!),
    isNew: one.isNew,
  );

  /// Someone else says that it works again.
  void endedBy(FakeIncident one, String by) {
    one.endedAt = DateTime.now();
    note(one, EntryKind.ended, by: by, at: one.endedAt);
    tellChannels();
  }

  /// Puts the channels of everything that broke behind the others, as they are now.
  void tellChannels() {
    final server = _server.serverList.first;
    final ids = {
      for (final one in all.values) ...[one.channelId, one.voiceId],
    };
    _server.serverList = [
      server.withChannels([
        for (final channel in server.channels)
          if (!ids.contains(channel.id)) channel,
        for (final one in all.values) ...[
          Channel(
            id: one.channelId,
            name: one.line,
            kind: ChannelKind.text,
            topic: one.line,
            position: 900,
            incident: read(one),
            permissions: one.endedAt == null
                ? one.held
                : one.held.difference(const {
                    'send_messages',
                    'attach_files',
                    'add_reactions',
                    'pin_messages',
                  }),
          ),
          if (one.hasVoice)
            Channel(
              id: one.voiceId,
              name: one.line,
              kind: ChannelKind.voice,
              position: 901,
              permissions: const {'view_channel', 'connect', 'speak'},
            ),
        ],
      ]),
      ..._server.serverList.skip(1),
    ];
  }

  /// Tells the app that a message went into a timeline or out of it.
  void _mark(String messageId, {required bool isInTimeline}) {
    final at = _server.posted.indexWhere((m) => m.id == messageId);
    final old = _server.posted[at];
    final now = _server.posted[at] = Message(
      id: old.id,
      channelId: old.channelId,
      seq: old.seq,
      authorId: old.authorId,
      authorName: old.authorName,
      body: old.body,
      nonce: old.nonce,
      createdAt: old.createdAt,
      isInTimeline: isInTimeline,
    );
    onMessage?.call(now);
  }

  FakeIncident _find(String id) =>
      all[id] ?? (throw const ApiException(ApiProblem.notFound, 'Not found.'));

  @override
  Future<Incident> open(
    String serverId, {
    required String line,
    required String roleId,
    required String inCharge,
    required String nonce,
  }) async {
    _note('open incident $line for $roleId, $inCharge leads');
    final known = all.values.where((one) => one.nonce == nonce).firstOrNull;
    final made =
        known ??
        add(line, by: _server.account.id, inCharge: inCharge, nonce: nonce);
    _answer();
    return read(made);
  }

  @override
  Future<IncidentTimeline> show(String id) async {
    _note('incident $id');
    final one = _find(id);
    return (
      incident: read(one),
      entries: [
        for (final entry in one.entries)
          TimelineEntry(
            id: entry.id,
            kind: entry.kind,
            at: entry.at,
            addedBy: entry.addedBy,
            addedByName: entry.addedByName,
            personName: entry.personName,
            message: entry.message == null
                ? null
                : _server.posted.firstWhere((m) => m.id == entry.message!.id),
            words: entry.words,
          ),
      ],
    );
  }

  @override
  Future<void> addMessage(String id, String messageId) async {
    _note('add message $messageId to $id');
    final message = _server.posted.firstWhere((m) => m.id == messageId);
    note(
      _find(id),
      EntryKind.message,
      by: _server.account.id,
      at: message.createdAt,
      message: message,
    );
    _mark(messageId, isInTimeline: true);
    _answer();
  }

  @override
  Future<void> addWords(String id, String words, {DateTime? at}) async {
    _note('add words to $id: $words');
    times.add(at);
    note(
      _find(id),
      EntryKind.words,
      by: _server.account.id,
      at: at,
      words: words,
    );
    _answer();
  }

  @override
  Future<void> removeEntry(String id, String entryId) async {
    _note('remove entry $entryId');
    final entries = _find(id).entries;
    final gone = entries.firstWhere((entry) => entry.id == entryId);
    entries.remove(gone);
    if (gone.message case final message?) {
      _mark(message.id, isInTimeline: false);
    }
  }

  @override
  Future<Incident> takeOver(String id, {required String? insteadOf}) async {
    _note('take over $id from $insteadOf');
    final one = _find(id);
    if (one.inCharge != insteadOf) {
      throw const ApiException(
        ApiProblem.conflict,
        'Someone else is in charge by now.',
      );
    }
    one.inCharge = _server.account.id;
    note(one, EntryKind.takenOver, by: _server.account.id);
    tellChannels();
    return read(one);
  }

  @override
  Future<Incident> end(String id, {String? writeUpId}) async {
    _note('end $id${writeUpId == null ? '' : ' with $writeUpId'}');
    final one = _find(id);
    final before = beforeEnd;
    beforeEnd = null;
    before?.call();
    if (one.endedAt != null) {
      throw const ApiException(ApiProblem.conflict, 'This is over already.');
    }
    one.endedAt = DateTime.now();
    note(one, EntryKind.ended, by: _server.account.id, at: one.endedAt);
    if (writeUpId != null) writeUps[id] = writeUpId;
    tellChannels();
    _answer();
    return read(one);
  }

  @override
  Future<Incident> openAgain(String id) async {
    _note('open $id again');
    final one = _find(id)
      ..endedAt = null
      ..hasVoice = true;
    note(one, EntryKind.openedAgain, by: _server.account.id);
    tellChannels();
    return read(one);
  }

  @override
  Future<void> seen(String id) async {
    _note('seen incident $id');
    _find(id).isNew = false;
    tellChannels();
  }
}
