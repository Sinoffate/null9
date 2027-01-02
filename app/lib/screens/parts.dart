import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../theme/palette.dart';
import '../theme/people_look.dart';
import '../theme/reading.dart';

/// The Null9 sign: a crossed zero and a nine.
class Mark extends StatelessWidget {
  const Mark({super.key, this.width = 230});

  final double width;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Null9',
    image: true,
    child: CustomPaint(
      size: Size(width, width * 26 / 46),
      painter: _MarkPainter(context.palette.listAccent),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.5;
    canvas
      ..scale(size.width / 46)
      ..drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(3, 3, 16, 20),
          const Radius.circular(8),
        ),
        paint,
      )
      ..drawLine(const Offset(6.5, 19), const Offset(15.5, 7), paint)
      ..drawCircle(const Offset(34, 10), 7, paint)
      ..drawPath(
        Path()
          ..moveTo(41, 10)
          ..relativeCubicTo(0, 7, -3, 11, -8, 13),
        paint,
      );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.colour != colour;
}

/// A coloured square with someone's first letter. Empty for a deleted account, so that
/// nobody takes it for a person. `PersonPicture` shows the picture that someone chose.
class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.id,
    required this.name,
    this.size = 38,
  });

  final String id;
  final String name;
  final double size;

  /// The rounding of a picture of this size.
  static BorderRadius cornersOf(BuildContext context, double size) =>
      PeopleLook.of(context) == null
      ? BorderRadius.circular(size * 0.28)
      : BorderRadius.zero;

  static const _colours = [
    Color(0xFFFF9F80),
    Color(0xFF9FC9FF),
    Color(0xFFC9E07A),
    Color(0xFFE2B2F5),
    Color(0xFF86DFD0),
    Color(0xFFF3C4A0),
    Color(0xFFFFB0C8),
  ];

  /// The same person gets the same colour on every device.
  static Color colourOf(String id) {
    final sum = id.codeUnits.fold(0, (sum, unit) => sum * 31 + unit & 0xFFFFFF);
    return _colours[sum % _colours.length];
  }

  @override
  Widget build(BuildContext context) {
    final isGone = id == deletedAccountId;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isGone ? context.palette.line : colourOf(id),
          borderRadius: cornersOf(context, size),
        ),
        child: Text(
          isGone ? '' : name.characters.firstOrNull?.toUpperCase() ?? '?',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: const Color(0xFF0C2528),
            fontWeight: FontWeight.bold,
            fontSize: size * 0.42,
          ),
        ),
      ),
    );
  }
}

/// For a text field that has to fit into [longest] characters, as the server counts them.
List<TextInputFormatter> noLongerThan(int longest) => [
  LengthLimitingTextInputFormatter(longest),
  // An emoji can be several of the characters that are counted there.
  TextInputFormatter.withFunction(
    (old, now) => now.text.runes.length > longest ? old : now,
  ),
];

/// A text field with its name above it.
class LabelledField extends StatelessWidget {
  const LabelledField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.help,
    this.button,
    this.lines = 1,
    this.isSecret = false,
    this.isCode = false,
    this.isEnabled = true,
    this.autofocus = false,
    this.keyboardType,
    this.autofillHints,
    this.onSubmitted,
    this.onChanged,
    this.longest,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;

  /// Shown under the field.
  final String? help;

  /// Shown at the end of the field.
  final Widget? button;

  /// How many lines of text it has room for.
  final int lines;
  final bool isSecret;

  /// Whether it is for a code that no keyboard should learn. What is typed can be read.
  final bool isCode;
  final bool isEnabled;
  final bool autofocus;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final VoidCallback? onSubmitted;
  final ValueChanged<String>? onChanged;

  /// How many characters fit. Null for no limit.
  final int? longest;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(label, style: const TextStyle(fontSize: 15)),
      ),
      const SizedBox(height: 6),
      Semantics(
        label: label,
        child: TextField(
          controller: controller,
          enabled: isEnabled,
          autofocus: autofocus,
          obscureText: isSecret,
          minLines: lines,
          maxLines: lines,
          autocorrect: false,
          enableSuggestions: !isSecret && !isCode,
          enableIMEPersonalizedLearning: !isSecret && !isCode,
          keyboardType: keyboardType,
          autofillHints: autofillHints,
          textInputAction: lines > 1
              ? TextInputAction.newline
              : onSubmitted == null
              ? TextInputAction.next
              : TextInputAction.done,
          inputFormatters: [
            if (longest case final longest?) ...noLongerThan(longest),
          ],
          onChanged: onChanged,
          onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
          decoration: InputDecoration(
            hintText: hint,
            helperText: help,
            helperMaxLines: 5,
            suffixIcon: button,
          ),
        ),
      ),
    ],
  );
}

/// A framed message with an icon, for something the person should know.
class Note extends StatelessWidget {
  const Note({
    super.key,
    required this.text,
    this.title,
    this.icon = Icons.warning_amber_rounded,
    this.action,
    this.isBelow = false,
    this.isError = false,
  });

  final String text;

  /// The most important part, in front of [text].
  final String? title;
  final IconData icon;
  final Widget? action;

  /// Whether [action] gets a line of its own, for more than a small button on a phone.
  final bool isBelow;

  /// Whether something went wrong, and not only needs a look.
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = isError ? palette.danger : palette.warning;
    // Beside a button, such words could get one letter to a line.
    final isBelow =
        this.isBelow || ReadingScope.isRoomy(context) && hasLargeText(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border.all(color: colour),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              children: [
                Icon(icon, color: colour),
                const SizedBox(width: 12),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (title case final title?)
                          TextSpan(
                            text: '$title ',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        TextSpan(text: text),
                      ],
                    ),
                    style: TextStyle(fontSize: 16, color: palette.text),
                  ),
                ),
                if (action case final action? when !isBelow) ...[
                  const SizedBox(width: 12),
                  action,
                ],
              ],
            ),
            if (isBelow) ?action,
          ],
        ),
      ),
    );
  }
}

/// Says in red what went wrong with a form.
class Problem extends StatelessWidget {
  const Problem(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: TextStyle(fontSize: 16, color: context.palette.danger),
    ),
  );
}

/// The title of a part of a page.
class PageHeading extends StatefulWidget {
  const PageHeading(
    this.text, {
    super.key,
    this.size = 20,
    this.takesFocus = false,
  });

  final String text;
  final double size;

  /// Whether it gets the focus when it shows up, so that a screen reader starts there and
  /// no keyboard covers what comes before the first field.
  final bool takesFocus;

  @override
  State<PageHeading> createState() => _PageHeadingState();
}

class _PageHeadingState extends State<PageHeading> {
  final _focus = FocusNode(skipTraversal: true);

  @override
  void initState() {
    super.initState();
    if (!widget.takesFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      Scrollable.maybeOf(context)?.position.jumpTo(0);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(widget.text, style: context.palette.heading(widget.size));
    return Semantics(
      header: true,
      child: widget.takesFocus ? Focus(focusNode: _focus, child: text) : text,
    );
  }
}

/// An icon to click that is no higher than a line of text. For a mouse only: a finger needs
/// the usual size.
final flatIconButton = IconButton.styleFrom(
  padding: EdgeInsets.zero,
  minimumSize: const Size(32, 24),
  maximumSize: const Size(40, 24),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// Below this width, the app looks as it does on a phone.
const phoneWidth = 760.0;

TextStyle windowTitle(BuildContext context) => context.palette.heading(24);

/// Such as "3 December".
String dayInWords(DateTime day, {bool withYear = false}) {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${day.day} ${months[day.month - 1]}${withYear ? ' ${day.year}' : ''}';
}

/// Whether text is so large that things side by side on a phone need lines of their own.
bool hasLargeText(BuildContext context) => ReadingScope.room(context, 14) > 16;

/// Stands above what comes from one channel, on a page about all servers.
class PlaceHeading extends StatelessWidget {
  const PlaceHeading({super.key, required this.channel, required this.server});

  /// Null while it has not loaded.
  final Channel? channel;
  final ServerDetails? server;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: EdgeInsets.only(top: palette.headingTop, bottom: 8),
      child: Semantics(
        header: true,
        child: Row(
          spacing: 8,
          children: [
            Icon(
              channel?.kind == ChannelKind.voice
                  ? Icons.volume_up_outlined
                  : Icons.tag,
              size: 18,
              color: palette.muted,
            ),
            Flexible(
              child: Text.rich(
                TextSpan(
                  text: channel?.name ?? 'A channel',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                  children: [
                    if (server case final server?)
                      TextSpan(
                        text: '  ${server.name}',
                        style: TextStyle(
                          fontSize: 15,
                          color: palette.muted,
                          fontWeight: FontWeight.normal,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
