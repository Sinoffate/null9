import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/people_in_call.dart';

/// Someone as the media server describes them, who sends sound with the keys of [keys].
Sender _sender(
  String identity, {
  String? keys,
  bool isMe = false,
  bool isOpen = true,
  bool isTalking = false,
  bool isMuted = false,
  bool isSoundboard = false,
  bool isLine = false,
  bool isSilent = false,
}) => Sender(
  identity: identity,
  name: 'Name from the media server',
  isMe: isMe,
  isMuted: isMuted,
  tracks: [
    (
      owner: keys ?? identity,
      isAudio: true,
      isSoundboard: isSoundboard,
      isLine: isLine,
      isOpen: isOpen,
      isTalking: isTalking,
      isSilent: isSilent,
    ),
  ],
);

void main() {
  const names = {'1': 'Me', '2': 'Ann', '3': 'Mal'};
  List<CallPerson> people(
    List<Sender> senders, {
    List<String> withKeys = const ['1:a', '2:b', '3:c'],
  }) => peopleInCall(
    me: '1:a',
    senders: senders,
    withKeys: withKeys,
    deviceKeys: {for (final id in withKeys) id: 'key of $id'},
    nameOf: (userId) => names[userId] ?? '',
    volumes: const {'2:b': 0.5},
    isMuted: false,
  );
  final me = _sender('1:a', isMe: true);

  test('names come from the Null9 server', () {
    final all = people([me, _sender('2:b'), _sender('3:c')]);
    expect(all.map((one) => one.name), ['Me', 'Ann', 'Mal']);
    expect(all.map((one) => one.isMe), [true, false, false]);
    expect(all.every((one) => one.isEncrypted && one.isConnected), isTrue);
    expect(all[1].volume, 0.5);
  });

  test('someone from whom no sound comes is silent, and never encrypted', () {
    final all = people([
      me,
      _sender('2:b', isOpen: false, isSilent: true),
      _sender('3:c', isOpen: false),
    ]);
    expect(all.map((one) => one.isSilent), [false, true, false]);
    expect(all.map((one) => one.isEncrypted), [true, false, false]);
  });

  test('someone who was checked may be quiet', () {
    final all = people([
      _sender('1:a', isMe: true, isSilent: true),
      _sender('2:b', isSilent: true),
    ]);
    // Our own microphone always gives sound when it works.
    expect(all.map((one) => one.isSilent), [true, false, false]);
    expect(all[1].isEncrypted, isTrue);
  });

  test('a soundboard says nothing about a silent microphone', () {
    final all = people([
      me,
      _sender('2:b', isOpen: false, isSilent: true),
      _sender('2:b:share', keys: '2:b', isSoundboard: true),
      _sender('3:c', isSoundboard: true, isOpen: false, isSilent: true),
    ]);
    expect(all[1].isSilent, isTrue);
    expect(all[1].isEncrypted, isFalse);
    expect(all[2].isSilent, isFalse);
  });

  test('a share part is never someone in the call', () {
    final all = people([me, _sender('2:b'), _sender('2:b:share')]);
    expect(all.map((one) => one.id), ['1:a', '2:b', '3:c']);

    final silent = Sender(
      identity: '3:c:share',
      name: '',
      isMe: false,
      isMuted: true,
      tracks: const [],
    );
    final mal = people([me, silent]).last;
    expect(mal.isConnected, isFalse);
    expect(mal.isEncrypted, isFalse);
  });

  test('someone who only watches is never in the call', () {
    const viewer = Sender(
      identity: '4:d:watch',
      name: '',
      isMe: false,
      isMuted: true,
      tracks: [],
    );
    final all = people([me, viewer]);
    expect(all.map((one) => one.id), ['1:a', '2:b', '3:c']);
  });

  test('a picture has its own keys and says nothing about a person', () {
    SentTrack picture(String owner) => (
      owner: owner,
      isAudio: false,
      isSoundboard: false,
      isLine: false,
      isOpen: false,
      isTalking: false,
      isSilent: false,
    );
    Sender withPicture(Sender one, String owner) => Sender(
      identity: one.identity,
      name: one.name,
      isMe: one.isMe,
      isMuted: one.isMuted,
      tracks: [...one.tracks, picture(owner)],
    );
    final all = people([
      withPicture(me, '1:a'),
      withPicture(_sender('2:b'), 'watch:g'),
    ]);
    expect(all.map((one) => one.id), ['1:a', '2:b', '3:c']);
    expect(all.take(2).every((one) => one.isEncrypted), isTrue);
  });

  test('sound that uses the keys of a person is shown for them', () {
    final all = people([me, _sender('2:b:share', keys: '3:c')]);
    final mal = all.singleWhere((one) => one.id == '3:c');
    expect(mal.isConnected, isTrue);
    expect(mal.isEncrypted, isTrue);
  });

  test('device keys follow the keys, not the media server', () {
    final all = people(
      [me, _sender('3:c', keys: '2:b'), _sender('4:d')],
      withKeys: ['1:a', '2:b'],
    );
    expect(
      {for (final one in all) one.id: one.deviceKey},
      {'1:a': 'key of 1:a', '2:b': 'key of 2:b', '4:d': null},
    );
  });

  test('sound belongs to the person whose keys it uses', () {
    // The media server says that Mal, who is talking, is now called Ann.
    final all = people([
      me,
      _sender('2:b', isMuted: true),
      _sender('2:b', keys: '3:c', isTalking: true),
    ]);
    expect(all.map((one) => one.id), ['1:a', '2:b', '3:c']);
    final [_, ann, mal] = all;
    expect((ann.isTalking, ann.isMuted, ann.isConnected), (false, true, true));
    expect((mal.isTalking, mal.isMuted, mal.isConnected), (true, false, true));
  });

  test('two people do not swap when the media server swaps their names', () {
    final all = people([
      me,
      _sender('3:c', keys: '2:b', isTalking: true),
      _sender('2:b', keys: '3:c'),
    ]);
    final ann = all.singleWhere((one) => one.id == '2:b');
    final mal = all.singleWhere((one) => one.id == '3:c');
    expect((ann.name, ann.isTalking), ('Ann', true));
    expect((mal.name, mal.isTalking), ('Mal', false));
  });

  test('we stay ourselves, whatever the media server calls us', () {
    final all = people([_sender('2:b', keys: '1:a', isMe: true)]);
    expect(all.where((one) => one.isMe).single.id, '1:a');
    expect(all.singleWhere((one) => one.id == '2:b').isConnected, isFalse);
  });

  test('sound that may not be played is not talking', () {
    final ann = people([me, _sender('2:b', isOpen: false, isTalking: true)])[1];
    expect((ann.isTalking, ann.isEncrypted), (false, false));
  });

  test('a soundboard is not a voice', () {
    final ann = people([
      me,
      _sender('2:b', isTalking: true, isSoundboard: true),
    ])[1];
    expect(
      (ann.isPlayingSound, ann.isTalking, ann.isEncrypted),
      (true, false, false),
    );
  });

  test('a typed line shows, and a voice never passes for one', () {
    CallPerson ann({required bool isSoundboard}) => people([
      me,
      _sender('2:b', isTalking: true, isSoundboard: isSoundboard, isLine: true),
    ])[1];
    expect(ann(isSoundboard: true).isReadingOut, isTrue);
    expect(ann(isSoundboard: true).isTalking, isFalse);
    expect(ann(isSoundboard: false).isReadingOut, isFalse);
    expect(ann(isSoundboard: false).isTalking, isTrue);
  });

  test('a soundboard belongs to the person whose keys it uses', () {
    final all = people([
      me,
      _sender('2:b'),
      _sender('3:c', keys: '2:b', isTalking: true, isSoundboard: true),
    ]);
    expect([for (final one in all) one.isPlayingSound], [false, true, false]);
  });

  test('shows those who only have keys, and those who have none', () {
    final all = people(
      [me, _sender('3:c', isOpen: false)],
      withKeys: ['1:a', '2:b'],
    );
    expect(all.map((one) => one.id), ['1:a', '3:c', '2:b']);
    expect(all.map((one) => one.isConnected), [true, true, false]);
    expect(all[1].isEncrypted, isFalse);
    expect(all[2].isMuted, isTrue);
  });

  test('a test call only has the names from the media server', () {
    final all = peopleInCall(
      me: '1:a',
      senders: [me, _sender('2:b')],
      withKeys: const [],
      deviceKeys: const {},
      nameOf: null,
      volumes: const {},
      isMuted: true,
    );
    expect(all.map((one) => one.name).toSet(), {'Name from the media server'});
    expect(all.first.isMuted, isTrue);
  });
}
