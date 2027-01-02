import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/ai/ai_health.dart';
import 'package:null9/ai/ai_machine.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/health/machine_health.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../health/health_samples.dart';
import '../permissions/open_app.dart';

AiMachine _ai([Json changes = const {}]) => AiMachine.fromJson({
  'is_on': true,
  'model': 'small:8b',
  'words': 'A small model at home',
  'address': 'http://127.0.0.1:11434/',
  'place': 'this_machine',
  'others_could_read': false,
  'last_answer': {'at': '2027-01-01T12:00:00Z', 'milliseconds': 4200},
  'problem': null,
  'asked_in_a_day': 23,
  'test': null,
  'channels': 2,
  'servers': 1,
  ...changes,
});

Json _problem(String kind) => {
  'problem': {'kind': kind, 'since': '2027-01-01T12:00:00Z'},
};

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api
      ..health = MachineHealth.fromJson(healthJson())
      ..ai.machine = _ai();
  });

  testDesktop('the host sees how the model does, and nothing to change', (
    tester,
  ) async {
    await it.openSettings(tester, 'Health');
    for (final text in [
      'small:8b',
      'A small model at home',
      'http://127.0.0.1:11434/',
      'This machine',
      'In 4.2 seconds, the last time. Asked 23 times in the last 24 hours',
      '2 channels on 1 server',
    ]) {
      expect(
        find.descendant(of: find.byType(AiHealth), matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
  });

  testDesktop('a test question shows what came back', (tester) async {
    await it.openSettings(tester, 'Health');
    it.api.ai.machine = _ai({
      'test': {'is_running': true, 'text': null, 'problem': null},
    });
    await tapOn(tester, find.text('Ask a test question'));
    expect(it.api.log, contains('test the ai'));
    expect(find.text('Asking…'), findsOneWidget);
    it.api.ai.machine = _ai({
      'test': {'is_running': false, 'text': 'Hello!', 'problem': null},
    });
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('It answers'), findsOneWidget);
    expect(find.text('“Hello!”'), findsOneWidget);
    expect(find.text('Ask a test question'), findsOneWidget);
  });

  testDesktop('each problem says what to do', (tester) async {
    await it.openSettings(tester, 'Health');
    for (final (changes, title) in [
      (
        const {'is_on': false, 'model': null, 'words': null, 'address': null},
        'No model is connected',
      ),
      (const {'is_on': false}, 'Turned off'),
      (_problem('no_answer'), "The model doesn't answer"),
      (_problem('wrong_model'), 'There is no model with this name'),
      (_problem('address_not_allowed'), "This address isn't allowed"),
      (_problem('wrong_key'), 'The model refuses the key'),
      (_problem('something_new'), 'Something is wrong with the model'),
      (
        const {'others_could_read': true, 'place': 'home_network'},
        'Others in your network could read along',
      ),
    ]) {
      it.api.ai.machine = _ai(changes);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text(title), findsOneWidget, reason: title);
      final canAsk = changes['is_on'] != false;
      expect(
        find.text('Ask a test question'),
        canAsk ? findsOneWidget : findsNothing,
        reason: title,
      );
    }
  });

  testDesktop('streamer mode hides the address of the model', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await it.openSettings(tester, 'Health');
    expect(find.text('small:8b'), findsOneWidget);
    for (final changes in [
      const <String, Object?>{},
      _problem('no_answer'),
      const {'others_could_read': true, 'place': 'home_network'},
    ]) {
      it.api.ai.machine = _ai(changes);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.textContaining('127.0.0.1'), findsNothing);
    }
    expect(find.textContaining('The way to the model'), findsOneWidget);
  });

  testDesktop('a server without such a thing shows nothing of it', (
    tester,
  ) async {
    it.api.ai.machine = null;
    await it.openSettings(tester, 'Health');
    expect(find.text('In calls'), findsOneWidget);
    expect(find.text('AI'), findsNothing);
  });

  testDesktop('says so if it could not look', (tester) async {
    it.api.ai.machineFailure = const ApiException(
      ApiProblem.offline,
      'The server does not answer.',
    );
    await it.openSettings(tester, 'Health');
    expect(find.text('The server does not answer.'), findsOneWidget);
    it.api.ai.machineFailure = null;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('small:8b'), findsOneWidget);
  });

  testWidgets('fits on a phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    it.api.ai.machine = _ai(_problem('no_answer'));
    await it.openSettings(tester, 'Health', size: phone);
    await tester.scrollUntilVisible(
      find.text('Ask a test question'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.takeException(), isNull);
  });
}
