import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/theme_file.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  Future<void> openLook(WidgetTester tester) async {
    // High enough for the buttons at the end.
    await it.open(tester, size: const Size(1440, 2600));
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Look'));
  }

  testDesktop('posts the theme in the channel that was chosen', (tester) async {
    it.api.serverList = [serverWith(maxFileBytes: 1000000)];
    it.settings.look = Look.readyMade[1];
    await openLook(tester);
    await tapOn(tester, find.text('Post in a channel'));
    expect(find.text('Post Night train'), findsOneWidget);
    await tapOn(tester, find.text('#netcode'));
    expect(find.text('#Staff room'), findsNothing);
    await tapOn(tester, find.text('#roadmap').last);
    await tester.enterText(
      find.widgetWithText(TextField, 'Message'),
      'For late nights',
    );
    await tapOn(tester, find.text('Post'));
    expect(find.text('The theme is posted in #roadmap.'), findsOneWidget);
    final sent = it.api.posted.last;
    expect((sent.channelId, sent.body), ('roadmap', 'For late nights'));
    expect(sent.files.single.name, 'night-train.null9theme');
    final content = it.api.contents[sent.files.single.id]!;
    expect(readThemeHere(content), Look.readyMade[1]);
  });

  testDesktop('says why the server refused it', (tester) async {
    it.api.serverList = [serverWith(maxFileBytes: 1000000)];
    await openLook(tester);
    await tapOn(tester, find.text('Post in a channel'));
    it.api.failure = const ApiException(ApiProblem.refused, 'No space left.');
    await tapOn(tester, find.text('Post'));
    expect(find.textContaining('was not posted in #netcode'), findsOneWidget);
    expect(find.textContaining('No space left.'), findsOneWidget);
  });

  testDesktop('needs a channel that takes files', (tester) async {
    for (final server in [
      serverWith(),
      serverWith(maxFileBytes: 9, held: const {'send_messages'}),
    ]) {
      it = OpenApp()..api.serverList = [server];
      await openLook(tester);
      expect(isEnabled(tester, 'Post in a channel'), isFalse);
    }
  });
}
