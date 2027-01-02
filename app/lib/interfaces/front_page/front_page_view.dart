import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../files/file_settings.dart';
import '../../files/shared_picture.dart';
import '../../guests/guest_mark.dart';
import '../../profiles/person_picture.dart';
import '../../quick_switcher/call_spots.dart';
import '../../recording/recording_parts.dart';
import '../../screens/call_bar.dart' show callControls;
import '../../screens/caller_menu.dart';
import '../../screens/channel_list.dart' show channelSections;
import '../../screens/message_tile.dart' show timeOf;
import '../../screens/more_below.dart';
import '../../screens/person_in_call.dart';
import '../../screens/trust_sign.dart' show soundBlocked;
import '../../screens/watch_parts.dart';
import '../../state/timeline.dart';
import '../../streamer_mode/streamer_mode.dart';
import '../../theme/palette.dart';
import '../../times/moment.dart';
import '../../theme/people_look.dart';
import '../../theme/reading.dart';
import '../../type_to_talk/reading_sign.dart';
import '../interface_host.dart';
import '../party.dart';
import '../scene_pages.dart';
import '../shrinking_text.dart';
import 'headline.dart';
import 'paper.dart';

/// The whole app as the front page of a newspaper. The newest message of the open channel
/// is the headline, and the other channels are the stories beside it.
///
/// It quotes people and never puts it in other words. Whatever is quoted has the name of its
/// author and the time.
class FrontPageView extends StatefulWidget {
  const FrontPageView({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Whether everything is in one column, and channels open over it.
  final bool isPhone;

  @override
  State<FrontPageView> createState() => _FrontPageViewState();
}

class _FrontPageViewState extends State<FrontPageView> {
  InterfaceHost get _host => widget.host;
  Paper get _paper => Paper.of(_host.settings);

  @override
  void initState() {
    super.initState();
    for (final font in [mastheadFont, headlineFont, labelFont]) {
      unawaited(font.load());
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: _paper.themeIn(context),
    // Gives the app's own parts the ink for their words too.
    child: Material(
      color: _paper.sheet,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _host.notifications.settings,
          _host.notifications.isLoaded,
        ]),
        builder: (_, _) =>
            LayoutBuilder(builder: widget.isPhone ? _phone : _layout),
      ),
    ),
  );

  Widget _phone(BuildContext context, BoxConstraints box) {
    final paper = _paper;
    final told = _told(_host, _inOrder(_host));
    // What is new is the news. Otherwise it is the channel that was open last.
    final last = _host.textChannel;
    final lead = told.firstOrNull;
    final first = lead != null && lead.unread > 0
        ? lead
        : told.where((one) => one.id == last?.id).firstOrNull ?? lead;
    final text = max(1.0, ReadingScope.room(context));
    final isWide = box.maxWidth >= 600;
    final isSideways = isWide && box.maxHeight < 480;
    final masthead = _Masthead(
      host: _host,
      paper: paper,
      isPhone: true,
      // Where there is little height, it goes first, so that the headline is in view.
      hasName: !isSideways && box.maxHeight >= 400 * text,
    );
    final onAir = _OnAir(
      host: _host,
      paper: paper,
      isPhone: true,
      hasRow: !isWide || isSideways,
    );
    final headline = [
      if (first != null)
        _PhoneLead(
          key: ValueKey(first.id),
          host: _host,
          channel: first,
          paper: paper,
        ),
    ];
    // Both the people and the headline are in view.
    if (isSideways) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: MoreBelow(
              background: paper.sheet,
              builder: (scroll) => ListView(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [masthead, onAir],
              ),
            ),
          ),
          VerticalDivider(width: 1, thickness: 1, color: paper.ink),
          Expanded(
            child: _Stories(
              host: _host,
              paper: paper,
              lead: first,
              top: headline,
            ),
          ),
        ],
      );
    }
    return Center(
      child: SizedBox(
        width: 640 * text,
        child: _Stories(
          host: _host,
          paper: paper,
          lead: first,
          top: [
            masthead,
            Divider(height: 4, thickness: 4, color: paper.ink),
            onAir,
            Divider(height: 1, thickness: 1, color: paper.ink),
            ...headline,
          ],
        ),
      ),
    );
  }

  Widget _layout(BuildContext context, BoxConstraints box) {
    final paper = _paper;
    final text = max(1.0, ReadingScope.room(context));
    // Lines longer than this are hard to read.
    final width = min<double>(box.maxWidth, 1900), height = box.maxHeight;
    // Warnings above can take half of a small window.
    final isShort = height < 520 * (1 + (text - 1) / 2);
    final side = min<double>(width * 0.29, 320 * text);
    final rule = VerticalDivider(width: 1, thickness: 1, color: paper.ink);
    return Center(
      child: SizedBox(
        width: width,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: width < 1200 ? 16 : 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!isShort) _Masthead(host: _host, paper: paper),
              Divider(height: 4, thickness: 4, color: paper.ink),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: side,
                      child: _OnAir(host: _host, paper: paper),
                    ),
                    rule,
                    Expanded(
                      child: _Lead(
                        host: _host,
                        paper: paper,
                        roomForHeadline: height - 330 * text,
                      ),
                    ),
                    rule,
                    SizedBox(
                      width: side,
                      child: _Stories(host: _host, paper: paper),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The name of the paper, which is that of the server, and the ways to its other pages.
class _Masthead extends StatelessWidget {
  const _Masthead({
    required this.host,
    required this.paper,
    this.isPhone = false,
    this.hasName = true,
  });

  final InterfaceHost host;
  final Paper paper;
  final bool isPhone;
  final bool hasName;

  @override
  Widget build(BuildContext context) {
    final threads = host.session.server?.unreadThreads ?? 0;
    final other = paper == Paper.day ? Paper.night : Paper.day;
    Widget link(String text, VoidCallback onPressed, {String? spoken}) =>
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: paper.ink,
            minimumSize: Size(44, isPhone ? 48 : 36),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            textStyle: labelText(15, paper.ink),
          ),
          onPressed: onPressed,
          child: Text(text, semanticsLabel: spoken),
        );
    void open(InterfacePage page) => host.openPage(page);
    final hasEdition = host.settings.followedHalf == null;
    final edition = link(
      '${other.name} edition',
      () => other.choose(host.settings),
      spoken:
          '${other.name} edition, with '
          '${other == Paper.day ? 'dark letters on light' : 'light letters on dark'} paper',
    );
    return Column(
      children: [
        if (hasName)
          SizedBox(
            width: double.infinity,
            height: 64,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Semantics(
                header: true,
                child: Text(
                  'The ${host.session.server?.name ?? ''} ${paper.name}',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontFamily: mastheadFont.family,
                    fontFamilyFallback: const [Palette.textFont],
                    fontWeight: FontWeight.w700,
                    fontSize: 56,
                    height: 1.1,
                    color: paper.ink,
                  ),
                ),
              ),
            ),
          ),
        if (hasName) Divider(height: 1, thickness: 1, color: paper.ink),
        if (isPhone)
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                ScenePages(
                  host: host,
                  colour: paper.ink,
                  style: labelText(15, paper.ink),
                ),
                if (hasEdition) edition,
              ],
            ),
          )
        else
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              link('Search', () => open(InterfacePage.search)),
              link(
                threads > 0 ? 'Threads, $threads unread' : 'Threads',
                () => open(InterfacePage.threads),
              ),
              link('Streams', () => open(InterfacePage.streams)),
              if (host.session.hasEventsPage)
                link('Events', () => open(InterfacePage.events)),
              if (host.session.gamesPage case final title?)
                link(title, () => open(InterfacePage.games)),
              if (host.session.seerrAddress != null)
                link('Requests on Plex', () => open(InterfacePage.requests)),
              link('People', () => open(InterfacePage.people)),
              link('Server settings', () => open(InterfacePage.serverSettings)),
              if (hasEdition) edition,
            ],
          ),
      ],
    );
  }
}

/// The left column: the call with everyone in it, and the voice channels.
class _OnAir extends StatefulWidget {
  const _OnAir({
    required this.host,
    required this.paper,
    this.isPhone = false,
    this.hasRow = false,
  });

  final InterfaceHost host;
  final Paper paper;

  /// Whether the people are side by side in a row that slides, to save height.
  final bool hasRow;

  /// Whether the app shows the panel of the call and its buttons itself, and all of this
  /// scrolls with the page.
  final bool isPhone;

  @override
  State<_OnAir> createState() => _OnAirState();
}

class _OnAirState extends State<_OnAir> {
  InterfaceHost get host => widget.host;
  Paper get paper => widget.paper;

  /// Whether everyone of a crowd is listed.
  bool _showsAll = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: partyNews(host),
    builder: (context, _) => widget.isPhone
        ? _onPhone(context)
        : LayoutBuilder(
            builder: (context, box) {
              final isInCall = host.session.callChannel != null;
              final text = max(1.0, ReadingScope.room(context));
              // The signs of the call have to show whole. Where they need most of the height,
              // the people move down with them, and the buttons stay in sight at the bottom.
              final isTight =
                  isInCall && box.maxHeight < 420 + (text - 1) * 440;
              // How many people are listed at first, so that the rooms stay in view.
              final few = ((box.maxHeight / text - 375) / 62).floor().clamp(
                3,
                6,
              );
              // The same as in the normal view, with every sign and warning. It is light on dark
              // in both editions, as a box in a newspaper.
              final panel = Theme(
                data: Paper.night.themeIn(context),
                child: host.callBar(hasButtons: false),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!isTight) ...[
                    _title(isInCall),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: box.maxHeight * 0.55,
                      ),
                      child: SingleChildScrollView(child: panel),
                    ),
                    if (isInCall) _controls(context),
                  ],
                  Expanded(
                    child: MoreBelow(
                      background: paper.sheet,
                      builder: (scroll) => ListView(
                        controller: scroll,
                        padding: const EdgeInsets.only(bottom: 12),
                        children: [
                          if (isTight) panel,
                          Padding(
                            padding: const EdgeInsets.fromLTRB(0, 8, 14, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ..._callers(context, few),
                                ..._rooms(context),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (isTight) ...[
                    const SizedBox(height: 4),
                    _controls(context),
                  ],
                ],
              );
            },
          ),
  );

  Widget _onPhone(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _title(host.session.callChannel != null),
      if (widget.hasRow) ..._row(context) else ..._callers(context, 4),
      ..._rooms(context),
    ],
  );

  Widget _title(bool isInCall) => ColoredBox(
    color: isInCall ? Paper.stamp : paper.ink,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Text(
        isInCall ? 'On the air' : 'Off the air',
        semanticsLabel: isInCall
            ? 'You are in a call'
            : 'You are not in a call',
        style: labelText(20, isInCall ? Paper.onStamp : paper.sheet),
      ),
    ),
  );

  /// Everyone in the call side by side, and below them whatever needs words.
  List<Widget> _row(BuildContext context) {
    final party = partyOf(host);
    if (party.isEmpty) return const [];
    final others = [
      for (final facts in party)
        if (!facts.person.isMe) facts,
    ];
    final told = [
      for (final facts in others)
        if (facts.needsWords) facts,
    ];
    // Problems first. The rest keep their places, but in a crowd whoever talks comes into
    // view.
    final isCrowd = others.length > 4;
    final inOrder = {
      ...told,
      if (isCrowd) ...others.where((one) => one.isTalking),
      ...others,
      ...party,
    };
    return [
      LayoutBuilder(
        builder: (context, box) {
          var width = 76.0 * ReadingScope.room(context).clamp(1, 1.5);
          if (width * inOrder.length > box.maxWidth) {
            // Half of a person at the edge shows that there are more.
            width = box.maxWidth / ((box.maxWidth / width - 0.5).floor() + 0.5);
          }
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final facts in inOrder) _face(context, facts, width),
              ],
            ),
          );
        },
      ),
      for (final facts in told)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...facts.words(context),
              WatchButton(
                session: facts.session,
                channelId: facts.channel.id,
                userId: facts.person.userId,
              ),
            ],
          ),
        ),
    ];
  }

  Widget _face(BuildContext context, PersonInCall facts, double width) {
    final person = facts.person;
    final signs = [
      if (facts.guest != null)
        Icon(guestIcon, size: 18, color: guestColour(context.palette)),
      if (facts.isBlocked)
        Icon(Icons.warning_amber_rounded, size: 18, color: paper.red),
      if (facts.isRecording) Icon(recordingIcon, size: 18, color: paper.red),
      ...facts.signs(context),
      if (facts.isPriority) Icon(Icons.star_border, size: 18, color: paper.ink),
      if (person.isPlayingSound && person.volume > 0)
        Icon(
          person.isReadingOut ? readsOutIcon : Icons.music_note,
          size: 18,
          color: paper.ink,
        ),
    ];
    final face = Semantics(
      container: true,
      button: !person.isMe,
      label: [
        facts.nameInWords,
        if (facts.isRecording) 'Recording',
        if (facts.isBlocked) soundBlocked,
        if (facts.about.isNotEmpty) facts.about,
        if (facts.isPriority) 'Priority speaker',
        if (person.isReadingOut && person.volume > 0) 'Reads out',
      ].join('. '),
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        child: Column(
          spacing: 5,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: facts.isTalking ? Paper.stamp : paper.ink,
                      width: facts.isTalking ? 4 : 2,
                    ),
                  ),
                  padding: EdgeInsets.all(facts.isTalking ? 0 : 2),
                  child: PersonPicture(
                    id: person.userId,
                    name: person.name,
                    size: 48,
                  ),
                ),
                if (facts.isTalking)
                  const Positioned(
                    top: -6,
                    right: -8,
                    child: CircleAvatar(
                      radius: 12,
                      backgroundColor: Paper.stamp,
                      child: Icon(
                        Icons.graphic_eq,
                        size: 16,
                        color: Paper.onStamp,
                      ),
                    ),
                  ),
                if (signs.isNotEmpty)
                  Positioned(
                    bottom: -4,
                    right: -8,
                    child: ColoredBox(
                      color: paper.sheet,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: signs,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: ShrinkingText(
                person.isMe ? 'You' : facts.name,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: paper.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (person.isMe) return face;
    return CallerMenu(
      key: ValueKey(person.id),
      session: facts.session,
      userId: person.userId,
      channel: facts.channel,
      volumes: host.volumes,
      before: facts.deviceEntries(context),
      opensOnTap: true,
      child: face,
    );
  }

  /// Everyone in the call. In a crowd, those who talk and those with a warning come first,
  /// and the others are behind a button. A few people keep their places.
  List<Widget> _callers(BuildContext context, int few) {
    final party = partyOf(host);
    if (party.length <= few + 1) {
      return [for (final facts in party) _person(context, facts)];
    }
    final first = {
      ...party.where((one) => one.isTalking).take(few),
      ...party.where((one) => one.isRecording || one.isBlocked),
    };
    final count = max(few, first.length);
    final rest = party.length - count;
    final inOrder = {...first, ...party};
    return [
      for (final facts in _showsAll ? inOrder : inOrder.take(count))
        _person(context, facts),
      if (rest > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: paper.ink,
              minimumSize: const Size(44, 40),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              textStyle: labelText(16, paper.ink),
            ),
            onPressed: () => setState(() => _showsAll = !_showsAll),
            child: Text(_showsAll ? 'Show fewer' : 'and $rest more'),
          ),
        ),
    ];
  }

  Widget _controls(BuildContext context) => CallSpot(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 14, 4),
      child: LayoutBuilder(
        builder: (context, box) => Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final one in callControls(
              host.call,
              host.session,
              host.session.callChannel!,
            ))
              SizedBox(
                width: (box.maxWidth - 6) / 2 - 0.1,
                child: Tooltip(
                  message: one.label ?? one.text,
                  excludeFromSemantics: true,
                  child: Semantics(
                    button: true,
                    enabled: one.onTap != null,
                    label: one.label ?? one.text,
                    excludeSemantics: true,
                    onTap: one.onTap,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: one.isOn ? paper.sheet : paper.ink,
                        disabledForegroundColor: one.isTaken
                            ? paper.red
                            : paper.faded,
                        disabledBackgroundColor: Colors.transparent,
                        iconColor: one.isOn ? paper.sheet : paper.ink,
                        disabledIconColor: one.isTaken
                            ? paper.red
                            : paper.faded,
                        backgroundColor: one.isOn ? paper.ink : null,
                        side: BorderSide(
                          width: 2,
                          color: one.isTaken
                              ? paper.red
                              : one.onTap == null
                              ? paper.faded
                              : paper.ink,
                        ),
                        shape: const RoundedRectangleBorder(),
                        minimumSize: const Size(0, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        textStyle: labelText(16, paper.ink),
                      ),
                      onPressed: one.onTap,
                      icon: Icon(one.icon, size: 18),
                      label: Text(
                        one.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _person(BuildContext context, PersonInCall facts) {
    final person = facts.person;
    Widget place(Widget? menu) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        spacing: 10,
        children: [
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: paper.ink, width: 2),
            ),
            padding: const EdgeInsets.all(2),
            child: PersonPicture(
              id: person.userId,
              name: person.name,
              size: 44,
              opensProfile: true,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...facts.words(context),
                WatchButton(
                  session: facts.session,
                  channelId: facts.channel.id,
                  userId: person.userId,
                ),
              ],
            ),
          ),
          if (facts.isTalking)
            // "Talking" stands beside it in words.
            const ExcludeSemantics(
              child: CircleAvatar(
                radius: 15,
                backgroundColor: Paper.stamp,
                child: Icon(Icons.graphic_eq, size: 18, color: Paper.onStamp),
              ),
            ),
          ?menu,
        ],
      ),
    );
    if (person.isMe) return place(null);
    return CallerMenu.withButton(
      key: ValueKey(person.id),
      session: facts.session,
      userId: person.userId,
      channel: facts.channel,
      volumes: host.volumes,
      before: facts.deviceEntries(context),
      builder: place,
    );
  }

  List<Widget> _rooms(BuildContext context) {
    final session = host.session;
    final rooms = _inOrder(host)
        .where((channel) => channel.kind == ChannelKind.voice);
    if (rooms.isEmpty) return const [];
    if (widget.isPhone) {
      // Side by side, so that the headline stays in view.
      return [
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                for (final channel in rooms)
                  _room(context, channel, session.callers(channel.id)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
      ];
    }
    return [
      const SizedBox(height: 10),
      Divider(height: 1, thickness: 1, color: paper.ink),
      const SizedBox(height: 2),
      Divider(height: 1, thickness: 1, color: paper.ink),
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Semantics(
          header: true,
          child: Text('Rooms', style: labelText(18, paper.ink)),
        ),
      ),
      for (final channel in rooms)
        _room(context, channel, session.callers(channel.id)),
    ];
  }

  Widget _room(
    BuildContext context,
    Channel channel,
    Map<String, Caller> callers,
  ) {
    final session = host.session;
    final isHere = channel.id == session.callChannel?.id;
    final names = [for (final id in callers.keys) session.nameInWords(id)];
    final isRecorded =
        callers.values.any((caller) => caller.isRecording) ||
        isHere && host.recordings.isRecorded;
    final who = session.isJoining(channel)
        ? 'You are joining.'
        : isHere
        ? 'You are here.'
        : names.isEmpty
        ? 'Vacant.'
        : '${namesInWords([...names.take(3), if (names.length > 3) '${names.length - 3} more'])}. Walk in.';
    return InkWell(
      onTap: () => unawaited(host.enter(channel)),
      child: Container(
        constraints: widget.isPhone
            ? BoxConstraints(
                minHeight: 48,
                minWidth: 120,
                maxWidth: min(
                  MediaQuery.widthOf(context) - 60,
                  200 * max(1.0, ReadingScope.room(context)),
                ),
              )
            : const BoxConstraints(minHeight: 44),
        padding: widget.isPhone
            ? const EdgeInsets.symmetric(vertical: 8, horizontal: 10)
            : const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        decoration: BoxDecoration(
          border: widget.isPhone
              ? Border.all(
                  color: isHere ? Paper.stamp : paper.faded,
                  width: isHere ? 2 : 1,
                )
              : Border(top: BorderSide(color: paper.faded)),
        ),
        child: MergeSemantics(
          child: Semantics(
            button: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  channel.name,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: paper.ink,
                  ),
                ),
                Text(who, style: TextStyle(fontSize: 14, color: paper.faded)),
                if (isRecorded)
                  Row(
                    spacing: 6,
                    children: [
                      Icon(recordingIcon, size: 15, color: paper.red),
                      Flexible(
                        child: Text(
                          'Being recorded',
                          style: TextStyle(fontSize: 14, color: paper.red),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every channel in the order of the normal list.
List<Channel> _inOrder(InterfaceHost host) => [
  if (host.session.server case final server?)
    for (final section in channelSections(host.session, server))
      ...section.channels,
];

/// Those of [channels] that may be quoted, with unread messages first.
List<Channel> _told(InterfaceHost host, List<Channel> channels) => [
  for (final isUnread in [true, false])
    for (final channel in channels)
      if (channel.kind == ChannelKind.text &&
          !host.isQuiet(channel) &&
          (channel.unread > 0) == isUnread)
        channel,
];

/// "Mako, 9:04", for whatever is quoted.
String _byline(BuildContext context, Message message) =>
    '${message.authorName}, ${timeOf(context, message.createdAt)}';

String _headline(BuildContext context, InterfaceHost host, Message message) =>
    StreamerScope.safeText(
      context,
      headlineOf(
        message,
        host.session.nameOf,
        hasSpoilers: host.session.triesLater,
        timeInWords: host.session.triesLater
            ? (moment) => shortMoment(
                moment,
                now: DateTime.now(),
                has24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
              )
            : null,
      ),
    );

/// The middle: the newest message in large letters, and below it the channel as it is
/// everywhere in the app. Only that marks messages as read.
class _Lead extends StatelessWidget {
  const _Lead({
    required this.host,
    required this.paper,
    required this.roomForHeadline,
  });

  final InterfaceHost host;
  final Paper paper;

  /// The height above the messages that is left for the headline and the picture.
  final double roomForHeadline;

  @override
  Widget build(BuildContext context) {
    final channel = host.textChannel;
    if (channel == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'There is no text channel here that you can see.',
            textAlign: TextAlign.center,
            style: headlineText(26, paper.ink),
          ),
        ),
      );
    }
    final timeline = host.session.timelineOf(channel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!host.isQuiet(channel))
          ListenableBuilder(
            listenable: timeline,
            builder: (context, _) => _top(context, timeline),
          ),
        Expanded(child: host.channelPart(channel)),
      ],
    );
  }

  Widget _top(BuildContext context, Timeline timeline) {
    // While someone reads old messages, those are not the news.
    final messages = timeline.hasNewer ? const <Message>[] : timeline.messages;
    final newest = newestIn(messages);
    if (newest == null || roomForHeadline < 70) return const SizedBox.shrink();
    final headline = _headline(context, host, newest);
    final picture = FileSettings.loadsPictures(context)
        ? pictureIn(messages, hasSpoilers: host.session.triesLater)
        : null;
    // Whole, and with at least three messages below it. One of those can be the picture
    // itself, in colour and as large.
    final isBelow =
        picture != null && messages.reversed.take(3).contains(picture.message);
    final pictureHeight = min<double>(
      360,
      roomForHeadline - 310 - (isBelow ? 240 : 0),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          LayoutBuilder(
            builder: (context, box) => _FittedHeadline(
              headline,
              // A screen reader gets to the message itself below.
              largest: min(76, roomForHeadline / 2.4),
              maxHeight: min(roomForHeadline * 0.6, 190),
              colour: paper.ink,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(
              border: Border.symmetric(
                horizontal: BorderSide(color: paper.ink),
              ),
            ),
            child: Text(
              _byline(context, newest),
              style: TextStyle(fontSize: 15, color: paper.ink),
            ),
          ),
          if (picture != null && pictureHeight > 150)
            _FrontPicture(
              key: ValueKey(picture.file.id),
              host: host,
              file: picture.file,
              height: pictureHeight,
              caption: _byline(context, picture.message),
              paper: paper,
            ),
        ],
      ),
    );
  }
}

/// The headline of a phone. A press opens its channel.
class _PhoneLead extends StatelessWidget {
  const _PhoneLead({
    super.key,
    required this.host,
    required this.channel,
    required this.paper,
  });

  final InterfaceHost host;
  final Channel channel;
  final Paper paper;

  @override
  Widget build(BuildContext context) {
    final timeline = host.session.timelineOf(channel);
    return InkWell(
      onTap: () => host.open(channel),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: MergeSemantics(
          child: Semantics(
            button: true,
            child: ListenableBuilder(
              listenable: timeline,
              builder: (context, _) => _parts(context, timeline),
            ),
          ),
        ),
      ),
    );
  }

  Widget _parts(BuildContext context, Timeline timeline) {
    // While someone reads old messages, those are not the news.
    final messages = timeline.hasNewer ? const <Message>[] : timeline.messages;
    final newest = newestIn(messages);
    final picture = newest != null && FileSettings.loadsPictures(context)
        ? pictureIn(messages, hasSpoilers: host.session.triesLater)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        _Kicker(channel: channel, paper: paper),
        if (newest != null) ...[
          _FittedHeadline(
            _headline(context, host, newest),
            largest: 44,
            maxHeight: 180 * max(1.0, ReadingScope.room(context)),
            colour: paper.ink,
          ),
          Text(
            _byline(context, newest),
            style: TextStyle(fontSize: 15, color: paper.ink),
          ),
          if (picture != null)
            _FrontPicture(
              key: ValueKey(picture.file.id),
              host: host,
              file: picture.file,
              height: 200,
              caption: _byline(context, picture.message),
              paper: paper,
            ),
        ] else if (timeline.isLoaded && !timeline.hasNewer)
          Text(
            'No messages yet.',
            style: TextStyle(fontSize: 15, color: paper.faded),
          ),
        Divider(height: 8, thickness: 1, color: paper.ink),
      ],
    );
  }
}

/// As large as fits. Cut only if even small letters take too much room.
class _FittedHeadline extends StatelessWidget {
  const _FittedHeadline(
    this.text, {
    required this.largest,
    required this.maxHeight,
    required this.colour,
  });

  final String text;
  final double largest;
  final double maxHeight;
  final Color colour;

  static const _smallest = 24.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: scaler,
      );
      final longestWord = text
          .split(' ')
          .reduce((a, b) => a.length >= b.length ? a : b);
      TextStyle style(double size) =>
          ReadingScope.spaced(context, headlineText(size, colour));
      bool fits(double size) {
        painter
          ..text = TextSpan(text: text, style: style(size))
          ..layout(maxWidth: box.maxWidth);
        if (painter.height > maxHeight) return false;
        // No word is broken for the sake of size.
        painter
          ..text = TextSpan(text: longestWord, style: style(size))
          ..layout();
        return painter.width <= box.maxWidth;
      }

      var size = max(_smallest, largest);
      while (size > _smallest && !fits(size)) {
        size -= 4;
      }
      size = max(size, _smallest);
      painter.dispose();
      final lines = max(
        1,
        maxHeight ~/ (scaler.scale(size) * style(size).height!),
      );
      return Semantics(
        header: true,
        child: Text(
          text,
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
          style: headlineText(size, colour),
        ),
      );
    },
  );
}

/// The newest picture of the channel, with who sent it. Nothing if it can't be shown,
/// because the message below says why.
class _FrontPicture extends StatelessWidget {
  const _FrontPicture({
    super.key,
    required this.host,
    required this.file,
    required this.height,
    required this.caption,
    required this.paper,
  });

  final InterfaceHost host;
  final SharedFile file;
  final double height;
  final String caption;
  final Paper paper;

  @override
  Widget build(BuildContext context) => Image(
    image: SharedPicture(
      host.session.api,
      file.id,
      maxSide: (900 * MediaQuery.devicePixelRatioOf(context)).round(),
    ),
    excludeFromSemantics: true,
    fit: BoxFit.contain,
    alignment: Alignment.centerLeft,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
    frameBuilder: (context, image, frame, _) => frame == null
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              SizedBox(
                height: height,
                child: BlackAndWhite(child: image),
              ),
              Text(
                'Picture: $caption',
                style: TextStyle(fontSize: 14, color: paper.faded),
              ),
            ],
          ),
  );
}

/// The right column: the other text channels, those with unread messages first. Channels
/// that the person wants to hear nothing of are only named.
class _Stories extends StatelessWidget {
  const _Stories({
    required this.host,
    required this.paper,
    this.lead,
    this.top,
  });

  final InterfaceHost host;
  final Paper paper;

  /// On a phone, the channel of the headline.
  final Channel? lead;

  /// On a phone, what scrolls with the stories, above them.
  final List<Widget>? top;

  /// Loading the messages of each takes a request, so the rest are only named too.
  static const _most = 12;

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final channel in _inOrder(host))
        if (channel.kind == ChannelKind.text &&
            channel.id != (this.top == null ? host.textChannel : lead)?.id)
          channel,
    ];
    final top = this.top ?? const <Widget>[];
    final stories = [..._told(host, others).take(_most)];
    final rest = [
      for (final channel in others)
        if (!stories.contains(channel)) channel,
    ];
    return MoreBelow(
      background: paper.sheet,
      builder: (scroll) => ListView.builder(
        controller: scroll,
        padding: this.top == null
            ? const EdgeInsets.fromLTRB(16, 4, 4, 12)
            : const EdgeInsets.fromLTRB(16, 4, 16, 12),
        itemCount:
            top.length + stories.length + (rest.isEmpty ? 0 : rest.length + 1),
        itemBuilder: (context, place) {
          if (place < top.length) return top[place];
          final n = place - top.length;
          if (n < stories.length) {
            return _Story(
              key: ValueKey(stories[n].id),
              host: host,
              channel: stories[n],
              paper: paper,
            );
          }
          if (n == stories.length) {
            return Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Semantics(
                header: true,
                child: Text('More channels', style: labelText(18, paper.ink)),
              ),
            );
          }
          return _named(rest[n - stories.length - 1]);
        },
      ),
    );
  }

  Widget _named(Channel channel) => InkWell(
    key: ValueKey(channel.id),
    onTap: () => host.open(channel),
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: top == null ? 40 : 48),
      child: Align(
        alignment: Alignment.centerLeft,
        child: _Kicker(channel: channel, paper: paper),
      ),
    ),
  );
}

/// The name of a channel, and how much is new there.
class _Kicker extends StatelessWidget {
  const _Kicker({required this.channel, required this.paper});

  final Channel channel;
  final Paper paper;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (channel.unread > 0)
        ColoredBox(
          color: Paper.stamp,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            child: Text(
              [
                '${channel.unread} new',
                if (channel.mentions > 0) '${channel.mentions} for you',
              ].join(', '),
              style: labelText(14, Paper.onStamp),
            ),
          ),
        ),
      Text(
        channel.name,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.bold,
          color: paper.ink,
        ),
      ),
    ],
  );
}

class _Story extends StatelessWidget {
  const _Story({
    super.key,
    required this.host,
    required this.channel,
    required this.paper,
  });

  final InterfaceHost host;
  final Channel channel;
  final Paper paper;

  @override
  Widget build(BuildContext context) {
    final timeline = host.session.timelineOf(channel);
    return InkWell(
      onTap: () => host.open(channel),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: paper.faded)),
        ),
        child: MergeSemantics(
          child: Semantics(
            button: true,
            child: ListenableBuilder(
              listenable: timeline,
              builder: (context, _) {
                final newest = newestIn(timeline.messages);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    _Kicker(channel: channel, paper: paper),
                    if (newest != null) ...[
                      Text(
                        _headline(context, host, newest),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: headlineText(21, paper.ink),
                      ),
                      Text(
                        _byline(context, newest),
                        style: TextStyle(fontSize: 14, color: paper.faded),
                      ),
                    ] else if (timeline.isLoaded)
                      Text(
                        'No messages yet.',
                        style: TextStyle(fontSize: 14, color: paper.faded),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
