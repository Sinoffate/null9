import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/stream_details/call_details_button.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

const _fine = CallDetails(
  ping: Duration(milliseconds: 24),
  received: VoiceWay(kbps: 128, lost: 0.004, jitter: Duration(milliseconds: 3)),
  held: Duration(milliseconds: 41),
  codec: 'opus',
);

void main() {
  testWidgets('it shows the ping, and the rest once it is open', (
    tester,
  ) async {
    final connection = ValueNotifier<CallDetails?>(null);
    addTearDown(connection.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: CallDetailsButton(
            connection: connection,
            colour: Colors.white,
            warning: Colors.amber,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(CallDetailsButton));
    await tester.pumpAndSettle();
    expect(find.text('Measuring'), findsOneWidget);

    connection.value = _fine;
    await tester.pumpAndSettle();
    expect(find.text('24 ms'), findsNWidgets(2));
    expect(find.text('Packet loss, receiving'), findsOneWidget);
    expect(find.text('0.4%'), findsOneWidget);
    expect(find.text('Jitter, receiving'), findsOneWidget);
    expect(find.text('3 ms'), findsOneWidget);
    expect(find.text('128 kbps'), findsOneWidget);
    expect(find.text('No sound lately'), findsOneWidget);
    expect(find.text('Opus'), findsOneWidget);
    expect(find.textContaining('looks fine'), findsOneWidget);

    connection.value = const CallDetails(
      ping: Duration(milliseconds: 24),
      sent: VoiceWay(kbps: 64, lost: 0.08),
    );
    await tester.pumpAndSettle();
    expect(find.text('8.0%'), findsOneWidget);
    expect(find.textContaining('Some of what you say'), findsOneWidget);
    // Not only by its colour.
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
  });
}
