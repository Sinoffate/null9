import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/palette.dart';
import 'reading_sign.dart';
import 'type_to_talk.dart';

/// Why this person can't type to talk now, in two parts.
typedef TalkBlock = ({IconData icon, String title, String text, bool isTaken});

/// Opens the page of Windows that adds voices.
Future<void> openWindowsVoices() => launchUrl(Uri.parse('ms-settings:speech'));

/// The box to type what a computer's voice says in the call. It stands where the soundboard
/// does.
class TypeToTalkCard extends StatefulWidget {
  const TypeToTalkCard({
    super.key,
    required this.talk,
    required this.field,
    required this.channelName,
    required this.block,
    required this.soundName,
    required this.onClose,
    this.openVoices = openWindowsVoices,
  });

  final TypeToTalk talk;

  /// Belongs to whoever opens the box, so that a key can bring the cursor back.
  final FocusNode field;
  final String channelName;

  /// Null when they can.
  final TalkBlock? block;

  /// The sound that a line may have to wait for.
  final String? Function() soundName;
  final VoidCallback onClose;
  final Future<void> Function() openVoices;

  @override
  State<TypeToTalkCard> createState() => _TypeToTalkCardState();
}

class _TypeToTalkCardState extends State<TypeToTalkCard> {
  late final _text = TextEditingController(text: _talk.draft);

  /// The person may have added a voice meanwhile.
  late final _window = AppLifecycleListener(onResume: _talk.findVoices);

  /// What a screen reader heard last.
  String _said = '';

  TypeToTalk get _talk => widget.talk;
  bool get _hasNoVoice => _talk.voices?.isEmpty ?? false;

  @override
  void initState() {
    super.initState();
    _window;
    _talk.addListener(_onTalk);
    unawaited(_talk.findVoices());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.field.requestFocus();
      if (widget.block == null) {
        _say('Everyone in ${widget.channelName} hears a computer voice');
      }
    });
  }

  @override
  void dispose() {
    _window.dispose();
    _talk.removeListener(_onTalk);
    _text.dispose();
    super.dispose();
  }

  void _onTalk() {
    if (_talk.draft != _text.text) {
      _text.value = TextEditingValue(
        text: _talk.draft,
        selection: TextSelection.collapsed(offset: _talk.draft.length),
      );
    }
    final waiting = _talk.waiting.length;
    final now = [
      if (_talk.reading != null) _talk.isHeld ? 'Waiting' : 'Reading',
      if (waiting > 0) waiting == 1 ? '1 line waits' : '$waiting lines wait',
      if (_talk.problem ?? _talk.unread.lastOrNull?.$2 case final problem?)
        _wordsOf(problem).$1,
      if (_talk.length > TypeToTalk.longestLine) 'Too long',
    ].join('. ');
    if (now == _said) return;
    _said = now;
    if (now.isNotEmpty) _say(now);
  }

  /// Says it without moving the cursor. Never what the person typed.
  void _say(String words) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      words,
      Directionality.of(context),
    ),
  );

  (String, String) _wordsOf(TalkProblem problem) => switch (problem) {
    TalkProblem.unreadable => (
      "This voice can't read that",
      (_talk.voices?.length ?? 0) > 1
          ? 'Another voice may know these characters.'
          // The one voice there is, on Linux.
          : 'It knows English letters, numbers and signs.',
    ),
    TalkProblem.failed => ('That was not read', 'Try again.'),
  };

  void _send() {
    _talk.say();
    widget.field.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      },
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Type to talk',
        child: Material(
          color: palette.main,
          elevation: 6,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: BorderSide(color: palette.muted),
          ),
          child: ListenableBuilder(
            listenable: _talk,
            builder: (context, _) => SingleChildScrollView(
              // The field is at the bottom, and stays in view.
              reverse: true,
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Type to talk',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close type to talk',
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  ..._content(palette),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(Palette palette) {
    if (widget.block case final block?) {
      return [
        _News(
          icon: block.icon,
          title: block.title,
          text: block.text,
          isBad: block.isTaken,
        ),
        _writing(palette, isOn: false),
      ];
    }
    if (_hasNoVoice) {
      return [
        _News(
          icon: Icons.info_outline,
          title: 'This computer has no voice yet',
          text:
              'Add one in Windows, under Time & language, Speech. Then come '
              'back here.',
          action: FilledButton(
            onPressed: () => unawaited(widget.openVoices()),
            child: const Text('Open settings'),
          ),
        ),
      ];
    }
    final reading = _talk.reading;
    final isHeld = _talk.isHeld;
    final waiting = [if (isHeld) reading!, ..._talk.waiting];
    return [
      if (isHeld)
        _News(
          icon: Icons.volume_up_outlined,
          title: switch (widget.soundName()) {
            final name? => '$name is playing',
            null => 'A sound is playing',
          },
          text: waiting.length == 1
              ? 'Your line comes after it.'
              : 'Your lines come after it.',
        )
      else if (reading != null)
        _BeingRead(text: reading.text, onStop: _talk.skip),
      if (waiting.isNotEmpty)
        Column(
          children: [
            for (final (index, line) in waiting.indexed)
              _LineRow(
                start: Text(
                  '${index + 1}',
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
                text: line.text,
                onRemove: () => _talk.remove(line),
              ),
          ],
        ),
      for (final (line, problem) in _talk.unread)
        _LineRow(
          start: Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: palette.danger,
          ),
          title: _wordsOf(problem).$1,
          text: line.text,
          onRemove: () => _talk.remove(line),
          onTryAgain: _talk.isFull ? null : () => _talk.tryAgain(line),
        ),
      if (_talk.problem case final problem?)
        _News(
          icon: Icons.warning_amber_rounded,
          title: _wordsOf(problem).$1,
          text: _wordsOf(problem).$2,
          isBad: true,
        ),
      _writing(palette, isOn: !_talk.isFull),
      Row(
        spacing: 12,
        children: [
          Expanded(
            child: Text(
              'Everyone in ${widget.channelName} hears a computer voice. The text '
              'is not sent or kept.',
              style: TextStyle(fontSize: 14, color: palette.muted),
            ),
          ),
          if ((_talk.voices?.length ?? 0) > 1) _VoiceButton(talk: _talk),
        ],
      ),
    ];
  }

  Widget _writing(Palette palette, {required bool isOn}) {
    final length = _talk.length;
    final isTooLong = length > TypeToTalk.longestLine;
    OutlineInputBorder border(Color colour) => OutlineInputBorder(
      borderRadius: palette.corners,
      borderSide: BorderSide(color: colour),
    );
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: CallbackShortcuts(
            // A line has no lines of its own.
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter, shift: true):
                  () {},
            },
            child: TextField(
              controller: _text,
              focusNode: widget.field,
              enabled: widget.block == null,
              // It keeps the cursor for when a line is done.
              readOnly: !isOn,
              minLines: 1,
              maxLines: 8,
              // With several lines, Enter would otherwise start a new one.
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.send,
              inputFormatters: [
                FilteringTextInputFormatter.deny(
                  RegExp(r'\s*[\r\n]+\s*'),
                  replacementString: ' ',
                ),
              ],
              // The words are nobody's business, so no keyboard learns them.
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              onChanged: (text) => _talk.draft = text,
              onEditingComplete: _send,
              decoration: InputDecoration(
                hintMaxLines: 1,
                hintText: _talk.isFull
                    ? 'Wait until a line is done'
                    : 'Type what to say',
                enabledBorder: border(
                  isTooLong ? palette.danger : palette.muted,
                ),
                focusedBorder: border(
                  isTooLong ? palette.danger : palette.accent,
                ),
                suffixIconConstraints: const BoxConstraints(),
                suffixIcon: length == 0
                    ? null
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          '$length of ${TypeToTalk.longestLine}',
                          style: TextStyle(
                            fontSize: 14,
                            color: isTooLong ? palette.danger : palette.muted,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
        FilledButton(
          onPressed: isOn && _talk.canSay ? _send : null,
          child: const Text('Say it'),
        ),
      ],
    );
  }
}

/// Something that the person has to know before they type.
class _News extends StatelessWidget {
  const _News({
    required this.icon,
    required this.title,
    required this.text,
    this.isBad = false,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final bool isBad;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Icon(icon, size: 20, color: isBad ? palette.danger : palette.text),
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  text,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
        ),
        ?action,
      ],
    );
  }
}

class _BeingRead extends StatelessWidget {
  const _BeingRead({required this.text, required this.onStop});

  final String text;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: palette.corners,
        border: Border.all(color: palette.warning, width: 2),
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(readsOutIcon, size: 18, color: palette.warning),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Being read',
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
                Text(
                  text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16),
                ),
              ],
            ),
          ),
          OutlinedButton.icon(
            onPressed: onStop,
            icon: const Icon(Icons.stop, size: 18),
            label: const Text('Stop', semanticsLabel: 'Stop this line'),
          ),
        ],
      ),
    );
  }
}

/// A line that waits, or one that did not work.
class _LineRow extends StatelessWidget {
  const _LineRow({
    required this.start,
    required this.text,
    required this.onRemove,
    this.title,
    this.onTryAgain,
  });

  final Widget start;
  final String text;
  final VoidCallback onRemove;

  /// Why it did not work.
  final String? title;
  final VoidCallback? onTryAgain;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 14),
    child: Row(
      spacing: 14,
      children: [
        start,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title case final title?)
                Text(
                  title,
                  style: TextStyle(fontSize: 14, color: context.palette.muted),
                ),
              Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
            ],
          ),
        ),
        if (title != null)
          TextButton(onPressed: onTryAgain, child: const Text('Try again')),
        IconButton(
          tooltip: 'Remove this line',
          visualDensity: VisualDensity.compact,
          onPressed: onRemove,
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    ),
  );
}

/// Picks the voice for typed lines. It is not the one that reads messages to the person.
class _VoiceButton extends StatelessWidget {
  const _VoiceButton({required this.talk});

  final TypeToTalk talk;

  @override
  Widget build(BuildContext context) {
    final voices = talk.voices ?? const [];
    final chosen = voices
        .where((voice) => voice.id == talk.voiceId)
        .firstOrNull;
    final palette = context.palette;
    return MenuAnchor(
      menuChildren: [
        for (final (id, name) in [
          (null, "The system's choice"),
          for (final voice in voices)
            (voice.id, '${voice.name} (${voice.language})'),
        ])
          Semantics(
            selected: id == chosen?.id,
            child: MenuItemButton(
              leadingIcon: Icon(
                Icons.check,
                size: 18,
                color: id == chosen?.id ? null : Colors.transparent,
              ),
              onPressed: () => talk.voiceId = id,
              child: Text(name),
            ),
          ),
      ],
      builder: (context, menu, _) => TextButton(
        style: TextButton.styleFrom(foregroundColor: palette.text),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Text('Voice', style: TextStyle(color: palette.muted)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Text(
                chosen?.name ?? 'Automatic',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.keyboard_arrow_down, size: 18),
          ],
        ),
      ),
    );
  }
}
