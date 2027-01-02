import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/encryption_status.dart';

void main() {
  CallPerson person(
    String id, {
    bool isMuted = false,
    bool isEncrypted = true,
    bool isSilent = false,
  }) => CallPerson(
    id: id,
    name: id,
    isMe: id == 'me',
    isMuted: isMuted,
    isEncrypted: isEncrypted,
    isSilent: isSilent,
  );
  CallShare share({bool isMine = false, bool isEncrypted = true}) => CallShare(
    id: 'share',
    name: 'tess',
    isMine: isMine,
    isEncrypted: isEncrypted,
  );
  EncryptionStatus inCall(
    List<CallPerson> people, {
    List<CallShare> shares = const [],
    Set<String> overdue = const {},
    bool isMoving = false,
  }) => EncryptionStatus.of(
    CallState(
      phase: CallPhase.inCall,
      people: people,
      shares: shares,
      overdue: overdue,
      isMoving: isMoving,
      notPrivate: null,
    ),
  );

  EncryptionStep during(CallPhase phase, {NotPrivate? notPrivate}) =>
      EncryptionStatus.of(
        CallState(phase: phase, people: [person('me')], notPrivate: notPrivate),
      ).step;

  test('waits for nobody while our own sound is held back for a move', () {
    final people = [person('me', isEncrypted: false), person('tess')];
    final shares = [share(isMine: true, isEncrypted: false)];
    EncryptionStep step({required bool isMoving}) =>
        inCall(people, shares: shares, isMoving: isMoving).step;
    expect(step(isMoving: true), EncryptionStep.encrypted);
    expect(step(isMoving: false), EncryptionStep.checking);
    people.add(person('mako', isEncrypted: false));
    expect(step(isMoving: true), EncryptionStep.checking);
  });

  test('is never encrypted without a connection or keys', () {
    expect(during(CallPhase.joining), EncryptionStep.joining);
    expect(during(CallPhase.reconnecting), EncryptionStep.reconnecting);
    expect(
      during(CallPhase.inCall, notPrivate: NotPrivate.agreeing),
      EncryptionStep.checking,
    );
    expect(during(CallPhase.inCall), EncryptionStep.encrypted);
  });

  test('is encrypted only once everything was checked', () {
    expect(inCall([]).step, EncryptionStep.checking);
    final ben = person('ben', isEncrypted: false);
    expect(inCall([person('me'), ben]).step, EncryptionStep.checking);
    expect(
      inCall([person('me')], shares: [share(isEncrypted: false)]).step,
      EncryptionStep.checking,
    );
    expect(
      inCall([person('me'), person('ben')], shares: [share()]).step,
      EncryptionStep.encrypted,
    );
  });

  test('waits for the sound of someone who sends none yet', () {
    final ben = person('ben', isEncrypted: false, isSilent: true);
    expect(inCall([person('me'), ben]).step, EncryptionStep.waiting);
    expect(inCall([person('me'), ben]).words, 'Waiting for sound');
    final tess = person('tess', isEncrypted: false);
    expect(inCall([ben, tess]).step, EncryptionStep.checking);
    expect(inCall([ben, tess], overdue: {'tess'}).step, EncryptionStep.failing);
    expect(
      inCall([ben], shares: [share(isEncrypted: false)]).step,
      EncryptionStep.checking,
    );
    final muted = person(
      'ben',
      isEncrypted: false,
      isSilent: true,
      isMuted: true,
    );
    expect(inCall([person('me'), muted]).step, EncryptionStep.encrypted);
    // Their own microphone stopped after its encryption was checked.
    expect(
      inCall([person('me', isSilent: true)]).step,
      EncryptionStep.encrypted,
    );
  });

  test('says nothing of people who send nothing', () {
    final ben = person('ben', isMuted: true, isEncrypted: false);
    expect(inCall([person('me'), ben]).step, EncryptionStep.encrypted);
    expect(inCall([ben]).step, EncryptionStep.ready);
    // Muted since it was overdue.
    expect(inCall([ben], overdue: {'ben'}).step, EncryptionStep.ready);
  });

  test('names what stays closed', () {
    final everyone = [
      for (final id in ['me', 'ben', 'tess']) person(id, isEncrypted: false),
    ];
    final both = inCall(
      everyone,
      shares: [share(isEncrypted: false)],
      overdue: {'ben', 'tess', 'share'},
    );
    expect(both.step, EncryptionStep.failing);
    expect(both.blocked.map((one) => one.id), ['ben', 'tess', 'share']);
    expect(both.words, 'Problem with 2 people');
    String words(Set<String> overdue, {bool isMine = false}) => inCall(
      everyone,
      shares: [share(isMine: isMine, isEncrypted: false)],
      overdue: overdue,
    ).words;
    expect(words({'ben'}), "Problem with ben's sound");
    expect(words({'share'}), "Problem with tess's screen");
    expect(words({'tess', 'share'}), "Problem with tess's sound");
    expect(words({'me'}), 'Problem with your sound');
    expect(words({'share'}, isMine: true), 'Problem with your screen');
  });

  test('is never private with a typed key', () {
    const state = CallState(
      phase: CallPhase.inCall,
      notPrivate: NotPrivate.typedKey,
    );
    expect(EncryptionStatus.of(state).step, EncryptionStep.testKey);
  });
}
