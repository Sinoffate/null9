import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../call_activities/call_activities.dart';
import '../call_check/check_window.dart';
import '../api/models.dart';
import '../counters/counters_scope.dart';
import '../forms/channel_form.dart';
import '../forms/form_window.dart';
import '../screens/call_places.dart';
import '../message_body/message_controller.dart';
import '../screens/command_line.dart';
import '../screens/commands.dart';
import '../streamer_mode/streamer_mode.dart';
import '../screens/server_dialogs.dart';
import '../state/line_writer.dart';
import '../state/settings.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../theme/backdrop.dart';
import '../theme/reading.dart';
import 'app_interface.dart';
import 'title_trims.dart';
import 'interface_host.dart';
import 'scene_theme.dart';

final commandLineInterface = AppInterface(
  id: 'command_line',
  name: 'Command line',
  about: 'Everything by typing, as lines of text.',
  picture: (_) => const _Picture(),
  build: (_, host) => CommandLineView(host: host),
  phone: PhoneInterface(
    build: (_, host) => CommandLineView(host: host, isPhone: true),
    call: _linesOf,
    page: _linesOf,
    showsText: true,
  ),
  pages: _linesOf,
  trim: lineTrim,
  hasOwnColours: false,
  showsPages: true,
  leastSize: const Size(800, 600),
);

/// The person's own colours, in one font and without round corners. Made again only when
/// they change, because a new theme makes every button fade.
Palette _linesOf(Settings settings) {
  final Settings(:look, :showsRoleColours, :showsChannelLooks) = settings;
  final from = (look, showsRoleColours, showsChannelLooks);
  if (_lines case (final before, final palette)? when before == from) {
    return palette;
  }
  final palette = Palette.of(
    look.copyWith(corners: Corners.square, spacing: Spacing.compact),
    showsRoleColours: showsRoleColours,
    showsChannelLooks: showsChannelLooks,
    hasLines: true,
  );
  _lines = (from, palette);
  return palette;
}

((Look, bool, bool), Palette)? _lines;

/// Channels, messages and the call as lines of text, with a line that takes commands.
class CommandLineView extends StatefulWidget {
  const CommandLineView({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then the app shows the call below it, and the list of channels makes way for an open
  /// one.
  final bool isPhone;

  @override
  State<CommandLineView> createState() => _CommandLineViewState();
}

class _CommandLineViewState extends State<CommandLineView> {
  /// From this width on, the call has a column of its own.
  static const _threeColumns = 1180.0;

  /// From this width on, a second channel has room.
  static const _twoChannels = 1600.0;

  late final _writer = LineWriter(
    widget.host.session,
    isChannelShown: widget.host.isChannelOpen,
  );

  InterfaceHost get _host => widget.host;

  @override
  void didUpdateWidget(CommandLineView old) {
    super.didUpdateWidget(old);
    _writer.isChannelShown = _host.isChannelOpen;
  }

  @override
  void dispose() {
    _writer.dispose();
    super.dispose();
  }

  List<Command> _commands({required bool hasRoomBeside}) {
    final InterfaceHost(:beside, :call) = _host;
    void Function() opens(InterfacePage page) =>
        () => _host.openPage(page);
    return commandsFor(
      _host.session,
      _host.volumes,
      CommandPlaces(
        join: _host.join,
        open: _host.open,
        split: hasRoomBeside ? beside.show : null,
        besideName: hasRoomBeside ? beside.channel?.name : null,
        close: beside.close,
        mute: call.mute,
        deafen: call.deafen,
        camera: switch (call.camera) {
          final camera? => () => _host.pick(camera),
          null => null,
        },
        stopCamera: call.stopCamera,
        share: switch (call.share) {
          final share? => () => _host.pick(share),
          null => null,
        },
        stopSharing: call.stopSharing,
        cover: call.cover,
        uncover: call.uncover,
        check: () => unawaited(showSoundCheck(context, _host.session)),
        terminal: call.terminal,
        leave: call.leave,
        inviteGuest: (channel) => unawaited(
          showInviteDialog(context, _host.session, guestIn: channel),
        ),
        openCall: _host.openCall,
        time:
            _host.session.triesLater &&
                _host.isChannelOpen &&
                (_host.session.channel?.may('send_messages') ?? false)
            ? (typed) => unawaited(
                writeTime(context, typed, (words) {
                  _writer.text.write(words);
                  _writer.focus.requestFocus();
                }),
              )
            : null,
        search: opens(InterfacePage.search),
        threads: opens(InterfacePage.threads),
        streams: opens(InterfacePage.streams),
        events: opens(InterfacePage.events),
        games: opens(InterfacePage.games),
        people: opens(InterfacePage.people),
        decisions: switch ((_host.showDecisions, _host.textChannel)) {
          (final show?, final channel?) => () => show(channel),
          _ => null,
        },
        safeText: (text) => StreamerScope.safeText(context, text),
        counters: switch (_host.session.channel) {
          final channel?
              when _host.isChannelOpen &&
                  _host.session.hasCountersIn(channel.id) =>
            () => _host.showCounters(channel),
          _ => null,
        },
        soundboard: _host.toggleSoundboard,
        whiteboard: switch (whiteboardOf(_host.session)) {
          final board? => (
            whyNot: board.whyNot,
            open: () => board.start(context),
          ),
          null => null,
        },
        sleepTimer: _host.settings.triesLater
            ? CallPlaces.of(context).sleepTimer
            : null,
        teams: switch (splittingOf(_host.session)) {
          final activity? => (
            whyNot: activity.whyNot,
            open: () => activity.start(context),
          ),
          null => null,
        },
        settings: opens(InterfacePage.settings),
        normal: () => _host.settings.interface = null,
        fillIn: switch (_host.session.channel) {
          final channel? when _host.isChannelOpen => (form) => unawaited(
            _fillIn(channel, form),
          ),
          _ => null,
        },
      ),
    );
  }

  Future<void> _fillIn(Channel channel, FormTitle form) async {
    if (await fillInForm(context, _host.session, channel, form) && mounted) {
      _onSent();
    }
  }

  void _askVolume(String name) {
    final line = '/volume $name ';
    _writer.text.value = TextEditingValue(
      text: line,
      selection: TextSelection.collapsed(offset: line.length),
    );
    _writer.focus.requestFocus();
  }

  void _onSent() {
    // Either can stand in place of the channel.
    if (_host.session.thread != null && _host.threadBeside() == null) {
      _host.session.closeThread();
    }
    _host.closePage();
  }

  void _choose(Channel channel) => _host.session.canJoin(channel)
      ? unawaited(_host.join(channel))
      : _host.open(channel);

  @override
  Widget build(BuildContext context) => Theme(
    data: SceneTheme.themeIn(context, _linesOf(_host.settings)),
    // Those of the open channel are there already.
    child: CountersUpToDate(
      session: _host.session,
      channelId: switch (_host.session.callChannel) {
        final channel? when _host.session.hasCountersIn(channel.id) =>
          channel.id,
        _ => null,
      },
      child: LayoutBuilder(
        builder: (context, box) =>
            widget.isPhone ? _small(context, box) : _columns(context, box),
      ),
    ),
  );

  /// The channels or the open one, and the line below.
  Widget _small(BuildContext context, BoxConstraints box) {
    final palette = context.palette;
    // With a warning about the call there can be very little room. Then all of it scrolls.
    final least = ReadingScope.room(context, 220);
    final height = max(box.maxHeight, least);
    final view = Material(
      color: palette.main,
      child: Column(
        children: [
          Expanded(
            child: _host.isChannelOpen
                ? Backdrop(child: _host.middle(writer: _writer))
                : ColoredBox(
                    color: palette.list,
                    child: _host.channels(
                      onSelected: _choose,
                      hasRoomBeside: false,
                    ),
                  ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height * 0.75),
            child: CommandLine(
              session: _host.session,
              writer: _writer,
              commands: () => _commands(hasRoomBeside: false),
              onSent: _onSent,
              isPhone: true,
            ),
          ),
        ],
      ),
    );
    return SingleChildScrollView(
      reverse: true,
      physics: height > box.maxHeight
          ? null
          : const NeverScrollableScrollPhysics(),
      child: SizedBox(height: height, child: view),
    );
  }

  Widget _columns(BuildContext context, BoxConstraints box) {
    final palette = context.palette;
    final hasCallColumn = box.maxWidth >= _threeColumns;
    final hasRoomBeside = box.maxWidth >= _twoChannels;
    final beside = hasRoomBeside ? _host.beside.channel : null;
    final thread = _host.threadBeside();
    final edge = BoxDecoration(
      border: Border(left: BorderSide(color: palette.line)),
    );
    // Two warnings above can take half of a small window. What the panel says about the call
    // matters more than the list then.
    final share = box.maxHeight < 420 ? 0.92 : 0.75;
    final callBar = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: box.maxHeight * share),
      child: SingleChildScrollView(reverse: true, child: _host.callBar()),
    );
    final list = SizedBox(
      width: ReadingScope.listWidth(context),
      child: ColoredBox(
        color: palette.list,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _host.channels(
                onSelected: _choose,
                hasRoomBeside: hasRoomBeside,
              ),
            ),
            if (!hasCallColumn) callBar,
          ],
        ),
      ),
    );
    final call = SizedBox(
      width: 300,
      child: ColoredBox(
        color: palette.list,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: CallMeters(
                  session: _host.session,
                  volumes: _host.volumes,
                  settings: _host.settings,
                  onPerson: _askVolume,
                ),
              ),
            ),
            callBar,
          ],
        ),
      ),
    );
    // Between the columns, so that no list of commands takes room from the call.
    final main = Expanded(
      child: Column(
        children: [
          Expanded(
            child: Backdrop(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _host.middle(writer: _writer)),
                  if (beside != null)
                    Expanded(
                      child: DecoratedBox(
                        decoration: edge,
                        child: _host.channelPart(
                          beside,
                          onClose: _host.beside.close,
                        ),
                      ),
                    ),
                  if (thread != null)
                    Container(width: 340, decoration: edge, child: thread),
                ],
              ),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.75),
            child: CommandLine(
              session: _host.session,
              writer: _writer,
              commands: () => _commands(hasRoomBeside: hasRoomBeside),
              onSent: _onSent,
            ),
          ),
        ],
      ),
    );
    final isLeft = palette.look.side == ListSide.left;
    return Material(
      color: palette.main,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isLeft) list else if (hasCallColumn) call,
          main,
          if (!isLeft) list else if (hasCallColumn) call,
        ],
      ),
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget line(String text, Color colour) => Text(
      text,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontFamily: Palette.codeFont,
        fontSize: 13,
        color: colour,
      ),
    );
    return ColoredBox(
      color: palette.main,
      child: Padding(
        padding: const EdgeInsets.all(12),
        // Part of a drawing, so it does not grow with the text of the app.
        child: MediaQuery.withNoTextScaling(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              line('Tess  anyone on?', palette.muted),
              line('Mako  in the lounge', palette.muted),
              const Spacer(),
              line('> /join lounge', palette.warning),
            ],
          ),
        ),
      ),
    );
  }
}
