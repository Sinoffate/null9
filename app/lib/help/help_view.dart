import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../finding/find_box.dart';
import '../finding/found.dart';
import '../message_body/message_body.dart' show OpenLink, openInBrowser;
import '../screens/parts.dart' show hasLargeText;
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../tour/tour.dart';
import 'answers.dart';
import 'help_text.dart';

/// Opens a guide. Tests put something else here.
@visibleForTesting
OpenLink openGuide = openInBrowser;

/// Where someone tells us that something is wrong. It is on GitHub until the app can send it
/// to the person's own server.
const tellUs = ToGuide('getting-started.md#5-tell-us-what-went-wrong');

Future<void> openHelpGuide(BuildContext context, ToGuide guide) async {
  final messenger = ScaffoldMessenger.of(context);
  bool isOpen;
  try {
    // ignore: invalid_use_of_visible_for_testing_member
    isOpen = await openGuide(guide.address);
  } on PlatformException {
    isOpen = false;
  }
  if (isOpen) return;
  messenger.showSnackBar(
    SnackBar(content: Text("Your browser didn't open. Go to ${guide.address}")),
  );
}

/// What a button of an answer can do here and now.
class HelpDoor {
  const HelpDoor(VoidCallback this.open) : whyNot = null;

  /// What it needs is not there now.
  const HelpDoor.closed(String this.whyNot) : open = null;

  final VoidCallback? open;
  final String? whyNot;
}

/// Opens the help from a place where something often goes wrong.
class HelpScope extends InheritedWidget {
  const HelpScope({super.key, required this.open, required super.child});

  final void Function(HelpAnswer answer) open;

  static HelpScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<HelpScope>();

  @override
  bool updateShouldNotify(HelpScope old) => false;
}

/// A question mark that opens one answer. Nothing where there is no way to it, such as in a
/// window of its own.
class HelpSign extends StatelessWidget {
  const HelpSign(this.title, {super.key, this.color});

  /// Of the answer.
  final String title;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scope = HelpScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return IconButton(
      color: color,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      tooltip: 'Help: $title',
      onPressed: () => scope.open(helpAnswer(title)),
      icon: const Icon(Icons.help_outline),
    );
  }
}

/// The widest that the help gets, as it is read and not worked in.
const _widest = 760.0;

/// A part of the help that stays in view below the rest: how to tell us.
class _Tell extends StatelessWidget {
  const _Tell({required this.words, required this.button});

  final String words;
  final String button;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      words,
      style: TextStyle(fontSize: 16, color: context.palette.muted),
    );
    final press = OutlinedButton(
      onPressed: () => unawaited(openHelpGuide(context, tellUs)),
      child: Text(button),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: hasLargeText(context)
          ? Wrap(spacing: 12, runSpacing: 8, children: [text, press])
          : Row(
              spacing: 12,
              children: [
                Expanded(child: text),
                press,
              ],
            ),
    );
  }
}

/// A row that leads to an answer.
class _AnswerRow extends StatelessWidget {
  const _AnswerRow(this.answer, {required this.onTap});

  final HelpAnswer answer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: palette.corners,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: isTouch ? 48 : 34),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  answer.name,
                  style: TextStyle(fontSize: 16, color: palette.text),
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: palette.text),
            ],
          ),
        ),
      ),
    );
  }
}

/// Every answer, in groups of which one is open.
class HelpPage extends StatelessWidget {
  const HelpPage({
    super.key,
    required this.groups,
    required this.open,
    required this.onGroup,
    required this.onAnswer,
    this.search,
    this.onAll,
  });

  /// With the answers that fit this device.
  final List<(HelpGroup, List<HelpAnswer>)> groups;

  /// The open group. Null for none.
  final HelpGroup? open;
  final void Function(HelpGroup? group) onGroup;
  final void Function(HelpAnswer answer) onAnswer;

  /// The box of the page, where none stands beside it.
  final HelpSearch? search;

  /// Shows all of them. While it is there, the page has only the first ones.
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onAll = this.onAll;
    final parts = onAll != null
        ? _first(onAll)
        : [
            if (search == null)
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 16),
                child: Text(
                  'Short answers. They are in the app, so they work without '
                  'internet too. Type above what is wrong, such as "nobody '
                  'hears me".',
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.5,
                    color: palette.muted,
                  ),
                ),
              )
            else
              const SizedBox(height: 8),
            for (final (group, answers) in groups) ...[
              Divider(height: 1, color: palette.line),
              _Heading(
                group.title,
                count: answers.length,
                isOpen: group == open,
                onTap: () => onGroup(group == open ? null : group),
              ),
              if (group == open)
                _Answers(
                  answers,
                  onAnswer: onAnswer,
                  hasTour: group == helpGroups.first,
                ),
            ],
          ];
    final below = [
      Divider(height: 1, color: palette.line),
      _Tell(
        words: 'Is something wrong with Null9 itself?',
        button: search == null ? 'Tell us what went wrong' : 'Tell us',
      ),
    ];
    // Large text needs the room for what is above.
    final scrolls = hasLargeText(context);
    if (search case final search?) {
      return FindList(
        finding: search.finding,
        hint: 'What is wrong?',
        all: search.all,
        onClose: search.onClose,
        isOnMain: true,
        whereNothing: [
          OutlinedButton(
            onPressed: () {
              search.finding.clear();
              onAll?.call();
            },
            child: const Text('All answers'),
          ),
          OutlinedButton(
            onPressed: () => unawaited(openHelpGuide(context, tellUs)),
            child: const Text('Tell us'),
          ),
        ],
        pages: [...parts, if (scrolls) ...below],
        below: scrolls
            ? const SizedBox.shrink()
            : Padding(
                padding: EdgeInsets.symmetric(horizontal: palette.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: below,
                ),
              ),
      );
    }
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _widest + 2 * palette.inset),
        child: Column(
          children: [
            Expanded(
              child: ListView(
                key: const PageStorageKey('help'),
                padding: palette.page(top: 8),
                children: [...parts, if (scrolls) ...below],
              ),
            ),
            if (!scrolls)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: palette.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: below,
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _first(VoidCallback onAll) => [
    for (final (_, answers) in groups)
      for (final answer in answers)
        if (answer.isFirst) _AnswerRow(answer, onTap: () => onAnswer(answer)),
    Center(
      child: TextButton(
        onPressed: onAll,
        child: Text(
          'All ${groups.fold(0, (sum, group) => sum + group.$2.length)} answers',
        ),
      ),
    ),
  ];
}

/// What the box of a [HelpPage] needs.
class HelpSearch {
  const HelpSearch({
    required this.finding,
    required this.all,
    required this.onClose,
  });

  final Finding finding;
  final List<Found> Function() all;

  /// For Escape in an empty box.
  final VoidCallback onClose;
}

class _Heading extends StatelessWidget {
  const _Heading(
    this.title, {
    required this.count,
    required this.isOpen,
    required this.onTap,
  });

  final String title;
  final int count;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      header: true,
      button: true,
      expanded: isOpen,
      label: '$title, $count answers',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            spacing: 10,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: palette.text,
                  ),
                ),
              ),
              Text(
                '$count',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
              Icon(
                isOpen ? Icons.expand_less : Icons.expand_more,
                size: 22,
                color: palette.text,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Answers extends StatelessWidget {
  const _Answers(this.answers, {required this.onAnswer, required this.hasTour});

  final List<HelpAnswer> answers;
  final void Function(HelpAnswer answer) onAnswer;
  final bool hasTour;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: LayoutBuilder(
      builder: (context, box) {
        final rows = [
          for (final answer in answers)
            _AnswerRow(answer, onTap: () => onAnswer(answer)),
        ];
        final isWide = box.maxWidth >= 600 * ReadingScope.room(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!isWide)
              ...rows
            else
              for (var i = 0; i < rows.length; i += 2)
                Row(
                  spacing: 36,
                  children: [
                    Expanded(child: rows[i]),
                    Expanded(
                      child: rows.elementAtOrNull(i + 1) ?? const SizedBox(),
                    ),
                  ],
                ),
            if (hasTour) const _TourAgain(),
          ],
        );
      },
    ),
  );
}

/// Starts the tour again, but not during a call.
class _TourAgain extends StatelessWidget {
  const _TourAgain();

  @override
  Widget build(BuildContext context) => switch (TourScope.maybeOf(context)) {
    TourScope(:final isInCall, :final onAgain?) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton(
            onPressed: isInCall ? null : onAgain,
            child: const Text('Show the tour'),
          ),
          Text(
            isInCall
                ? 'You can see it when your call has ended.'
                : 'A few notes show you where to talk, write and share.',
            style: TextStyle(fontSize: 15, color: context.palette.muted),
          ),
        ],
      ),
    ),
    _ => const SizedBox.shrink(),
  };
}

/// One answer, with buttons to where it happens.
class HelpAnswerPage extends StatelessWidget {
  const HelpAnswerPage({
    super.key,
    required this.answer,
    required this.doorOf,
    required this.onAnswer,
    this.lock,
  });

  final HelpAnswer answer;

  /// Null for a button that has no place here.
  final HelpDoor? Function(HelpWay way) doorOf;
  final void Function(HelpAnswer answer) onAnswer;

  /// Why this person can't do it, and whom to ask.
  final String? lock;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final doors = [
      for (final button in answer.buttons)
        if (button.way case final ToGuide guide)
          (button, HelpDoor(() => unawaited(openHelpGuide(context, guide))))
        else if (doorOf(button.way) case final door?)
          (button, door),
    ];
    final close = [for (final title in answer.closeTo) helpAnswer(title)]
        .where((one) => one.on.isHere)
        .toList();
    final small = TextStyle(fontSize: 15, color: palette.muted);
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 620 + 2 * palette.inset),
        child: ListView(
          // "Back" finds it where it was.
          key: PageStorageKey('help ${answer.name}'),
          padding: palette.page(top: 10),
          children: [
            HelpWords(answer, group: groupOf(answer)),
            if (lock case final lock?)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Row(
                  spacing: 10,
                  children: [
                    Icon(Icons.lock_outline, size: 18, color: palette.muted),
                    Expanded(child: Text(lock, style: small)),
                  ],
                ),
              ),
            if (doors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final (index, (button, door)) in doors.indexed)
                      _Button(button, door, isFirst: index == 0),
                  ],
                ),
              ),
            for (final why in {for (final (_, door) in doors) ?door.whyNot})
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(why, style: small),
              ),
            if (doors.any((one) => one.$1.way is ToGuide))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Opens your browser.', style: small),
              ),
            const SizedBox(height: 16),
            Divider(height: 1, color: palette.line),
            if (close.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 4),
                child: Semantics(
                  header: true,
                  child: Text(
                    'Close to this',
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
                ),
              ),
              for (final one in close)
                _AnswerRow(one, onTap: () => onAnswer(one)),
            ],
            const _Tell(words: 'Still no luck?', button: "This didn't help"),
          ],
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button(this.button, this.door, {required this.isFirst});

  final HelpButton button;
  final HelpDoor door;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(switch (button.way) {
      ToGuide() => Icons.open_in_new,
      ToPlace(place: HelpPlace.share) => Icons.monitor,
      ToSetting(setting: 'Test my microphone') => Icons.mic_none,
      _ => Icons.arrow_forward,
    }, size: 20);
    final text = Text(button.text);
    // The guides need the internet, so they never are the first thing to try.
    return isFirst && button.way is! ToGuide
        ? FilledButton.icon(onPressed: door.open, icon: icon, label: text)
        : OutlinedButton.icon(onPressed: door.open, icon: icon, label: text);
  }
}
