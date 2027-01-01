import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/notifications/phone.dart';
import 'package:null9/notifications/system_notices.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  test('says how long the screen has been off, or nothing', () async {
    const channel = MethodChannel('null9/screen');
    int? millis = 90500;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'offTime' ? millis : throw call.method,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final phone = AndroidPhone();
    expect(await phone.screenOffTime(), const Duration(milliseconds: 90500));
    millis = null;
    expect(await phone.screenOffTime(), isNull);
  });

  test('has no button to open, as a tap does that', () async {
    const channel = MethodChannel('null9/notices');
    Map<Object?, Object?>? shown;
    messenger.setMockMethodCallHandler(channel, (call) async {
      shown = call.arguments as Map;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await AndroidPhone().show(
      const Notice(
        id: 1,
        title: 'Factorio starts at 20:00',
        body: 'Today at 20:00.',
        lockedTitle: 'News about an event',
        actions: [NoticeAction.open, NoticeAction('no', 'No reminder')],
      ),
    );
    expect(shown!['lockedTitle'], 'News about an event');
    expect(shown!['actionLabels'], ['No reminder']);
  });

  test('shows a silent notice with buttons, and hears them', () async {
    const channel = MethodChannel('null9/notices');
    final shown = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'show') shown.add(call.arguments);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final phone = AndroidPhone();
    final heard = <Object>[];
    await phone.start(
      onOpened: heard.add,
      onAction: (id, action) => heard.add((id, action)),
    );
    await phone.show(
      const Notice(
        id: -4,
        title: 'Leaving in 1 minute',
        body: 'Your sleep timer ends.',
        isPrivate: false,
        isSilent: true,
        actions: [
          NoticeAction('stay', 'Stay'),
          NoticeAction('leave', 'Leave now'),
        ],
      ),
    );
    expect(shown, [
      {
        'id': -4,
        'title': 'Leaving in 1 minute',
        'body': 'Your sleep timer ends.',
        'alerts': true,
        'isPrivate': false,
        'lockedTitle': null,
        'lockedBody': null,
        'isSilent': true,
        'actionIds': ['stay', 'leave'],
        'actionLabels': ['Stay', 'Leave now'],
      },
    ]);
    Future<void> tell(String method, Object arguments) =>
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, arguments)),
          null,
        );
    await tell('action', [-4, 'stay']);
    await tell('opened', 7);
    expect(heard, [(-4, 'stay'), 7]);
  });
}
