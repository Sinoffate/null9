import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/interface_frame.dart';
import 'package:null9/interfaces/interface_host.dart';
import 'package:null9/interfaces/interface_picker.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

void main() {
  late OpenApp it;
  late InterfaceHost host;
  var isBroken = false;
  final scene = find.text('The scene');
  final back = find.text('Back to Test scene');
  final sample = AppInterface(
    id: 'test_scene',
    name: 'Test scene',
    about: 'For tests.',
    picture: (_) => const SizedBox(),
    build: (_, given) {
      host = given;
      if (isBroken) throw StateError('no picture');
      return const Center(child: Text('The scene'));
    },
  );

  setUp(() {
    isBroken = false;
    it = OpenApp()..watcher = FakeWatcher();
    it.settings.interface = sample.id;
    interfaces.add(sample);
    addTearDown(() => interfaces.remove(sample));
  });

  testDesktop('Pages open in the normal view, and lead back', (tester) async {
    it.api.missed = [];
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    await it.open(tester);
    expect(scene, findsOne);
    for (final page in [
      InterfacePage.catchUp,
      InterfacePage.search,
      InterfacePage.threads,
      InterfacePage.streams,
      InterfacePage.settings,
      InterfacePage.serverSettings,
    ]) {
      host.openPage(page);
      await tester.pumpAndSettle();
      expect(scene, findsNothing, reason: '$page');
      await tapOn(tester, back);
      expect(scene, findsOne, reason: '$page');
    }
  });

  testDesktop('So do a thread and a voice channel', (tester) async {
    final root = it.api.post('netcode', 'root', by: 'mako');
    await it.open(tester);
    it.session.openThread(root);
    await tester.pumpAndSettle();
    expect(find.text('Reply'), findsOne);
    await tapOn(tester, back);
    expect(it.session.thread, isNull);

    host.open(it.session.channelHere('room')!);
    await tester.pumpAndSettle();
    expect(find.byType(VoiceView), findsOne);
    expect(it.session.callChannel, isNull);
    await tapOn(tester, back);
    expect(scene, findsOne);
    expect(host.textChannel!.id, 'netcode');
  });

  testDesktop('Joining stays in the interface, and the call can be opened', (
    tester,
  ) async {
    await it.open(tester);
    await host.join(it.session.channelHere('room')!);
    await tester.pumpAndSettle();
    expect(scene, findsOne);
    host.openCall();
    await tester.pumpAndSettle();
    expect(find.byType(VoiceView), findsOne);
  });

  testDesktop('One that breaks gives way to the normal view', (tester) async {
    await it.open(tester);
    await host.join(it.session.channelHere('room')!);
    isBroken = true;
    final before = ErrorWidget.builder;
    watchInterfaces();
    it.session.selectChannel('roadmap');
    await tester.pump();
    ErrorWidget.builder = before;
    expect(tester.takeException(), isStateError);
    await tester.pumpAndSettle();
    expect(find.byType(ChannelList), findsOne);
    expect(find.textContaining('could not be shown'), findsOne);
    expect(back, findsNothing);
    expect(it.session.callChannel!.id, 'room');
    // Choosing it again tries again.
    isBroken = false;
    it.settings.interface = null;
    it.settings.interface = sample.id;
    await tester.pumpAndSettle();
    expect(scene, findsOne);
  });

  testDesktop('A small window gets the normal view, and says why', (
    tester,
  ) async {
    await it.open(tester, size: const Size(900, 800));
    expect(scene, findsNothing);
    expect(find.textContaining('too small for Test scene'), findsOne);
    tester.view.physicalSize = desktop;
    await tester.pumpAndSettle();
    expect(scene, findsOne);
  });

  testDesktop('A server that can not be reached says so itself', (
    tester,
  ) async {
    await it.open(tester);
    it.session
      ..problem = const ApiException(ApiProblem.offline, 'No connection.')
      ..selectChannel('roadmap');
    await tester.pumpAndSettle();
    expect(scene, findsNothing);
    expect(find.text('No connection.'), findsOne);
    // There is nothing to go back to yet.
    expect(back, findsNothing);
  });

  testDesktop('Problems with the call show above it', (tester) async {
    await it.open(tester);
    it.session.callNotice = 'The call broke down.';
    it.session.selectChannel('roadmap');
    await tester.pumpAndSettle();
    expect(scene, findsOne);
    expect(find.textContaining('The call broke down.'), findsOne);
  });

  testDesktop('One that this version does not have is the normal view', (
    tester,
  ) async {
    it.settings.interface = 'from_the_future';
    await it.open(tester);
    expect(find.byType(ChannelList), findsOne);
    expect(find.text('Normal view'), findsNothing);
  });

  testDesktop('The look settings offer it with a card', (tester) async {
    it.settings.interface = null;
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Look'));
    await tapOn(tester, find.text('Test scene'));
    expect(it.settings.interface, sample.id);
    await tapOn(tester, back);
    expect(scene, findsOne);
  });

  testDesktop('Without any, there is nothing to choose', (tester) async {
    final all = [...interfaces];
    interfaces.clear();
    addTearDown(() => interfaces.addAll(all));
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Look'));
    expect(find.byType(LookPage), findsOne);
    expect(find.byType(InterfacePicker), findsNothing);
  });

  testWidgets('A phone keeps its own layout', (tester) async {
    await it.open(tester, size: phone);
    expect(scene, findsNothing);
    expect(find.byType(ChannelList), findsOne);
  });
}
