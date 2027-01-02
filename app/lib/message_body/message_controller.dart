import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../times/moment.dart';
import '../times/moment_sign.dart';
import '../times/moment_window.dart';
import 'spoilers.dart';

/// The text of a message that someone is writing. Its times show as they will in the message,
/// and are one piece each: the cursor goes past them, and one Backspace takes one out. Its
/// spoilers stay readable, on a color of their own.
class MessageController extends TextEditingController {
  MessageController({super.text, required this.triesLater});

  /// Whether times and spoilers show as more than their words. Asked for each time.
  final bool Function() triesLater;

  /// For the text field, so that no part of a time stays behind.
  late final List<TextInputFormatter> formatters = [
    TextInputFormatter.withFunction(
      (old, next) => triesLater() ? _withoutHalfMoments(old, next) : next,
    ),
  ];

  @override
  set value(TextEditingValue next) =>
      super.value = triesLater() ? _besideMoments(selection, next) : next;

  /// Puts [words] at the cursor, in place of what is selected.
  void write(String words) {
    // Without a cursor, at the end.
    final (from, to) = selection.isValid
        ? (selection.start, selection.end)
        : (text.length, text.length);
    _replace(from, to, '$words ');
  }

  /// Puts the bars of a spoiler around what is selected, or around the cursor.
  void hide() {
    final (from, to) = selection.isValid
        ? (selection.start, selection.end)
        : (text.length, text.length);
    final hidden = text.substring(from, to);
    // A block of code needs lines of its own.
    final before = _fence.hasMatch(hidden.split('\n').first) ? '||\n' : '||';
    final after =
        hidden.contains('\n') && _fence.hasMatch(hidden.split('\n').last)
        ? '\n||'
        : '||';
    _replace(from, to, '$before$hidden$after');
    if (hidden.isEmpty) {
      selection = TextSelection.collapsed(offset: from + 2);
    }
  }

  void _replace(int from, int to, String words) {
    final before = '${text.substring(0, from)}$words';
    value = TextEditingValue(
      text: before + text.substring(to),
      selection: TextSelection.collapsed(offset: before.length),
    );
  }

  Future<void> _change(BuildContext context, RegExpMatch old) async {
    final chosen = await chooseMoment(context, from: readMoment(old[1]!));
    // The text can be another one by now.
    if (chosen == null || !text.startsWith(old[0]!, old.start)) return;
    _replace(old.start, old.end, writeMoment(chosen));
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final moments = triesLater() ? _momentsOf(text) : const <RegExpMatch>[];
    final spoilers = triesLater() ? spoilersIn(text) : const <TextRange>[];
    if (moments.isEmpty && spoilers.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final spans = <InlineSpan>[];
    void addText(int from, int to) {
      final places = {
        from,
        for (final TextRange(:start, :end) in [composing, ...spoilers])
          for (final at in [start, end])
            if (at > from && at < to) at,
        to,
      }.toList()..sort();
      for (final (index, start) in places.indexed.take(places.length - 1)) {
        final isComposing = start >= composing.start && start < composing.end;
        spans.add(
          TextSpan(
            text: text.substring(start, places[index + 1]),
            style: TextStyle(
              decoration: isComposing ? TextDecoration.underline : null,
              backgroundColor:
                  spoilers.any((one) => start >= one.start && start < one.end)
                  ? context.palette.openSpoiler
                  : null,
            ),
          ),
        );
      }
    }

    var done = 0;
    for (final match in moments) {
      if (match.start > done) addText(done, match.start);
      spans
        ..add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: MomentSign.inBox(
              readMoment(match[1]!)!,
              onChange: () => unawaited(_change(context, match)),
            ),
          ),
        )
        // The sign counts as one character. The rest is there, or every place in the text
        // after it would be wrong, but takes no room.
        ..add(
          TextSpan(
            text: match[0]!.substring(1),
            style: const TextStyle(fontSize: 0.01, color: Colors.transparent),
          ),
        );
      done = match.end;
    }
    if (done < text.length) addText(done, text.length);
    return TextSpan(style: style, children: spans);
  }
}

/// Only those that exist, because only they show as a sign.
List<RegExpMatch> _momentsOf(String text) => [
  for (final match in momentPattern.allMatches(text))
    if (readMoment(match[1]!) != null) match,
];

/// Moves both ends of the selection out of the times in the text. [before] is where it was.
TextEditingValue _besideMoments(TextSelection before, TextEditingValue next) {
  final TextEditingValue(:text, :selection) = next;
  if (!selection.isValid) return next;
  var TextSelection(baseOffset: base, extentOffset: extent) = selection;
  for (final RegExpMatch(:start, :end) in _momentsOf(text)) {
    bool isInside(int place) => place > start && place < end;
    if (isInside(extent)) {
      // Past it, from whichever side the cursor came.
      extent = before.extentOffset == end ? start : end;
      if (selection.isCollapsed) base = extent;
    }
    if (isInside(base)) base = base < extent ? start : end;
  }
  if (base == selection.baseOffset && extent == selection.extentOffset) {
    return next;
  }
  return next.copyWith(
    selection: selection.copyWith(baseOffset: base, extentOffset: extent),
  );
}

final _mark = RegExp('[\u2066-\u2069]');

/// How many marks stand in [text] without a whole time between them.
int _loose(String text) =>
    _mark.allMatches(text.replaceAll(momentPattern, '')).length;

/// Takes out the rest of each time that an edit took a part of.
TextEditingValue _withoutHalfMoments(
  TextEditingValue old,
  TextEditingValue next,
) {
  if (old.text == next.text || _loose(next.text) <= _loose(old.text)) {
    return next;
  }
  final shorter = min(old.text.length, next.text.length);
  var from = 0;
  while (from < shorter && old.text[from] == next.text[from]) {
    from++;
  }
  var same = 0;
  while (same < shorter - from &&
      old.text[old.text.length - 1 - same] ==
          next.text[next.text.length - 1 - same]) {
    same++;
  }
  var to = old.text.length - same;
  final added = next.text.substring(from, next.text.length - same);
  for (final RegExpMatch(:start, :end) in _momentsOf(old.text)) {
    if (from < end && to > start) {
      from = min(from, start);
      to = max(to, end);
    }
  }
  final before = '${old.text.substring(0, from)}$added';
  return TextEditingValue(
    text: before + old.text.substring(to),
    selection: TextSelection.collapsed(offset: before.length),
  );
}

final _fence = RegExp(r'^[ \t>]*(?:`{3,}[^`]*|~{3,}.*)$');
final _command = RegExp(r'^/time(?:\s+(.*))?$', caseSensitive: false);

/// Whether [controller] holds `/time` and nothing else but a time of day. Then it writes that
/// time, or lets the person choose one, instead of being a message.
bool takeTimeCommand(BuildContext context, MessageController controller) {
  if (!controller.triesLater()) return false;
  final match = _command.firstMatch(controller.text.trim());
  if (match == null) return false;
  unawaited(
    writeTime(
      context,
      match[1] ?? '',
      (words) => controller._replace(0, controller.text.length, '$words '),
    ),
  );
  return true;
}

/// Gives [write] the next time that clocks show [typed]. Without one, the person chooses.
Future<void> writeTime(
  BuildContext context,
  String typed,
  void Function(String words) write,
) async {
  final moment =
      nextAt(typed, DateTime.now()) ??
      await chooseMoment(context, typed: typed.trim());
  if (moment != null) write(writeMoment(moment));
}

/// Lets the person choose a time, and writes it where their cursor is.
Future<void> addMoment(
  BuildContext context,
  MessageController controller,
  FocusNode focus,
) async {
  final chosen = await chooseMoment(context);
  if (chosen == null || !context.mounted) return;
  controller.write(writeMoment(chosen));
  focus.requestFocus();
}
