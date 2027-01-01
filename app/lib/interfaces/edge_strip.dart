import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/call_bar.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../theme/sign_shapes.dart';
import 'edge_face.dart';
import 'interface_host.dart';
import 'scene_people.dart';
import 'scene_rooms.dart';
import 'shrinking_text.dart';

/// The edge bar of a phone: a strip at the right of every page, with the people in the call
/// and its buttons. The app keeps the signs of the call and all warnings beside it.
class EdgeStrip extends StatefulWidget {
  const EdgeStrip({super.key, required this.host});

  final InterfaceHost host;

  static const width = 60.0;

  @override
  State<EdgeStrip> createState() => _EdgeStripState();
}

class _EdgeStripState extends State<EdgeStrip> {
  final _places = Places();

  InterfaceHost get _host => widget.host;

  @override
  Widget build(BuildContext context) {
    final session = _host.session;
    return Material(
      color: context.palette.bar,
      child: SizedBox(
        width: EdgeStrip.width,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            session.talking,
            session.codeChecks,
            session.voice,
            session.calls.state,
            _host.recordings,
            _host.priority,
            _host.notifications.settings,
            _host.notifications.isLoaded,
          ]),
          builder: (context, _) => LayoutBuilder(builder: _keys),
        ),
      ),
    );
  }

  Widget _keys(BuildContext context, BoxConstraints box) {
    final palette = context.palette;
    final session = _host.session;
    final call = session.callChannel;
    final controls = call == null
        ? const <CallControl>[]
        : callControls(_host.call, session, call, hasShare: false);
    final unread = [
      for (final channel in session.server?.channels ?? const <Channel>[])
        if (channel.unread > 0 && !_host.isQuiet(channel)) channel,
    ];
    // Beside the keyboard there is only room for the buttons of the call.
    // Faces come before the ways to other pages.
    final hasNews = box.maxHeight > 52.0 * (controls.length + 3);
    final hasSearch = box.maxHeight > 52.0 * (controls.length + 5);
    return Column(
      children: [
        if (hasSearch)
          IconButton(
            tooltip: 'Search',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            color: palette.listText,
            onPressed: () => _host.openPage(InterfacePage.search),
            icon: const Icon(Icons.search),
          ),
        Expanded(child: call == null ? _rooms(context) : _people(call)),
        if (hasNews && unread.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _News(unread, onTap: () => _host.open(unread.first)),
          ),
        if (controls.isNotEmpty)
          // Never more than there is, so that none of them is cut off.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight),
            child: SingleChildScrollView(
              reverse: true,
              child: Column(
                children: [
                  for (final control in controls)
                    Padding(
                      // Nobody should hang up because of a thumb that slips.
                      padding: EdgeInsets.fromLTRB(
                        6,
                        control.isLeave ? 8 : 0,
                        6,
                        4,
                      ),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: CallButton(control, isIconOnly: true),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _people(Channel call) => LayoutBuilder(
    builder: (context, box) {
      final palette = context.palette;
      final all = [
        for (final one in sceneCallers(_host, call))
          if (!one.isMe) one,
      ];
      final each = EdgeFace.least + 12 + 18 * ReadingScope.room(context);
      final room = box.maxHeight ~/ each;
      final shown = _places.pick(
        all,
        all.length > room ? max(0, room - 1) : room,
      );
      final hidden = all.length - shown.length;
      final hidesWarning =
          all.where((one) => one.mustShow).length >
          shown.where((one) => one.mustShow).length;
      final count = Text(
        '+$hidden',
        semanticsLabel:
            'And $hidden more people'
            '${hidesWarning ? ', some with a warning' : ''}',
      );
      return Column(
        children: [
          for (final one in shown)
            SizedBox(
              key: ValueKey(one.id),
              height: each,
              child: CallerFigure(
                host: _host,
                caller: one,
                child: Column(
                  children: [
                    EdgeFace(one, height: EdgeFace.least),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: ShrinkingText(
                        one.name,
                        style: TextStyle(fontSize: 13, color: palette.listText),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (hidden > 0 && box.maxHeight >= 48)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(EdgeStrip.width, 48),
                padding: EdgeInsets.zero,
                foregroundColor: hidesWarning
                    ? palette.listDanger
                    : palette.listText,
              ),
              onPressed: _host.openCall,
              child: hidesWarning && SignShapes.hasSecondIn(context)
                  // Large text leaves no room for both.
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 2,
                        children: [
                          const Icon(Icons.warning_amber_rounded, size: 16),
                          count,
                        ],
                      ),
                    )
                  : count,
            ),
        ],
      );
    },
  );

  /// Out of a call, the voice channels with people in them. A press joins nothing.
  Widget _rooms(BuildContext context) {
    final palette = context.palette;
    final session = _host.session;
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        for (final room in session.voiceChannels)
          if (session.callers(room.id).isNotEmpty)
            Semantics(
              button: true,
              label: '${room.name}. ${countInWords(_host, room)}',
              excludeSemantics: true,
              onTap: () => _host.open(room),
              child: InkWell(
                onTap: () => _host.open(room),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 8,
                  ),
                  child: Column(
                    children: [
                      Badge(
                        label: Text('${session.callers(room.id).length}'),
                        backgroundColor: palette.listTalking,
                        textColor: palette.bar,
                        child: Icon(
                          Icons.volume_up_outlined,
                          color: palette.listText,
                        ),
                      ),
                      ShrinkingText(
                        room.name,
                        style: TextStyle(fontSize: 13, color: palette.listText),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

/// How many messages are new, and the way to the first channel with some.
class _News extends StatelessWidget {
  const _News(this.unread, {required this.onTap});

  final List<Channel> unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = unread.fold(0, (all, one) => all + one.unread);
    return Badge(
      label: Text('${min(count, 99)}${count > 99 ? '+' : ''}'),
      backgroundColor: palette.listTalking,
      textColor: palette.bar,
      child: IconButton(
        tooltip: '$count new. Open ${unread.first.name}',
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        color: palette.listText,
        onPressed: onTap,
        icon: const Icon(Icons.chat_bubble_outline),
      ),
    );
  }
}
