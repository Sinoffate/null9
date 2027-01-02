import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_details.dart';
import '../call_battery/battery_line.dart';
import '../screens/call_places.dart';
import '../theme/palette.dart';
import 'detail_parts.dart';
import 'hover_panel.dart';

/// The ping of the call, which opens more about its connection.
class CallDetailsButton extends StatelessWidget {
  const CallDetailsButton({
    super.key,
    required this.connection,
    required this.colour,
    required this.warning,
    this.onCheck,
    this.isSmall = false,
  });

  final ValueListenable<CallDetails?> connection;
  final Color colour;

  /// The colour while something is wrong.
  final Color warning;

  /// Finds out why the call sounds bad.
  final VoidCallback? onCheck;

  /// Takes less room, where there is a mouse.
  final bool isSmall;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: connection,
    builder: (context, details, _) {
      final battery = CallPlaces.maybeOf(context)?.battery;
      final hasProblem = details?.problem != null;
      return HoverPanel(
        label: hasProblem
            ? 'Connection details, there is a problem'
            : 'Connection details',
        icon: hasProblem
            ? Icons.warning_amber_rounded
            : Icons.signal_cellular_alt,
        text: switch (details?.ping) {
          final ping? => timeInWords(ping),
          null => null,
        },
        colour: hasProblem ? warning : colour,
        isSmall: isSmall,
        foot: switch (onCheck) {
          final check? => (close) => OutlinedButton(
            onPressed: () {
              close();
              check();
            },
            child: const Text('Find out why it sounds bad'),
          ),
          null => null,
        },
        builder: (context) => ValueListenableBuilder(
          valueListenable: connection,
          builder: (context, details, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                child: const Text('Voice connection', style: detailHeading),
              ),
              const SizedBox(height: 6),
              if (details == null)
                const DetailWords('Measuring')
              else
                ..._numbers(context, details),
              if (battery != null) BatteryLine.soFar(battery: battery),
            ],
          ),
        ),
      );
    },
  );

  static String _advice(CallProblem? problem) => switch (problem) {
    CallProblem.lossSent =>
      'Some of what you say gets lost on the way to the server. It is sent '
          'again where that helps, but others hear you later or with gaps. '
          'A network cable often helps.',
    CallProblem.lossReceived =>
      'Some of what others say gets lost on the way to you, so voices come '
          'later or have gaps. If it is only one person, the cause is '
          'probably on their side. Otherwise, a network cable often helps.',
    CallProblem.ping =>
      'The way to the server and back takes long, so you and the others hear '
          'each other late.',
    CallProblem.jitter =>
      'Sound arrives unevenly, so it can have gaps or come late. A network '
          'cable often helps.',
    null => 'Your connection to the server looks fine.',
  };

  static List<Widget> _numbers(BuildContext context, CallDetails details) {
    final CallDetails(:ping, :received, :sent, :held, :codec, :problem) =
        details;
    List<(String, String)> way(String name, VoiceWay way) => [
      if (way.kbps case final kbps?) ...[
        (
          'Packet loss, $name',
          way.lost == null ? 'Measuring' : partInWords(way.lost!),
        ),
        (
          'Jitter, $name',
          way.jitter == null ? 'Measuring' : timeInWords(way.jitter!),
        ),
        ('Data, $name', dataInWords(kbps)),
      ] else
        ('Voice, $name', 'No sound lately'),
    ];
    return [
      DetailWords(
        _advice(problem),
        colour: problem == null ? null : context.palette.warning,
      ),
      const SizedBox(height: 8),
      for (final (name, value) in [
        ('Ping', ping == null ? 'Measuring' : timeInWords(ping)),
        ...way('receiving', received),
        ...way('sending', sent),
        if (held != null) ('Held back to play evenly', timeInWords(held)),
        if (codec != null)
          ('Codec', codec.toLowerCase() == 'opus' ? 'Opus' : codec),
      ])
        DetailRow(name: name, value: value),
      const SizedBox(height: 8),
      const DetailWords(
        'The owner and administrators of this server see your ping and packet '
        'loss too.',
      ),
    ];
  }
}
