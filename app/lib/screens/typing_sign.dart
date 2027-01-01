import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';

/// Says who else is typing in a channel or thread. Takes the same room when nobody is, so
/// that nothing moves when someone starts.
class TypingSign extends StatelessWidget {
  const TypingSign({
    super.key,
    required this.session,
    required this.timeline,
    this.whenNobody = '',
  });

  final Session session;
  final Timeline timeline;

  /// Stands there while nobody is typing.
  final String whenNobody;

  static const _mostNames = 3;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: max(24, MediaQuery.textScalerOf(context).scale(13) * 1.5),
    child: ListenableBuilder(
      listenable: Listenable.merge([session.typing, session]),
      builder: (context, _) {
        final people = [
          for (final id in session.typing.peopleIn(timeline))
            // Someone who has just joined may not have loaded yet.
            (id: id, name: session.nameOf(id)),
        ];
        final style = TextStyle(fontSize: 13, color: context.palette.muted);
        if (people.isEmpty) {
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              whenNobody,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          );
        }
        return Row(
          spacing: 6,
          children: [
            const _Dots(),
            for (final person in people.take(_mostNames))
              PersonPicture(
                key: ValueKey(person.id),
                id: person.id,
                name: person.name,
                size: 16,
              ),
            Flexible(
              child: Text(
                typingText([for (final person in people) person.name]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Such as "Ann, Ben and Cy are typing".
String typingText(List<String> names) {
  final others = names.length - TypingSign._mostNames;
  final all = [
    ...names.take(TypingSign._mostNames),
    if (others > 0) others == 1 ? '1 other' : '$others others',
  ];
  final last = all.removeLast();
  return all.isEmpty
      ? '$last is typing'
      : '${all.join(', ')} and $last are typing';
}

/// Three dots that light up in turn, unless the system asks for less motion.
class _Dots extends StatefulWidget {
  const _Dots();

  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size(18, 6),
      painter: _DotsPainter(_turn, context.palette.muted),
    ),
  );
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.turn, this.colour) : super(repaint: turn);

  final AnimationController turn;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.height / 2 - 0.5;
    for (var i = 0; i < 3; i++) {
      final wave = sin((turn.value - i / 6) * 2 * pi);
      final light = turn.isAnimating ? 0.65 + 0.35 * wave : 1.0;
      canvas.drawCircle(
        Offset(size.height / 2 + i * size.height, size.height / 2),
        radius,
        Paint()..color = colour.withValues(alpha: light),
      );
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) =>
      old.turn != turn || old.colour != colour;
}
