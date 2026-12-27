import 'package:material_ui/material_ui.dart';

import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../state/code_checks.dart';
import '../theme/palette.dart';

/// Whether a sign stands on the list of channels, which has colours of its own.
enum SignPlace { list, window }

/// What stands beside someone whose sound did not pass the check for a while.
const soundBlocked = 'Sound off, encryption not confirmed';

/// Whether [trust] has a sign outside the window about the call. The rest is normal, and
/// that window has it in words.
bool standsOut(DeviceTrust trust) =>
    trust.isWarning || trust == DeviceTrust.verified;

/// What the app knows about [person]'s device, in words.
String trustWords(CodeChecks checks, CallPerson person) {
  final before = checks.verifiedInstead(person)?.name;
  return switch (checks.trustOf(person)) {
    DeviceTrust.verified => switch (checks.oldNameOf(person)) {
      final old? => 'Verified as $old, now called ${person.name}',
      null => 'Verified',
    },
    DeviceTrust.notVerified => 'Code not compared',
    DeviceTrust.newDevice => 'On a new device. Code not compared',
    DeviceTrust.otherDevice => 'Not the device you verified',
    DeviceTrust.sameName => 'May not be ${before ?? person.name}',
    DeviceTrust.removed => 'You removed this device',
    DeviceTrust.wrongPerson =>
      'This device was verified as ${before ?? 'someone else'}',
  };
}

Color trustColour(Palette palette, DeviceTrust trust, SignPlace place) {
  final isList = place == SignPlace.list;
  return switch (trust) {
    DeviceTrust.verified => isList ? palette.listText : palette.text,
    DeviceTrust.notVerified ||
    DeviceTrust.newDevice => isList ? palette.listMuted : palette.muted,
    _ => isList ? palette.listDanger : palette.danger,
  };
}

/// The sign for what the app knows about a device. The words have to be somewhere near it.
class TrustIcon extends StatelessWidget {
  const TrustIcon(this.trust, {super.key, required this.place, this.size = 18});

  final DeviceTrust trust;
  final SignPlace place;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colour = trustColour(context.palette, trust, place);
    return switch (trust) {
      DeviceTrust.notVerified => ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(size),
          painter: _DashedShield(colour),
        ),
      ),
      _ => Icon(
        switch (trust) {
          DeviceTrust.verified => Icons.verified_user_outlined,
          DeviceTrust.newDevice => Icons.error_outline,
          _ => Icons.warning_amber_rounded,
        },
        size: size,
        color: colour,
      ),
    };
  }
}

/// The sign with its words beside it.
class TrustLine extends StatelessWidget {
  const TrustLine({super.key, required this.checks, required this.person});

  final CodeChecks checks;
  final CallPerson person;

  @override
  Widget build(BuildContext context) {
    final trust = checks.trustOf(person);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        TrustIcon(trust, place: SignPlace.window),
        Expanded(
          child: Text(
            trustWords(checks, person),
            style: TextStyle(
              fontSize: 14,
              color: trustColour(context.palette, trust, SignPlace.window),
            ),
          ),
        ),
      ],
    );
  }
}

/// Looks unfinished on purpose, so that nobody takes it for the sign of someone verified.
class _DashedShield extends CustomPainter {
  const _DashedShield(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final shield = Path()
      ..moveTo(12, 2.2)
      ..lineTo(20, 5.2)
      ..lineTo(20, 11)
      ..cubicTo(20, 16.2, 16.6, 20.6, 12, 21.8)
      ..cubicTo(7.4, 20.6, 4, 16.2, 4, 11)
      ..lineTo(4, 5.2)
      ..close();
    final pen = Paint()
      ..color = colour
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final line in shield.computeMetrics()) {
      final step = line.length / 11;
      for (var n = 0; n < 11; n++) {
        canvas.drawPath(line.extractPath(n * step, (n + 0.55) * step), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedShield old) => old.colour != colour;
}
