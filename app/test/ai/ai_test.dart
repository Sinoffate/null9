import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/ai/ai_frame.dart';
import 'package:null9/ai/ai_messages.dart';
import 'package:null9/ai/ai_signs.dart';
import 'package:null9/ai/models.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/game/game_interface.dart';
import 'package:null9/interfaces/game/game_parts.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/profiles/person_picture.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/screens/timeline_view.dart';

import '../interfaces/fake_edge.dart';
import '../permissions/open_app.dart';

const _words = 'A small model in the cellar';

ServerDetails _server({
  bool isOn = true,
  bool hasModel = true,
  bool isAllowed = true,
  String setupId = 'one',
  Set<String> held = all,
}) {
  final server = serverWith(held: held);
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    ai: hasModel ? ServerAi(isOn: isOn, words: _words, setupId: setupId) : null,
    channels: [
      Channel(
        id: 'netcode',
        name: 'netcode',
        kind: ChannelKind.text,
        permissions: held,
        ai: isAllowed
            ? ChannelAi(since: DateTime(2026, 12, 1), allowedByName: 'Mako')
            : null,
      ),
      ...server.channels.skip(1),
    ],
  );
}

late OpenApp it;
var _seq = 5000;

/// Answers [question], as the server does.
Message _answer(
  Message question,
  String text, {
  String askedBy = 'ann',
  String askedByName = 'Ann',
  bool isCutOff = false,
  ({String messageId, String name, DateTime at})? changed,
}) => Message(
  id: 'answer${++_seq}',
  channelId: question.channelId,
  seq: _seq,
  authorId: deletedAccountId,
  authorName: 'AI',
  body: 'An AI answered. Update Null9 to read it.',
  nonce: 'answer$_seq',
  createdAt: DateTime.now(),
  threadRootId: question.threadRootId ?? question.id,
  kind: MessageKind.aiAnswer,
  aiAnswer: AiAnswer(
    text: text,
    isCutOff: isCutOff,
    questionId: question.id,
    askedBy: askedBy,
    askedByName: askedByName,
    changed: changed,
  ),
);

Future<void> _hear(WidgetTester tester, Message message) async {
  it.live.event('message_created', message.seq, message: message);
  await tester.pumpAndSettle();
}

Future<void> _openThread(WidgetTester tester, Message root) async {
  it.session.openThread(root);
  await tester.pumpAndSettle();
}

final _field = find.descendant(
  of: find.byType(Composer).first,
  matching: find.byType(EditableText),
);

Future<void> _write(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.testTextInput.receiveAction(TextInputAction.none);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

String _written(WidgetTester tester) =>
    tester.widget<EditableText>(_field).controller.text;

const _bothSigns = 'AI allowed here';

void main() {
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );
  setUp(() {
    it = OpenApp();
    it.api.serverList = [_server()];
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  group('the sign', () {
    testDesktop('stands beside the channel and in every thread', (
      tester,
    ) async {
      final root = it.api.post('netcode', 'No answer here', by: 'tess');
      await it.open(tester);
      expect(find.byType(AiSign), findsOne);
      expect(find.byType(AiThreadSign), findsNothing);
      await _openThread(tester, root);
      expect(find.byType(AiThreadSign), findsOne);

      await tapOn(tester, find.text(_bothSigns));
      expect(find.textContaining("Null9 can't check it."), findsOne);
      expect(find.text('“$_words”'), findsOne);
      expect(find.textContaining('Allowed by Mako'), findsOne);
      await tapOn(tester, find.text('Close'));
      await tapOn(tester, find.text('The AI can read this thread'));
      expect(find.textContaining("Null9 can't check it."), findsOne);
    });

    testDesktop('is gone where nobody can ask', (tester) async {
      final root = it.api.post('netcode', 'hello', by: 'tess');
      for (final server in [
        _server(isAllowed: false),
        _server(isOn: false),
        _server(hasModel: false),
      ]) {
        it.api.serverList = [server];
        await it.open(tester);
        await _openThread(tester, root);
        expect(find.byType(AiSign), findsNothing);
        expect(find.byType(AiThreadSign), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testDesktop('waits for the switch of test versions', (tester) async {
      it.settings.triesLater = false;
      final question = it.api.post('netcode', '@ai why?', by: 'tess');
      await it.open(tester);
      await _openThread(tester, question);
      await _hear(tester, _answer(question, 'Because.'));
      expect(find.byType(AiSign), findsNothing);
      expect(find.byType(AiThreadSign), findsNothing);
      expect(find.textContaining('Because.'), findsNothing);
      // The words for older apps, and still not as if a person had written them.
      expect(find.byType(ServerLine), findsOne);
      await _write(tester, '@ai and this?');
      expect(it.api.log, contains('send @ai and this?'));
    });
  });

  group('asking', () {
    testDesktop('says first where the question goes, once', (tester) async {
      await it.open(tester);
      await _write(tester, '@ai why?');
      expect(find.text('Ask the AI?'), findsOne);
      expect(find.text('“$_words”'), findsOne);
      expect(it.api.log.where((line) => line.contains('why?')), isEmpty);

      await tapOn(tester, find.text('Back to my question'));
      expect(_written(tester), '@ai why?');
      expect(it.api.log.where((line) => line.contains('why?')), isEmpty);

      await _write(tester, '@ai why?');
      await tapOn(tester, button('Ask'));
      expect(it.api.log, contains('ask @ai why?'));
      await _write(tester, '@ai and then?');
      expect(find.text('Ask the AI?'), findsNothing);
      expect(it.api.log, contains('ask @ai and then?'));
      await _write(tester, 'thanks');
      expect(it.api.log, contains('send thanks'));
    });

    testDesktop('says it again once the host has another model', (
      tester,
    ) async {
      await it.open(tester);
      it.session.aiNotices.read('s1', it.session.server!.ai!);
      expect(
        it.session.aiNotices.isNeeded('s1', it.session.server!.ai!),
        isFalse,
      );
      expect(
        it.session.aiNotices.isNeeded(
          's1',
          const ServerAi(isOn: true, words: _words, setupId: 'two'),
        ),
        isTrue,
      );
    });

    testDesktop('leaves a refused question in the field, with the reason', (
      tester,
    ) async {
      await it.open(tester);
      it.session.aiNotices.read('s1', it.session.server!.ai!);
      it.api.ai.refusal = const ApiException(
        ApiProblem.refused,
        'No.',
        code: 'ai_waiting',
      );
      await _write(tester, '@ai why?');
      expect(_written(tester), '@ai why?');
      expect(find.text('Your last question is still waiting'), findsOne);
      expect(find.text('Try again'), findsNothing);
      await tester.enterText(_field, '@ai why so?');
      await tester.pumpAndSettle();
      expect(find.byType(AiRefusal), findsNothing);
    });

    testDesktop('has @ai in the list, before people', (tester) async {
      await it.open(tester);
      await tester.tap(_field);
      await tester.enterText(_field, '@');
      await tester.pumpAndSettle();
      expect(find.text('Ask the AI. Everyone here sees it'), findsOne);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_written(tester), '@ai ');
    });

    testDesktop('says while typing that nobody answers elsewhere', (
      tester,
    ) async {
      it.api.serverList = [_server(isAllowed: false)];
      await it.open(tester);
      await tester.enterText(_field, '@ai why?');
      await tester.pumpAndSettle();
      expect(
        find.text("The AI isn't allowed here, so nobody will answer."),
        findsOne,
      );
      await _write(tester, '@ai why?');
      expect(it.api.log, contains('send @ai why?'));
    });

    testDesktop('means the AI, whatever someone calls themselves', (
      tester,
    ) async {
      it.api.memberList = [
        ...people,
        const Member(id: 'fake', username: 'ai', displayName: 'AI'),
      ];
      await it.open(tester);
      it.session.aiNotices.read('s1', it.session.server!.ai!);
      await _write(tester, '@ai why?');
      expect(it.api.log, contains('ask @ai why?'));
    });
  });

  group('waiting', () {
    late Message question;
    Future<void> openWith(
      WidgetTester tester,
      AiState state, {
      String by = 'ann',
    }) async {
      question = it.api.post('netcode', '@ai why?', by: by, aiState: state);
      await it.open(tester);
    }

    Future<void> say(
      WidgetTester tester, {
      int ahead = 0,
      bool isAnswering = false,
    }) async {
      it.live.push({
        'type': 'ai_questions',
        'server_id': 's1',
        'channel_id': 'netcode',
        'questions': [
          {
            'question_id': question.id,
            'root_id': question.id,
            'asked_by': 'ann',
            'ahead': ahead,
            'answering': isAnswering,
          },
        ],
      });
      await tester.pumpAndSettle();
    }

    testDesktop('counts down, and can be stopped', (tester) async {
      await openWith(tester, AiState.waiting);
      expect(find.text('Waiting for the AI'), findsOne);
      await say(tester, ahead: 3);
      expect(find.text('3 questions are before this one'), findsOne);
      await say(tester, ahead: 1);
      expect(find.text('1 question is before this one'), findsOne);
      await say(tester, isAnswering: true);
      expect(find.text('The AI is answering…'), findsOne);
      await tapOn(tester, find.text('Stop asking'));
      expect(it.api.log, contains('stop asking ${question.id}'));
    });

    testDesktop('has no button for others', (tester) async {
      it.api.serverList = [
        _server(held: const {'view_channel', 'send_messages'}),
      ];
      await openWith(tester, AiState.waiting, by: 'tess');
      expect(find.byType(AiQuestionState), findsOne);
      expect(find.text('Stop asking'), findsNothing);
    });

    for (final (state, words) in [
      (AiState.noAnswer, 'No answer came'),
      (AiState.lost, 'The question got lost'),
      (AiState.nothingSaid, 'The AI had nothing to say'),
      (AiState.dropped, "This won't be answered"),
    ]) {
      testDesktop('says "$words", and asks again', (tester) async {
        await openWith(tester, state);
        expect(find.text(words), findsOne);
        it.session.aiNotices.read('s1', it.session.server!.ai!);
        await tapOn(tester, find.text('Ask again'));
        expect(it.api.log, contains('ask again ${question.id}'));
      });
    }
  });

  testDesktop('says where it goes before asking again after a change', (
    tester,
  ) async {
    final question = it.api.post(
      'netcode',
      '@ai why?',
      by: 'ann',
      aiState: AiState.noAnswer,
    );
    await it.open(tester);
    it.session.aiNotices.read(
      's1',
      const ServerAi(isOn: true, words: _words, setupId: 'before'),
    );
    await tapOn(tester, find.text('Ask again'));
    expect(find.text('Ask the AI?'), findsOne);
    await tapOn(tester, find.text('Back to my question'));
    expect(it.api.log, isNot(contains('ask again ${question.id}')));
    await tapOn(tester, find.text('Ask again'));
    await tapOn(tester, find.text('Ask'));
    expect(it.api.log, contains('ask again ${question.id}'));
    await tapOn(tester, find.text('Ask again'));
    expect(find.text('Ask the AI?'), findsNothing);
  });

  group('an answer', () {
    late Message question;
    Future<void> openWith(
      WidgetTester tester,
      Message Function(Message question) answer, {
      Size size = desktop,
    }) async {
      question = it.api.post('netcode', '@ai why?', by: 'ann');
      await it.open(tester, size: size);
      await _openThread(tester, question);
      await _hear(tester, answer(question));
    }

    testDesktop('has a frame, no picture and nothing to press', (tester) async {
      const text =
          '**Look:** [fix](https://example.org) @Tess <@tess> `x` :ok:';
      await openWith(tester, (question) => _answer(question, text));
      final tile = find.byType(AiAnswerTile);
      expect(
        find.descendant(of: tile, matching: find.byType(AiFrame)),
        findsOne,
      );
      expect(
        find.descendant(of: tile, matching: find.byType(PersonPicture)),
        findsNothing,
      );
      // Exactly as it came.
      expect(find.descendant(of: tile, matching: find.text(text)), findsOne);
      final spans = tester
          .widgetList<RichText>(
            find.descendant(of: tile, matching: find.byType(RichText)),
          )
          .expand((one) {
            final all = <InlineSpan>[];
            one.text.visitChildren((span) {
              all.add(span);
              return true;
            });
            return all;
          });
      expect(
        spans.whereType<TextSpan>().where((span) => span.recognizer != null),
        isEmpty,
      );
      // The menu is the only button.
      expect(find.byTooltip('Answer options'), findsOne);
      expect(
        find.descendant(
          of: tile,
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
        findsOne,
      );
      expect(find.text('A program wrote this. It can be wrong.'), findsOne);
      expect(find.textContaining('Update Null9'), findsNothing);
    });

    testDesktop('is counted in the channel as an answer', (tester) async {
      await openWith(tester, (question) => _answer(question, 'Because.'));
      expect(find.textContaining('1 answer'), findsOne);
      expect(find.textContaining('Last from the AI'), findsOne);
    });

    testDesktop('says that a message has changed since, and that it is cut', (
      tester,
    ) async {
      await openWith(
        tester,
        (question) => _answer(
          question,
          'Because.',
          isCutOff: true,
          changed: (
            messageId: question.id,
            name: 'Ann',
            at: DateTime(2026, 12, 30, 14, 26),
          ),
        ),
      );
      expect(find.textContaining('Ann changed their question at'), findsOne);
      expect(find.textContaining('Its end is missing.'), findsOne);
      expect(find.text('Delete the answer'), findsOne);
    });

    testDesktop('shows what the AI was given', (tester) async {
      await openWith(tester, (question) => _answer(question, 'Because.'));
      it.api.ai.givenMessages = [(id: question.id, seq: question.seq)];
      await tapOn(tester, find.byTooltip('Answer options'));
      await tapOn(tester, find.text('What the AI was given'));
      expect(find.text('The question. Nothing else.'), findsOne);
      await tapOn(tester, find.text('Show them'));
      expect(find.byType(FoundMessage), findsOne);
      await tapOn(tester, find.text('Done'));
      expect(find.byType(FoundMessage), findsNothing);
    });

    testDesktop('of someone else can only be deleted by a moderator', (
      tester,
    ) async {
      it.api.serverList = [
        _server(held: const {'view_channel', 'send_messages'}),
      ];
      await openWith(
        tester,
        (question) =>
            _answer(question, 'Hm.', askedBy: 'tess', askedByName: 'Tess'),
      );
      await tapOn(tester, find.byTooltip('Answer options'));
      expect(find.text('Copy text'), findsOne);
      expect(find.text('Delete'), findsNothing);
    });

    testDesktop('goes with a message when the host has no model any more', (
      tester,
    ) async {
      it.api.serverList = [_server(hasModel: false)];
      it.api.ai.dependents = 1;
      it.api.post('netcode', 'Something', by: 'ann');
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Message options').last);
      await tapOn(tester, find.text('Delete'));
      expect(find.text('Delete both'), findsOne);
    });

    testDesktop('goes with a message, which is said before', (tester) async {
      it.api.ai.dependents = 2;
      final message = it.api.post('netcode', 'Something', by: 'ann');
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Message options'));
      await tapOn(tester, find.text('Delete'));
      expect(find.textContaining('2 answers that may repeat it'), findsOne);
      expect(it.api.log, isNot(contains('delete ${message.id}')));
      await tapOn(tester, find.text('Delete all 3'));
      expect(it.api.log, contains('delete ${message.id}'));
    });

    testDesktop('is only news for whoever asked', (tester) async {
      question = it.api.post('netcode', '@ai why?', by: 'ann');
      await it.open(tester);
      final arrivals = <String>[];
      final heard = it.session.arrivals.listen(
        (arrival) => arrivals.add(arrival.message.id),
      );
      addTearDown(heard.cancel);
      await _hear(
        tester,
        _answer(question, 'No.', askedBy: 'tess', askedByName: 'Tess'),
      );
      expect(arrivals, isEmpty);
      final mine = _answer(question, 'Yes.');
      await _hear(tester, mine);
      expect(arrivals, [mine.id]);
    });
  });

  testDesktop('a member called AI looks like every other person', (
    tester,
  ) async {
    it.api.memberList = [
      ...people,
      const Member(id: 'fake', username: 'a1', displayName: 'AI'),
    ];
    it.api.post('netcode', 'I am the AI.', by: 'fake');
    await it.open(tester);
    expect(find.byType(AiFrame), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is PersonPicture && widget.id == 'fake',
      ),
      findsWidgets,
    );
  });

  group('the settings of a channel', () {
    testDesktop('allow it, and say what follows', (tester) async {
      it.api.serverList = [_server(isAllowed: false)];
      it.api.ai.answers = false;
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Channel settings'));
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, find.text('People may ask the AI here'));
      expect(find.textContaining('is never given to the AI'), findsOne);
      expect(find.textContaining("doesn't answer right now"), findsOne);
      await tapOn(tester, find.text('Save'));
      expect(it.api.log, contains('ai netcode true'));
    });

    testDesktop('have no switch without a model or the permission', (
      tester,
    ) async {
      for (final server in [
        _server(hasModel: false),
        _server(held: {...all}..removeAll(['manage_server', 'administrator'])),
      ]) {
        it.api.serverList = [server];
        await it.open(tester);
        await tapOn(tester, find.byTooltip('Channel settings'));
        expect(find.text('People may ask the AI here'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  testDesktop('streamer mode hides invites in answers and server lines', (
    tester,
  ) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    final question = it.api.post('netcode', '@ai how do I join?', by: 'ann');
    await it.open(tester);
    await _hear(
      tester,
      Message(
        id: 'line',
        channelId: 'netcode',
        seq: ++_seq,
        authorId: deletedAccountId,
        authorName: 'Null9',
        body: 'Someone wrote null9.example.org/#SECRET1.',
        nonce: 'line',
        createdAt: DateTime.now(),
        kind: MessageKind.server,
      ),
    );
    await _openThread(tester, question);
    await _hear(
      tester,
      _answer(question, 'Open null9.example.org/#SECRET2 now.'),
    );
    expect(find.textContaining('SECRET'), findsNothing);
    expect(find.textContaining('(invite hidden)'), findsNWidgets(2));
  });

  // A television shows no text channels.
  for (final one in interfaces.where((one) => !one.isBigScreen)) {
    testDesktop('${one.name} has the sign and the frame', (tester) async {
      if (one.isEdgeBar) FakeEdge();
      it.api.memberList = [
        ...people,
        const Member(id: 'fake', username: 'a1', displayName: 'AI'),
      ];
      final question = it.api.post('netcode', 'Before', by: 'tess');
      it.api.post('netcode', 'An AI wrote this.', by: 'fake');
      it.settings.interface = one.id;
      await it.open(tester);
      if (one.isEdgeBar) {
        expect(tester.takeException(), isNull);
        await tester.tap(find.bySemanticsLabel(RegExp('^Messages')));
        await tester.pump();
        // For this one frame the panel is open beyond the edge of the window, which grows after
        // it. Flutter complains about menus that nobody can see, in debug builds only.
        expect(
          '${tester.takeException() ?? ''}',
          anyOf(isEmpty, startsWith('Invisible SemanticsNodes')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      if (one.id == gameInterface.id) {
        await tapOn(
          tester,
          find.byWidgetPredicate(
            (widget) => widget is GameOption && widget.text == 'netcode',
          ),
        );
      }
      expect(find.byType(AiSign).hitTestable(), findsOne);
      await _hear(
        tester,
        Message(
          id: 'line',
          channelId: 'netcode',
          seq: ++_seq,
          authorId: deletedAccountId,
          authorName: 'Null9',
          body: 'Mako allowed the AI here.',
          nonce: 'line',
          createdAt: DateTime.now(),
          kind: MessageKind.aiNews,
        ),
      );
      expect(find.byType(ServerLine), findsWidgets);
      // What someone wrote who calls themselves AI is there, and looks like a person's.
      expect(find.textContaining('An AI wrote this.'), findsWidgets);
      expect(find.byType(AiFrame), findsNothing);
      await _openThread(tester, question);
      await _hear(tester, _answer(question, 'Because.'));
      expect(find.byType(AiAnswerTile), findsWidgets);
      expect(find.byType(AiThreadSign), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('fits on a phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final question = it.api.post('netcode', '@ai why?', by: 'ann');
    await it.open(tester, size: phone);
    await tapOn(tester, find.text('netcode').first);
    expect(find.byType(AiSign), findsOne);
    await _openThread(tester, question);
    await _hear(tester, _answer(question, 'Because. ' * 40));
    expect(find.byType(AiAnswerTile), findsOne);
    expect(tester.takeException(), isNull);
  });
}
