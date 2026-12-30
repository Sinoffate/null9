import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../files/file_settings.dart';
import '../../files/shared_picture.dart';
import '../../notifications/notification_settings.dart';
import '../../profiles/person_picture.dart';
import '../../recording/recording_parts.dart';
import '../../screens/call_bar.dart' show callControls;
import '../../screens/caller_menu.dart';
import '../../screens/channel_list.dart' show channelSections;
import '../../screens/message_tile.dart' show timeOf;
import '../../screens/more_below.dart';
import '../../screens/person_in_call.dart';
import '../../screens/watch_parts.dart';
import '../../state/timeline.dart';
import '../../streamer_mode/streamer_mode.dart';
import '../../theme/palette.dart';
import '../../theme/people_look.dart';
import '../interface_host.dart';
import '../party.dart';
import 'headline.dart';
import 'paper.dart';

/// The whole app as the front page of a newspaper. The newest message of the open channel
/// is the headline, and the other channels are the stories beside it.
///
/// It quotes people and never puts it in other words. Whatever is quoted has the name of its
/// author and the time.
class FrontPageView extends StatefulWidget {
  const FrontPageView({super.key, required this.host});

  final InterfaceHost host;

  @override
  State<FrontPageView> createState() => _FrontPageViewState();
}

const _dayEdition = 'front_page.day';

class _FrontPageViewState extends State<FrontPageView> {
  InterfaceHost get _host => widget.host;
  Paper get _paper => (_host.settings.choice<bool>(_dayEdition) ?? false)
      ? Paper.day
      : Paper.night;

  @override
  void initState() {
    super.initState();
    for (final font in [mastheadFont, headlineFont, labelFont]) {
      unawaited(font.load());
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: _paper.theme,
    // Gives the app's own parts the ink for their words too.
    child: Material(
      color: _paper.sheet,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _host.notifications.settings,
          _host.notifications.isLoaded,
        ]),
        builder: (_, _) => LayoutBuilder(builder: _layout),
      ),
    ),
  );

  Widget _layout(BuildContext context, BoxConstraints box) {
    final paper = _paper;
    final text = max(1.0, MediaQuery.textScalerOf(context).scale(1));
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
  const _Masthead({required this.host, required this.paper});

  final InterfaceHost host;
  final Paper paper;

  @override
  Widget build(BuildContext context) {
    final threads = host.session.server?.unreadThreads ?? 0;
    final other = paper == Paper.day ? Paper.night : Paper.day;
    Widget link(String text, VoidCallback onPressed, {String? spoken}) =>
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: paper.ink,
            minimumSize: const Size(44, 36),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            textStyle: labelText(15, paper.ink),
          ),
          onPressed: onPressed,
          child: Text(text, semanticsLabel: spoken),
        );
    void open(InterfacePage page) => host.openPage(page);
    return Column(
      children: [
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
        Divider(height: 1, thickness: 1, color: paper.ink),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            link('Search', () => open(InterfacePage.search)),
            link(
              threads > 0 ? 'Threads, $threads unread' : 'Threads',
              () => open(InterfacePage.threads),
            ),
            link('Streams', () => open(InterfacePage.streams)),
            link('People', () => open(InterfacePage.people)),
            link('Server settings', () => open(InterfacePage.serverSettings)),
            link(
              '${other.name} edition',
              () => host.settings.setChoice(
                _dayEdition,
                other == Paper.day ? true : null,
              ),
              spoken:
                  '${other.name} edition, with '
                  '${other == Paper.day ? 'dark letters on light' : 'light letters on dark'} paper',
            ),
          ],
        ),
      ],
    );
  }
}

/// The left column: the call with everyone in it, and the voice channels.
class _OnAir extends StatefulWidget {
  const _OnAir({required this.host, required this.paper});

  final InterfaceHost host;
  final Paper paper;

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
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final isInCall = host.session.callChannel != null;
        final text = max(1.0, MediaQuery.textScalerOf(context).scale(1));
        // The signs of the call have to show whole. Where they need most of the height,
        // the people move down with them, and the buttons stay in sight at the bottom.
        final isTight = isInCall && box.maxHeight < 420 + (text - 1) * 440;
        // How many people are listed at first, so that the rooms stay in view.
        final few = ((box.maxHeight / text - 375) / 62).floor().clamp(3, 6);
        // The same as in the normal view, with every sign and warning. It is light on dark
        // in both editions, as a box in a newspaper.
        final panel = Theme(
          data: Paper.night.theme,
          child: host.callBar(hasButtons: false),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!isTight) ...[
              _title(isInCall),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight * 0.55),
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
            if (isTight) ...[const SizedBox(height: 4), _controls(context)],
          ],
        );
      },
    ),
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

  Widget _controls(BuildContext context) => Padding(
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
                      disabledIconColor: one.isTaken ? paper.red : paper.faded,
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
    final names = [for (final id in callers.keys) session.nameOf(id)];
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
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: paper.faded)),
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
    for (final section in channelSections(server)) ...section.channels,
];

/// Whether the person wants to hear nothing of [channel]. So it is taken to be while their
/// choices are not known yet.
bool _isQuiet(InterfaceHost host, Channel channel) =>
    !host.notifications.isLoaded.value ||
    host.notifications.settings.value.levelFor(
          serverId: host.session.serverId ?? '',
          channelId: channel.id,
        ) ==
        NotifyLevel.nothing;

/// "Mako, 9:04", for whatever is quoted.
String _byline(BuildContext context, Message message) =>
    '${message.authorName}, ${timeOf(context, message.createdAt)}';

String _headline(BuildContext context, InterfaceHost host, Message message) {
  final headline = headlineOf(message, host.session.nameOf);
  final streamer = StreamerScope.maybeOf(context);
  return streamer?.hidesDetails ?? false
      ? streamer!.withoutInvites(headline)
      : headline;
}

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
        if (!_isQuiet(host, channel))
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
        ? pictureIn(messages)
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
      bool fits(double size) {
        painter
          ..text = TextSpan(text: text, style: headlineText(size, colour))
          ..layout(maxWidth: box.maxWidth);
        if (painter.height > maxHeight) return false;
        // No word is broken for the sake of size.
        painter
          ..text = TextSpan(
            text: longestWord,
            style: headlineText(size, colour),
          )
          ..layout();
        return painter.width <= box.maxWidth;
      }

      var size = max(_smallest, largest);
      while (size > _smallest && !fits(size)) {
        size -= 4;
      }
      size = max(size, _smallest);
      painter.dispose();
      final lines = max(1, maxHeight ~/ (scaler.scale(size) * 1.08));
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
  const _Stories({required this.host, required this.paper});

  final InterfaceHost host;
  final Paper paper;

  /// Loading the messages of each takes a request, so the rest are only named too.
  static const _most = 12;

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final channel in _inOrder(host))
        if (channel.kind == ChannelKind.text &&
            channel.id != host.textChannel?.id)
          channel,
    ];
    final told = [
      for (final isUnread in [true, false])
        for (final channel in others)
          if (!_isQuiet(host, channel) && (channel.unread > 0) == isUnread)
            channel,
    ];
    final stories = [...told.take(_most)];
    final rest = [
      for (final channel in others)
        if (!stories.contains(channel)) channel,
    ];
    return MoreBelow(
      background: paper.sheet,
      builder: (scroll) => ListView.builder(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 12),
        itemCount: stories.length + (rest.isEmpty ? 0 : rest.length + 1),
        itemBuilder: (context, n) {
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
      constraints: const BoxConstraints(minHeight: 40),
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
