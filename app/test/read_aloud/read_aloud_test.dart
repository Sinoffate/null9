import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/read_aloud/read_aloud.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:speech/speech.dart';
import 'package:null9/game_news/game_news.dart';

import '../direct/fake_direct.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../sounds/fake_sound_player.dart';
import 'fake_speech.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late Settings settings;
  late FakeSpeech speech;
  late FakeSoundPlayer player;
  late AppModel app;
  late ReadAloud reader;
  late FakeAsync time;
  late DateTime start;
  late FakeDirect direct;

  DateTime now() => start.add(time.elapsed);

  void run(String name, void Function() body) => test(
    name,
    () => fakeAsync((async) {
      time = async;
      start = DateTime.now();
      api = FakeNull9Api();
      live = FakeLive();
      calls = FakeCallService();
      settings = Settings(FakeSettingsStore())
        ..isTestVersion = true
        ..triesNext = true
        ..triesLater = true;
      direct = FakeDirect();
      speech = FakeSpeech();
      player = FakeSoundPlayer();
      app = AppModel(
        store: FakeSessionStore()
          ..saved = SavedSession(
            ServerAddress.parse('voice.example.org'),
            'token',
            api.account,
          ),
        voice: voiceFor(calls),
        makeApi: (_) => api,
        connectLive: (_, _) => live.connect(),
        makeDirect: (_) => direct,
        settings: settings,
      );
      reader = ReadAloud(app: app, maker: speech, player: player, now: now);
      reader.choices
        ..isOn = true
        ..setReads('releases', isOn: true);
      unawaited(app.start());
      time.flushMicrotasks();
      live.ready({'s1': 100});
      time.elapse(const Duration(seconds: 1));
      body();
      reader.dispose();
      app.dispose();
      time.flushMicrotasks();
    }),
  );

  Message arrive(
    String body, {
    String channel = 'releases',
    String? root,
    Duration age = Duration.zero,
    NewPoll? poll,
    GamePost? news,
  }) {
    final message = api.post(channel, body, root: root, poll: poll, news: news);
    live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': message.seq,
      'kind': 'message_created',
      'message': messageJson(message, createdAt: now().subtract(age)),
    });
    time.flushMicrotasks();
    return message;
  }

  void end() {
    player.started.last.end();
    time.flushMicrotasks();
  }

  void talk({bool other = false, bool me = false, bool isDeafened = false}) {
    calls.state.value = CallState(
      phase: CallPhase.inCall,
      isDeafened: isDeafened,
      people: [
        for (final (id, isTalking) in [('me', me), ('bob:1', other)])
          CallPerson(
            id: id,
            name: id,
            isMe: id == 'me',
            isMuted: false,
            isEncrypted: true,
            isTalking: isTalking,
          ),
      ],
    );
    time.flushMicrotasks();
  }

  run('has to know who is talking only while it is on', () {
    expect(calls.followsVoices, isTrue);
    reader.choices.isOn = false;
    expect(calls.followsVoices, isFalse);
  });

  run('reads who wrote what, one after the other', () {
    arrive('Watch the *door*');
    expect(speech.spoken, hasLength(1));
    expect(speech.spoken.single, endsWith(' in releases: Watch the door'));
    expect(player.started, hasLength(1));
    arrive('It opens');
    expect(player.started, hasLength(1));
    end();
    // The same person goes on.
    expect(speech.spoken.last, 'It opens');
    end();
    time.elapse(const Duration(minutes: 1));
    arrive('Later');
    expect(speech.spoken.last, endsWith(' in releases: Later'));
  });

  run('reads only the question of a poll', () {
    arrive('Tea?', poll: (answers: ['Yes', 'No'], several: false, minutes: 60));
    expect(speech.spoken.single, endsWith(' in releases: Tea?'));
  });

  run('reads news of a game as it was written', () {
    arrive(
      'News about a game: https://store.steampowered.com/news/app/1',
      news: const GamePost(
        appId: 1,
        name: 'Rust',
        title: 'A *new* <@tess> ||map||',
        link: 'https://store.steampowered.com/news/app/1',
      ),
    );
    expect(
      speech.spoken.single,
      'Game news in releases: Rust: A *new* <@tess> ||map||',
    );
  });

  run('uses the choices about the voice', () {
    reader.choices
      ..voiceId = 'v2'
      ..volume = 0.5
      ..speed = 1.5;
    arrive('Hello');
    expect((speech.voiceId, speech.speed), ('v2', 1.5));
    expect(player.started.single.samples.first, 500);
  });

  run('reads nothing else', () {
    arrive('elsewhere', channel: 'general');
    final root = arrive('here');
    end();
    speech.spoken.clear();
    arrive('a reply', root: root.id);
    arrive('old news', age: const Duration(minutes: 3));
    arrive('...');
    reader.choices.isOn = false;
    arrive('off');
    reader.choices.isOn = true;
    settings.triesLater = false;
    arrive('not offered');
    expect(speech.spoken, isEmpty);
  });

  run('never says a spoiler', () {
    arrive('It was ||the butler||');
    expect(speech.spoken.single, isNot(contains('butler')));
  });

  run('says how many when many come at once', () {
    arrive('first');
    for (var i = 0; i < 5; i++) {
      arrive('more $i');
    }
    end();
    expect(speech.spoken, hasLength(2));
    expect(speech.spoken.last, '5 new messages in releases');
    end();
    expect(player.started, hasLength(2));
  });

  run('a key skips one message', () {
    arrive('first');
    arrive('second');
    reader.skip();
    time.flushMicrotasks();
    expect(player.started.first.isStopped, isTrue);
    expect(speech.spoken.last, 'second');
    reader.skip();
    time.flushMicrotasks();
    expect(reader.isReading, isFalse);
  });

  run('a key turns it off and on', () {
    arrive('first');
    arrive('second');
    reader.toggle();
    time.flushMicrotasks();
    expect(player.started.single.isStopped, isTrue);
    expect(speech.spoken, hasLength(1));
    reader.toggle();
    arrive('third');
    expect(speech.spoken.last, endsWith('third'));
  });

  run('waits until nobody in the call talks', () {
    talk(other: true);
    arrive('first');
    time.elapse(const Duration(seconds: 20));
    expect(player.started, isEmpty);
    talk();
    time.elapse(const Duration(milliseconds: 500));
    talk(me: true);
    time.elapse(const Duration(seconds: 2));
    expect(player.started, isEmpty);
    talk();
    time.elapse(const Duration(seconds: 1));
    expect(player.started, hasLength(1));
  });

  run('stops for someone who begins to talk, and goes on later', () {
    arrive('first');
    time.elapse(const Duration(milliseconds: 800));
    talk(other: true);
    expect(player.started.single.isStopped, isTrue);
    time.elapse(const Duration(seconds: 5));
    expect(player.started, hasLength(1));
    talk();
    time.elapse(const Duration(seconds: 1));
    expect(player.started, hasLength(2));
    // It repeats the last half second.
    expect(player.started.last.samples, hasLength(speechRate * 7 ~/ 10));
    expect(speech.spoken, hasLength(1));
    // The microphone picks up the voice itself.
    talk(me: true);
    expect(player.started.last.isStopped, isFalse);
  });

  run('says only that there was something after a long talk', () {
    talk(other: true);
    arrive('first');
    time.elapse(const Duration(minutes: 3));
    talk();
    time.elapse(const Duration(seconds: 1));
    expect(speech.spoken, ['A new message in releases']);
  });

  run('is silent for someone who is deafened', () {
    arrive('first');
    talk(isDeafened: true);
    expect(player.started.single.isStopped, isTrue);
    arrive('second');
    talk();
    time.elapse(const Duration(seconds: 2));
    expect(speech.spoken, hasLength(1));
  });

  run('forgets a message that is deleted', () {
    arrive('first');
    final second = arrive('second');
    unawaited(api.delete(second.id));
    time.flushMicrotasks();
    live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': ++api.seq,
      'kind': 'message_updated',
      'message': messageJson(
        api.posted.firstWhere((one) => one.id == second.id),
        createdAt: now(),
      ),
    });
    time.flushMicrotasks();
    end();
    expect(speech.spoken, hasLength(1));
  });

  run('stops when a channel is no longer picked, and at sign-out', () {
    arrive('first');
    reader.choices.setReads('releases', isOn: false);
    time.flushMicrotasks();
    expect(player.started.single.isStopped, isTrue);
    reader.choices.setReads('releases', isOn: true);
    arrive('second');
    unawaited(app.signOut());
    time.elapse(const Duration(seconds: 1));
    expect(player.started.last.isStopped, isTrue);
    expect(reader.isReading, isFalse);
  });

  run('tells that it failed, and goes on', () {
    speech.problem = SpeechProblem.failed;
    arrive('first');
    expect(reader.problem, SpeechProblem.failed);
    expect(reader.isReading, isFalse);
    speech.problem = null;
    arrive('second');
    expect(reader.problem, isNull);
    expect(player.started, hasLength(1));
  });

  run('gives up on a voice that hangs', () {
    speech.hold = Completer();
    arrive('first');
    time.elapse(const Duration(seconds: 16));
    expect(reader.problem, SpeechProblem.tooSlow);
    expect(reader.isReading, isFalse);
  });

  run('tries the voice at once, and reads what comes meanwhile after it', () {
    talk(other: true);
    unawaited(reader.tryVoice());
    time.flushMicrotasks();
    expect(player.started, hasLength(1));
    talk();
    arrive('first');
    time.elapse(const Duration(seconds: 1));
    expect(player.started, hasLength(1));
    end();
    time.elapse(const Duration(seconds: 1));
    expect(speech.spoken.last, endsWith('first'));
  });

  group('private messages', () {
    void write(FakeChat chat, String body, {int number = 1}) {
      direct.arriving.add(
        DirectArrival(
          chat,
          DirectMessage(
            number,
            now(),
            id: 'm$number',
            authorId: 'tess',
            body: body,
          ),
        ),
      );
      time.flushMicrotasks();
    }

    FakeChat chat({
      DirectState state = DirectState.open,
      bool isGroup = false,
      String name = '',
    }) => direct.add(
      FakeChat(
        others: [tess, if (isGroup) mako],
        direct: direct,
        state: state,
        isGroup: isGroup,
        name: name,
      ),
    );

    run('are read only by a choice of their own', () {
      final two = chat();
      write(two, 'psst');
      expect(speech.spoken, isEmpty);
      reader.choices.readsPrivate = true;
      write(two, 'hello', number: 2);
      expect(speech.spoken.single, 'Tess in private: hello');
      end();
      write(chat(isGroup: true, name: 'Raid'), 'now');
      expect(speech.spoken.last, 'Tess in the private group Raid: now');
      reader.choices.isOn = false;
      time.flushMicrotasks();
      expect(player.started.last.isStopped, isTrue);
      write(two, 'off', number: 3);
      expect(speech.spoken, hasLength(2));
    });

    run('are never read in streamer mode, even if it shows notifications', () {
      reader.choices.readsPrivate = true;
      StreamerMode.setHolding(settings, isOn: false);
      final two = chat();
      write(two, 'first');
      write(two, 'second', number: 2);
      StreamerMode.setUse(settings, StreamerModeUse.always);
      time.flushMicrotasks();
      expect(player.started.single.isStopped, isTrue);
      write(two, 'third', number: 3);
      time.elapse(const Duration(seconds: 2));
      expect(speech.spoken, hasLength(1));
      // Channels go on.
      arrive('in a channel');
      expect(speech.spoken.last, endsWith('in a channel'));
      end();
      StreamerMode.setUse(settings, StreamerModeUse.whileSharing);
      write(two, 'fourth', number: 4);
      expect(speech.spoken.last, endsWith('fourth'));
    });

    run('are left out of a request and a muted conversation', () {
      reader.choices.readsPrivate = true;
      write(chat(state: DirectState.request), 'buy this');
      write(chat()..notifies = false, 'hush');
      expect(speech.spoken, isEmpty);
    });

    run('stop when the conversation is gone', () {
      reader.choices.readsPrivate = true;
      write(chat(), 'first');
      direct.change(() => direct.chats = []);
      time.flushMicrotasks();
      expect(player.started.single.isStopped, isTrue);
    });

    run('are only counted when many come at once', () {
      reader.choices.readsPrivate = true;
      arrive('first');
      final two = chat();
      for (var i = 1; i < 5; i++) {
        write(two, 'more $i', number: i);
      }
      end();
      expect(speech.spoken.last, '4 new messages in private');
    });
  });
}
