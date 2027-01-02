import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../counters/counter_windows.dart';
import '../files/attach_files.dart';
import '../permissions/lockdown.dart';
import '../guests/guest_mark.dart';
import '../guests/models.dart';
import '../message_body/message_controller.dart';
import '../permissions/ranks.dart';
import '../permissions/timeouts.dart';
import '../free_times/ask_window.dart';
import '../game_votes/vote_window.dart';
import '../polls/poll_window.dart';
import '../state/call_volumes.dart';
import '../state/closed.dart';
import '../short_commands/short_commands.dart';
import '../streamer_mode/streamer_mode.dart';
import '../state/line_writer.dart';
import '../state/session.dart';
import '../incidents/open_window.dart';
import '../tasks/tasks_view.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../voice_messages/record_voice.dart';
import 'commands.dart';
import 'mention_picker.dart';
import 'parts.dart' show hasLargeText;
import 'resting_cursor.dart';
import 'slow_mode.dart';
import 'timeline_view.dart';

/// Where messages and commands are typed, at the bottom of the command line interface.
class CommandLine extends StatefulWidget {
  const CommandLine({
    super.key,
    required this.session,
    required this.writer,
    required this.commands,
    required this.onSent,
    this.isPhone = false,
  });

  final Session session;
  final LineWriter writer;

  /// Everything that can be typed now. Asked for again each time, because a call changes
  /// what there is.
  final List<Command> Function() commands;

  /// Called after a message, which may have gone to a channel that is not on screen.
  final VoidCallback onSent;

  /// Leaves the keyboard on the screen closed at first, and offers a button for "/".
  final bool isPhone;

  @override
  State<CommandLine> createState() => _CommandLineState();
}

class _CommandLineState extends State<CommandLine> {
  static const _most = 24;

  /// Which suggestion Enter takes.
  int _chosen = 0;
  final _chosenRow = GlobalKey();
  String _before = '';
  Said? _said;

  Session get _session => widget.session;
  MessageController get _text => widget.writer.text;
  FocusNode get _focus => widget.writer.focus;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onText);
  }

  @override
  void dispose() {
    _text.removeListener(_onText);
    super.dispose();
  }

  void _onText() {
    if (_text.text == _before) return;
    _before = _text.text;
    setState(() {
      _chosen = 0;
      // Stays after a command, which empties the line, until something else is typed.
      if (_before.isNotEmpty) _said = null;
    });
  }

  List<Suggestion> get _suggestions => suggestionsFor(
    _text.text,
    widget.commands(),
    own: _own,
    hidesTexts: StreamerScope.hidesDetails(context),
  );

  List<ShortCommand> get _own => _session.shortCommands?.all ?? const [];

  void _write(String line, {int? cursor}) {
    _text.value = TextEditingValue(
      text: line,
      selection: TextSelection.collapsed(offset: cursor ?? line.length),
    );
    _focus.requestFocus();
  }

  /// Writes what [suggestion] stands for, without doing anything yet.
  void _complete(Suggestion suggestion) {
    final Suggestion(:line, :cursor) = suggestion;
    if (cursor == null) return _write(line);
    // The command stood in place of what was begun here, which stays below the text.
    final begun = widget.writer.begun;
    final text = begun.isEmpty ? line : '$line\n$begun';
    // With a slash in front it would be a command again. The space is not sent.
    final space = isCommand(text) ? ' ' : '';
    _write('$space$text', cursor: space.length + cursor);
  }

  Future<void> _take(Suggestion suggestion) async {
    final run = suggestion.run;
    if (run == null) return _complete(suggestion);
    // First, because the command can lead to another channel with a text of its own.
    _text.clear();
    final said = await run();
    if (!mounted) return;
    setState(() => _said = said);
  }

  void _enter() {
    final text = _text.text;
    if (!isCommand(text)) return _send();
    final all = _suggestions;
    if (all.isEmpty) {
      return setState(
        () => _said = nothingFor(text, widget.commands(), own: _own),
      );
    }
    unawaited(_take(all[min(_chosen, all.length - 1)]));
  }

  void _send() => unawaited(_sendWritten());

  Future<void> _sendWritten() async {
    final channel = _session.channel;
    final timeline = _session.timeline;
    if (!widget.writer.isChannelShown) {
      if (_text.text.trim().isEmpty) return;
      return setState(
        () => _said = (
          words: 'Open a channel first. Nothing was sent.',
          isProblem: true,
        ),
      );
    }
    if (channel == null || timeline == null || !_mayWrite(channel)) return;
    if (!await mayAskAi(context, _session, timeline, _text) || !mounted) return;
    if (!sendWritten(_session, timeline, _text)) return;
    setState(
      () => _said = (words: 'Sent to ${channel.name}.', isProblem: false),
    );
    widget.onSent();
  }

  bool _mayWrite(Channel channel) =>
      widget.writer.isChannelShown &&
      channel.kind == ChannelKind.text &&
      channel.may('send_messages') &&
      !_session.needsForm(channel);

  KeyEventResult _onKey(KeyEvent event) {
    if (!isCommand(_text.text) || _text.value.isComposingRangeValid) {
      return KeyEventResult.ignored;
    }
    bool isFor(LogicalKeyboardKey key) =>
        SingleActivator(key).accepts(event, HardwareKeyboard.instance);
    if (isFor(LogicalKeyboardKey.escape)) {
      _text.clear();
      return KeyEventResult.handled;
    }
    final all = _suggestions;
    final shown = min(all.length, _most);
    if (shown == 0) return KeyEventResult.ignored;
    if (isFor(LogicalKeyboardKey.tab)) {
      _complete(all[min(_chosen, shown - 1)]);
    } else if (isFor(LogicalKeyboardKey.arrowDown)) {
      _move((_chosen + 1) % shown);
    } else if (isFor(LogicalKeyboardKey.arrowUp)) {
      _move((_chosen - 1) % shown);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _move(int to) {
    setState(() => _chosen = to);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chosenRow.currentContext case final row?) {
        unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
      }
    });
  }

  Widget _hints(List<Suggestion> all, double width) {
    final palette = context.palette;
    final shown = all.take(_most).toList();
    final chosen = min(_chosen, shown.length - 1);
    // Two columns only where nothing is cut off in them.
    final perColumn =
        width >= 1100 && shown.length > 6 && !hasLargeText(context)
        ? (shown.length / 2).ceil()
        : shown.length;
    return ConstrainedBox(
      constraints: BoxConstraints(
        // Eight and a half of them. The half says that there are more.
        maxHeight: min(
          ReadingScope.room(context, 252),
          MediaQuery.sizeOf(context).height * 0.4,
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.line)),
        ),
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'Commands',
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Down one column and then the next, as the arrow keys go.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var from = 0; from < shown.length; from += perColumn)
                      Expanded(
                        child: Column(
                          children: [
                            for (final (at, one)
                                in shown.indexed.skip(from).take(perColumn))
                              _Hint(
                                key: at == chosen ? _chosenRow : null,
                                suggestion: one,
                                isChosen: at == chosen,
                                onTap: () => unawaited(_take(one)),
                                isPhone: widget.isPhone,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (all.length > _most)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 4,
                    ),
                    child: Text(
                      'And ${all.length - _most} more. Type more of the name.',
                      style: TextStyle(fontSize: 14, color: palette.muted),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Why nothing can be written here, or what came of the last thing typed.
  Widget _status(Channel? channel) {
    final palette = context.palette;
    final style = TextStyle(fontSize: 14, color: palette.muted);
    final over = isCommand(_text.text) ? 0 : tooLong(_text.text.trim());
    if (over > 0) {
      return Text(
        '$over characters too long to send.',
        style: style.copyWith(color: palette.danger),
      );
    }
    if (_said case final said? when said.words.isNotEmpty) {
      return Text(
        said.words,
        style: said.isProblem ? style.copyWith(color: palette.danger) : style,
      );
    }
    if (channel != null &&
        widget.writer.isChannelShown &&
        channel.kind == ChannelKind.text &&
        !channel.may('send_messages')) {
      if (_session.server?.timedOutUntil case final until?) {
        return TimeoutNote(until: until);
      }
      if (_session.server?.lockdown case final lockdown?
          when lockdown.isReadOnly) {
        return LockdownNote(lockdown);
      }
      return Text(
        'You can read this channel but not write in it. Commands still work.',
        style: style,
      );
    }
    if (channel != null &&
        widget.writer.isChannelShown &&
        _session.needsForm(channel)) {
      return Text(
        'New messages here need the form. Type /form to fill it in.',
        style: style,
      );
    }
    // The bar above has a button for it too.
    if (widget.isPhone && ReadingScope.room(context, 14) > 14 * 1.3) {
      return const SizedBox.shrink();
    }
    return Text(
      widget.isPhone
          ? '/normal brings the normal view back.'
          : 'Tab completes a command. /normal brings the normal view back.',
      style: style,
    );
  }

  Widget get _sendButton => IconButton(
    tooltip: 'Send',
    icon: const Icon(Icons.keyboard_return),
    onPressed: _enter,
  );

  @override
  Widget build(BuildContext context) {
    final channel = _session.channel;
    final timeline = _session.timeline;
    final mayWrite = channel != null && _mayWrite(channel);
    final maxBytes = mayWrite && channel.may('attach_files')
        ? _session.server?.maxFileBytes
        : null;
    return LongPastes(
      files: mayWrite ? timeline?.draftFiles : null,
      text: _text,
      maxFileBytes: maxBytes,
      fits: (text) => tooLong(text.trim()) <= 0,
      builder: (context, pastes) =>
          _line(context, pastes: pastes, maxBytes: maxBytes),
    );
  }

  Widget _line(
    BuildContext context, {
    required PasteChoices pastes,
    required int? maxBytes,
  }) {
    final palette = context.palette;
    final channel = _session.channel;
    final timeline = _session.timeline;
    final mayWrite = channel != null && _mayWrite(channel);
    final mayMakePolls = mayWrite && _session.hasPolls;
    final mayFindTimes = mayWrite && _session.hasFreeTimes;
    final mayPlanNights =
        mayWrite && timeline?.root == null && _session.canPlanGameNights;
    final hasTasks = mayWrite && _session.hasTasks(channel);
    final hasCounters = mayWrite && _session.hasCountersIn(channel.id);
    final mayAddTime = mayWrite && _session.triesLater;
    final mayTellBroken = mayWrite && _session.mayOpenIncidents;
    final hints = _suggestions;
    final prompt = TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.bold,
      color: palette.warning,
    );
    return Container(
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border(top: BorderSide(color: palette.warning, width: 2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hints.isNotEmpty)
            Flexible(
              child: LayoutBuilder(
                builder: (_, box) => _hints(hints, box.maxWidth),
              ),
            ),
          if (timeline != null && widget.writer.isChannelShown)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.isPhone ? 14 : 24,
              ),
              child: VoiceBar.of(timeline, onSent: widget.onSent),
            ),
          ListenableBuilder(
            listenable: _text,
            builder: (_, _) => switch (pastes.note()) {
              final note? => Padding(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                child: note,
              ),
              null => const SizedBox.shrink(),
            },
          ),
          if (mayWrite && timeline != null)
            SlowLine(
              wait: timeline.wait,
              hasDraft: _text.text.trim().isNotEmpty && !isCommand(_text.text),
              padding: EdgeInsets.fromLTRB(
                widget.isPhone ? 14 : 24,
                6,
                widget.isPhone ? 14 : 24,
                0,
              ),
            ),
          if (mayWrite && timeline != null)
            ValueListenableBuilder(
              valueListenable: timeline.draftFiles,
              builder: (_, files, _) => files.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                      child: ListenableBuilder(
                        listenable: _text,
                        builder: (_, _) => AttachedFiles(
                          files: timeline.draftFiles,
                          asText: pastes.asText,
                          maxFileBytes: maxBytes,
                          canHide: _session.server?.hasSpoilers ?? false,
                          wordsFor: channel.name,
                        ),
                      ),
                    ),
            ),
          Padding(
            padding: widget.isPhone
                ? const EdgeInsets.fromLTRB(14, 6, 4, 0)
                : const EdgeInsets.fromLTRB(24, 8, 16, 0),
            child: Row(
              spacing: widget.isPhone ? 6 : 12,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: widget.isPhone ? 96 : 220,
                  ),
                  child: ExcludeSemantics(
                    child: Text(
                      '${mayWrite ? channel.name : ''}>',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: prompt,
                    ),
                  ),
                ),
                Expanded(
                  child: _field(channel, pastes.formatters, mayWrite: mayWrite),
                ),
                if (timeline != null &&
                    (maxBytes != null ||
                        mayMakePolls ||
                        mayFindTimes ||
                        mayPlanNights ||
                        hasTasks ||
                        hasCounters ||
                        mayTellBroken ||
                        mayAddTime))
                  AttachButton(
                    files: timeline.draftFiles,
                    maxFileBytes: maxBytes,
                    onMakePoll: mayMakePolls
                        ? () => unawaited(makePoll(context, _session, timeline))
                        : null,
                    onFindTime: mayFindTimes
                        ? () => unawaited(
                            askForFreeTimes(context, _session, timeline),
                          )
                        : null,
                    onPlanGameNight: mayPlanNights
                        ? () => unawaited(
                            planGameNight(
                              context,
                              _session,
                              channelId: channel.id,
                            ),
                          )
                        : null,
                    onAddTask: hasTasks
                        ? () =>
                              unawaited(makeTaskIn(context, _session, channel))
                        : null,
                    onAddCounter: hasCounters
                        ? () => unawaited(
                            addCounterIn(context, _session, channel),
                          )
                        : null,
                    onSomethingBroke: mayTellBroken
                        ? () => unawaited(saySomethingBroke(context, _session))
                        : null,
                    onAddTime: mayAddTime
                        ? () => unawaited(addMoment(context, _text, _focus))
                        : null,
                    onHide: mayAddTime
                        ? () {
                            _text.hide();
                            _focus.requestFocus();
                          }
                        : null,
                  ),
                if (maxBytes != null && timeline != null)
                  RecordVoiceButton(
                    draft: timeline.voiceDraft,
                    maxFileBytes: maxBytes,
                  ),
                // On the keyboard of a phone it is hard to find.
                if (widget.isPhone && _text.text.isEmpty)
                  IconButton(
                    tooltip: 'Commands',
                    icon: Text('/', style: prompt),
                    onPressed: () => _write('/'),
                  ),
                if (mayWrite && timeline != null)
                  ListenableBuilder(
                    listenable: timeline.wait,
                    // Commands need no wait.
                    builder: (_, _) =>
                        timeline.wait.isOn && !isCommand(_text.text)
                        ? SlowSend(wait: timeline.wait)
                        : _sendButton,
                  )
                else
                  _sendButton,
              ],
            ),
          ),
          Padding(
            padding: widget.isPhone
                ? const EdgeInsets.fromLTRB(14, 0, 14, 8)
                : const EdgeInsets.fromLTRB(24, 0, 24, 10),
            child: Semantics(
              container: true,
              liveRegion: true,
              child: _status(channel),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(
    Channel? channel,
    List<TextInputFormatter> formatters, {
    required bool mayWrite,
  }) {
    final field = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => _onKey(event),
      child: CallbackShortcuts(
        bindings: {
          // Shift and Enter still starts a new line.
          const SingleActivator(LogicalKeyboardKey.enter): () {
            if (!_text.value.isComposingRangeValid) _enter();
          },
        },
        child: RestingCursor(
          controller: _text,
          focusNode: _focus,
          child: TextField(
            controller: _text,
            focusNode: _focus,
            autofocus: !widget.isPhone,
            minLines: 1,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            inputFormatters: [..._text.formatters, ...formatters],
            style: const TextStyle(fontSize: 18),
            decoration: InputDecoration(
              filled: false,
              hintMaxLines: 1,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              hintText: mayWrite
                  ? 'Say something, or type / to do anything'
                  : 'Type / to do anything',
            ),
            onChanged: (text) {
              final timeline = _session.timeline;
              if (timeline == null || !mayWrite) return;
              _session.typing.typed(
                timeline,
                isEmpty: text.trim().isEmpty || isCommand(text),
              );
            },
          ),
        ),
      ),
    );
    return MentionPicker(
      session: _session,
      channelId: channel?.id ?? '',
      controller: _text,
      child: field,
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({
    super.key,
    required this.suggestion,
    required this.isChosen,
    required this.onTap,
    required this.isPhone,
  });

  final Suggestion suggestion;
  final bool isChosen;
  final VoidCallback onTap;

  /// Puts what it does below it, large enough for a finger.
  final bool isPhone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = isChosen ? palette.onAccent : palette.text;
    final what = Text(
      suggestion.shown,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: ink),
    );
    final about = Text(
      suggestion.about,
      maxLines: isPhone ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 15, color: ink),
    );
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: isChosen,
        // Says what Enter does while the keyboard stays in the line.
        liveRegion: isChosen,
        child: Material(
          color: isChosen ? palette.accent : Colors.transparent,
          child: InkWell(
            canRequestFocus: false,
            onTap: onTap,
            child: Padding(
              padding: isPhone
                  ? const EdgeInsets.symmetric(horizontal: 14, vertical: 6)
                  : const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: isPhone
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [what, about],
                    )
                  : Row(
                      spacing: 16,
                      children: [
                        Expanded(flex: 2, child: what),
                        Expanded(flex: 3, child: about),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Everyone else in the call, with a bar for how loud each of them is for this person.
class CallMeters extends StatelessWidget {
  const CallMeters({
    super.key,
    required this.session,
    required this.volumes,
    required this.settings,
    required this.onPerson,
  });

  final Session session;
  final CallVolumes volumes;

  /// Changes when a volume does.
  final Listenable settings;

  /// Called with the name of someone who was pressed.
  final void Function(String name) onPerson;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.talking, settings]),
    builder: (context, _) {
      final palette = context.palette;
      final channel = session.callChannel;
      final note = TextStyle(fontSize: 14, color: palette.listMuted);
      if (channel == null) {
        return Text('Not in a call. Type /join to go to one.', style: note);
      }
      String nameOf(String id) =>
          session.nameOf(id, serverId: session.callServerId);
      final people = [
        for (final id in session.callersInCall.keys)
          if (id != session.account.id) id,
      ]..sort((a, b) => nameOf(a).compareTo(nameOf(b)));
      if (people.isEmpty) return Text('Nobody else is here yet.', style: note);
      return ListView(
        children: [
          for (final id in people)
            _Meter(
              name: nameOf(id),
              guest: session.guestSignOf(id),
              colour:
                  palette.roleOnList(session.colourRoleOf(id)?.color) ??
                  palette.listText,
              volume: volumes.of(id),
              isTalking: session.isTalkingIn(channel.id, id),
              closed: session.closedIn(channel.id, id),
              onTap: () => onPerson(nameOf(id)),
            ),
        ],
      );
    },
  );
}

class _Meter extends StatelessWidget {
  const _Meter({
    required this.name,
    required this.guest,
    required this.colour,
    required this.volume,
    required this.isTalking,
    required this.closed,
    required this.onTap,
  });

  final String name;

  /// Null for everyone who is no guest.
  final GuestSign? guest;
  final Color colour;
  final double volume;
  final bool isTalking;
  final Closed closed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final percent = '${(volume * 100).round()}%';
    final now = switch (closed) {
      Closed.everything => 'deafened',
      Closed.microphone => 'muted',
      Closed.nothing => isTalking ? 'talking' : null,
    };
    return Semantics(
      button: true,
      label: [name, ?guest?.inText, ?now, '$percent loud for you'].join(', '),
      hint: 'Change how loud',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: colour,
                        ),
                      ),
                    ),
                    Text(
                      [?now, percent].join(' '),
                      style: TextStyle(
                        fontSize: 14,
                        color: isTalking
                            ? palette.listAccent
                            : palette.listMuted,
                      ),
                    ),
                  ],
                ),
                if (guest case final guest?)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: GuestMark(guest, isOnList: true),
                  ),
                SizedBox(
                  height: 16,
                  child: CustomPaint(
                    painter: _Bar(
                      share: volume / CallVolumes.loudest,
                      isTalking: isTalking,
                      on: isTalking ? palette.listAccent : palette.listMuted,
                      off: palette.selection,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Blocks like those of a terminal, as many as someone is loud. They stand tall while that
/// person talks, and lie flat otherwise.
class _Bar extends CustomPainter {
  const _Bar({
    required this.share,
    required this.isTalking,
    required this.on,
    required this.off,
  });

  final double share;
  final bool isTalking;
  final Color on;
  final Color off;

  static const _cells = 20;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / _cells;
    final filled = (share * _cells).round();
    for (var at = 0; at < _cells; at++) {
      final isOn = at < filled;
      final height = isOn && isTalking ? size.height : size.height / 3;
      canvas.drawRect(
        Rect.fromLTWH(at * step, size.height - height, step - 2, height),
        Paint()..color = isOn ? on : off,
      );
    }
  }

  @override
  bool shouldRepaint(_Bar old) =>
      old.share != share ||
      old.isTalking != isTalking ||
      old.on != on ||
      old.off != off;
}
