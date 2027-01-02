import 'package:flutter_test/flutter_test.dart';
import 'package:null9/setup_check/findings.dart';

final _now = DateTime.utc(2027, 1, 1);

Certificate _lasting(int days, {int of = 90}) => (
  from: _now.add(Duration(days: days - of)),
  until: _now.add(Duration(days: days, hours: 1)),
);

/// All is well, as seen from outside.
final _fine = SetupFindings(
  origin: Origin.outside,
  hasFront: true,
  certificate: _lasting(70),
  isLive: true,
  passesLive: true,
  voice: CallResult.through,
  secondWay: CallResult.through,
  findsOwnAddress: true,
  hasUpload: true,
  uploadMbps: 38.7,
);

const _host = 'voice.example.org';

SetupLine? _line(SetupFindings findings, SetupPart part) => findings.resultOf(
  part,
  host: _host,
  now: _now,
  dateText: (day) => '${day.day}.${day.month}.',
);

SetupState? _state(SetupFindings findings, SetupPart part) =>
    _line(findings, part)?.state;

void main() {
  test('says so when everything gets through', () {
    for (final part in SetupPart.values) {
      expect(_state(_fine, part), SetupState.fine, reason: part.name);
      expect(_line(_fine, part)!.todo, isNull);
    }
    expect(_fine.adviceFor(_host).title, 'Everything gets through');
    expect(
      _line(_fine, SetupPart.upload)!.words,
      'At least 38 Mbit/s. Enough for 4 viewers of a stream with 8 Mbit/s',
    );
    expect(
      _line(_fine, SetupPart.certificate)!.words,
      'Lasts until 12.3., and renews itself',
    );
  });

  test('knows nothing before it looked', () {
    const nothing = SetupFindings();
    expect(nothing.done, 0);
    for (final part in SetupPart.values) {
      expect(_line(nothing, part), isNull, reason: part.name);
    }
  });

  group('the ports for voice from outside', () {
    SetupFindings ports({
      required bool udp,
      required bool own,
      required bool tcp,
    }) => _fine.copyWith(
      voice: udp ? CallResult.through : CallResult.blocked,
      secondWay: tcp ? CallResult.through : CallResult.blocked,
      findsOwnAddress: own,
    );

    test('with the first one open, voice works', () {
      for (final own in [true, false]) {
        for (final tcp in [true, false]) {
          final found = ports(udp: true, own: own, tcp: tcp);
          expect(_state(found, SetupPart.voice), SetupState.fine);
          expect(
            _state(found, SetupPart.ownAddress),
            own ? SetupState.fine : SetupState.worthALook,
          );
          expect(
            _state(found, SetupPart.secondWay),
            tcp ? SetupState.fine : SetupState.worthALook,
          );
        }
      }
    });

    test('blames the router when other UDP gets through', () {
      for (final tcp in [true, false]) {
        final found = ports(udp: false, own: true, tcp: tcp);
        expect(_state(found, SetupPart.voice), SetupState.broken);
      }
      final advice = ports(udp: false, own: true, tcp: true).adviceFor(_host);
      expect(advice.title, "Voice doesn't get through on port 7882");
      expect(
        advice.text,
        'Forward port 7882, UDP, in your router to the machine that runs Null9. '
        'Until then, calls take the slower second way.',
      );
      expect(advice.guide, 'what-you-need');
    });

    test('suspects this network when no UDP gets through at all', () {
      final found = ports(udp: false, own: false, tcp: true);
      expect(_state(found, SetupPart.voice), SetupState.worthALook);
      expect(
        _line(found, SetupPart.voice)!.todo,
        startsWith('Check again from another network'),
      );
      expect(found.adviceFor(_host).state, SetupState.worthALook);
    });

    test('says that nobody can talk when all are closed', () {
      for (final own in [true, false]) {
        final found = ports(udp: false, own: own, tcp: false);
        final advice = found.adviceFor(_host);
        expect(advice.title, 'Nobody can talk from outside');
        expect(advice.text, contains('7882, UDP, and 7881, TCP'));
        expect(_state(found, SetupPart.voice), SetupState.broken);
        expect(_state(found, SetupPart.secondWay), SetupState.broken);
      }
    });

    test('waits for the other ways before it blames anything', () {
      const first = SetupFindings(
        origin: Origin.outside,
        voice: CallResult.blocked,
      );
      expect(_line(first, SetupPart.voice), isNull);
      final second = first.copyWith(secondWay: CallResult.through);
      expect(_line(second, SetupPart.voice), isNull);
      final all = second.copyWith(findsOwnAddress: true);
      expect(_state(all, SetupPart.voice), SetupState.broken);
    });

    test('names the firewall and no router over Tailscale', () {
      final found = ports(
        udp: false,
        own: true,
        tcp: false,
      ).copyWith(origin: Origin.tailscale);
      expect(found.adviceFor(_host).text, isNot(contains('router')));
      expect(_line(found, SetupPart.voice)!.todo, contains('firewall'));
    });
  });

  test('says nothing about a port when the test call could not start', () {
    final found = _fine.copyWith(
      voice: CallResult.notStarted,
      secondWay: CallResult.notStarted,
    );
    expect(_state(found, SetupPart.voice), SetupState.notKnown);
    expect(_state(found, SetupPart.secondWay), SetupState.notKnown);
    expect(found.adviceFor(_host).title, 'Nothing wrong so far');
  });

  test('says when the part for calls does not answer', () {
    for (final origin in [Origin.outside, Origin.sameHouse]) {
      final found = _fine.copyWith(
        origin: origin,
        voice: CallResult.noAnswer,
        secondWay: CallResult.noAnswer,
      );
      expect(_state(found, SetupPart.voice), SetupState.broken);
      expect(found.adviceFor(_host).title, 'Nobody can start a call');
    }
  });

  group('in the same house', () {
    final home = _fine.copyWith(origin: Origin.sameHouse);

    test('never calls anything fine that depends on the router', () {
      expect(home.parts, isNot(contains(SetupPart.secondWay)));
      expect(home.parts, isNot(contains(SetupPart.ownAddress)));
      for (final part in [
        SetupPart.address,
        SetupPart.voice,
        SetupPart.upload,
      ]) {
        expect(_state(home, part), SetupState.notKnown, reason: part.name);
      }
      expect(_state(home, SetupPart.certificate), SetupState.fine);
      expect(
        home.adviceFor(_host).title,
        'You are in the same house as your server',
      );
    });

    test('does not blame a router that can not reach itself', () {
      final found = home.copyWith(voice: CallResult.blocked);
      expect(_state(found, SetupPart.voice), SetupState.worthALook);
      expect(found.isNobodyHeard, isFalse);
      expect(
        found.adviceFor(_host).title,
        'You are in the same house as your server',
      );
    });

    test('still says what is broken', () {
      final found = home.copyWith(isLive: false, passesLive: false);
      expect(found.adviceFor(_host).title, 'Messages come late');
    });
  });

  test('says when a provider shares the address', () {
    final found = _fine.copyWith(origin: Origin.sharedAddress);
    expect(_state(found, SetupPart.address), SetupState.broken);
    expect(
      found.adviceFor(_host).title,
      'Nobody can reach your server from outside',
    );
    expect(found.adviceFor(_host).guide, 'reach-it-over-tailscale');
  });

  test('says when a certificate should have been renewed', () {
    SetupLine line(Certificate? certificate) => _line(
      SetupFindings(hasFront: true, certificate: certificate),
      SetupPart.certificate,
    )!;
    expect(line(_lasting(6)).state, SetupState.worthALook);
    expect(
      line(_lasting(6)).words,
      'It ends in 6 days, and should have been renewed',
    );
    expect(line(_lasting(1)).words, startsWith('It ends in 1 day,'));
    expect(line(_lasting(0)).words, startsWith('It ends in less than a day,'));
    expect(line(_lasting(7)).state, SetupState.fine);
    // Some never last longer than a week.
    expect(line(_lasting(3, of: 6)).state, SetupState.fine);
    expect(line(_lasting(300, of: 365)).words, isNot(contains('renews')));
    expect(line(null).state, SetupState.notKnown);
  });

  test('tells a proxy without WebSockets from live news that is away', () {
    final stopped = _fine.copyWith(isLive: false, passesLive: false);
    expect(_state(stopped, SetupPart.live), SetupState.broken);
    expect(
      _line(stopped, SetupPart.live)!.todo,
      'Turn on WebSockets for $_host in your proxy.',
    );
    final away = _fine.copyWith(isLive: false, passesLive: true);
    expect(_state(away, SetupPart.live), SetupState.worthALook);
  });

  test('says for how many viewers the upload is enough', () {
    String words(double mbps) =>
        _line(_fine.copyWith(uploadMbps: mbps), SetupPart.upload)!.words;
    expect(words(8), contains('Enough for 1 viewer of'));
    expect(
      words(4.27),
      'At least 4.2 Mbit/s. Enough for voice, and for no viewer of a stream '
      'with 8 Mbit/s',
    );
    expect(words(4), startsWith('At least 4 Mbit/s'));
    expect(
      _state(_fine.copyWith(uploadMbps: 4), SetupPart.upload),
      SetupState.worthALook,
    );
    final leftOut = SetupFindings(
      origin: Origin.outside,
      hasFront: true,
      certificate: _lasting(70),
      isLive: true,
      voice: CallResult.through,
      secondWay: CallResult.through,
      findsOwnAddress: true,
      hasUpload: true,
      leavesOutUpload: true,
    );
    expect(_line(leftOut, SetupPart.upload)!.words, 'Left out, as you chose');
    // That was the person's choice, so nothing is open.
    expect(leftOut.adviceFor(_host).state, SetupState.fine);
  });

  group('the text to copy', () {
    test('is as in the design', () {
      expect(
        _fine
            .copyWith(voice: CallResult.blocked)
            .copied(app: '0.5.2', server: '0.5.2', now: _now),
        'Null9 0.5.2, server 0.5.2, from outside\n'
        'Address: fine\n'
        'Certificate: fine, 70 days\n'
        'Live news: fine\n'
        '7882 UDP: broken, no answer\n'
        '7881 TCP: fine\n'
        '3478 UDP: fine\n'
        'Upload: at least 38 Mbit/s',
      );
    });

    test('has only words and numbers from here, whatever was found', () {
      // The findings hold no name, address or key at all, so the text can't either. This
      // fails when someone adds a word that is not on the list.
      final allowed = RegExp(
        r'^(Null9|server|Address|Certificate|Live news|Voice|7882 UDP|7881 TCP|'
        r'3478 UDP|Upload|from outside|from the same house|with a shared address|'
        r'over Tailscale|place not known|not known|not checked|not measured|'
        r'not there|left out|none|fine|broken|worth a look|works at home|'
        r'no answer|no part for calls|no test call|stopped|by a proxy|'
        r'shared by the provider|someone else was in the room|at least|Mbit/s|'
        r'days|-?\d+(\.\d+)*|[:,\s])+$',
      );
      for (final origin in [null, ...Origin.values]) {
        for (final call in [null, ...CallResult.values]) {
          for (final live in [null, true, false]) {
            final found = SetupFindings(
              origin: origin,
              hasFront: live != null,
              certificate: live ?? false ? _lasting(5) : null,
              isLive: live,
              passesLive: live,
              voice: call,
              secondWay: call,
              findsOwnAddress: live,
              uploadMbps: live ?? false ? 4.25 : null,
              leavesOutUpload: live == false,
            );
            final text = found.copied(
              app: '0.5.2',
              server: live ?? false ? '0.5.2' : null,
              now: _now,
            );
            expect(text, matches(allowed));
          }
        }
      }
    });
  });
}
