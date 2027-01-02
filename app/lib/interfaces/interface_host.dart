import 'package:flutter/widgets.dart';

import '../api/models.dart';
import '../notifications/notification_settings.dart';
import '../recording/recordings.dart';
import '../screens/beside.dart';
import '../screens/call_bar.dart';
import '../state/call_volumes.dart';
import '../state/line_writer.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../whispers/whispers.dart';

/// A page that looks the same in every interface.
enum InterfacePage {
  search,
  threads,
  streams,
  events,
  games,
  requests,
  settings,
  serverSettings,
  people,
}

/// A message or warning of the app. It has no height while it has nothing to say.
typedef HostNotice = ({
  Widget child,

  /// Whether it has a button that closes it.
  bool canClose,

  /// Changes when it has something else to say. Only for one that can't be closed.
  Object? news,
});

/// What the app gives to an interface.
///
/// It is made again when [session] or [settings] change. Listen to the state of the call, and
/// to [Session.talking], for what changes more often.
class InterfaceHost {
  const InterfaceHost({
    required this.session,
    required this.settings,
    required this.volumes,
    required this.priority,
    required this.recordings,
    required this.whispers,
    required this.beside,
    required this.call,
    required this.textChannel,
    required this.join,
    required this.open,
    required this.openCall,
    required this.openPage,
    required this.showDecisions,
    required this.showCounters,
    required this.signOut,
    required this.closePage,
    required this.toggleSoundboard,
    required this.closeBoard,
    required this.pick,
    required this.watch,
    required this.isChannelOpen,
    required this.middle,
    required this.threadBeside,
    required this.channels,
    required this.channelPart,
    required this.callBar,
    required this.callShares,
    required this.notifications,
    required this.bar,
    required this.notices,
    required this.noticeList,
    required this.board,
    required this.giveUp,
  });

  final Session session;
  final Settings settings;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;
  final Whispers? whispers;

  /// The second channel, if the interface has room for one.
  final Beside beside;

  /// What this person can do to their call. It looks at the call as it is when asked.
  final CallActions call;

  /// The open text channel, or the last one while a voice channel is open. Null if there is
  /// none.
  final Channel? textChannel;

  /// Joins the call in a channel, after a question if that ends a share. Answers whether they
  /// went ahead. Whoever holds a button on the screen to talk gets to see that too.
  final Future<bool> Function(Channel channel) join;

  /// Shows a channel, and joins nothing.
  final void Function(Channel channel) open;

  /// Shows the channel of the call, with everything about it.
  final VoidCallback openCall;
  final void Function(InterfacePage page) openPage;

  /// Shows what was decided in a channel. Null where nothing of it is shown.
  final void Function(Channel channel)? showDecisions;

  /// Shows what is counted in a channel.
  final void Function(Channel channel) showCounters;

  /// Ends the sign-in on this device, after a question.
  final VoidCallback signOut;
  final VoidCallback closePage;

  /// Null where there is no soundboard.
  final VoidCallback? toggleSoundboard;

  /// Closes whatever [board] is.
  final VoidCallback closeBoard;

  /// Runs [CallActions.share], unless its window is open already.
  final Future<void> Function(Future<void> Function() share) pick;

  /// Starts to watch what someone shares in a channel, or their stream with [streamId], unless
  /// this person does already. The interface stays, so that it can show the picture itself.
  final void Function(String channelId, String userId, {String? streamId})
  watch;

  /// Whether a channel is on screen. On a phone, false while the list stands in its place.
  final bool isChannelOpen;

  /// What the normal view has in its middle: the open channel, or the page, stream or shared
  /// screen that is open in its place. With a [LineWriter], messages are written there instead.
  /// Only for an interface that shows those itself, as is [threadBeside].
  final Widget Function({LineWriter? writer}) middle;

  /// An open thread that has room beside its channel. One without room is in the [middle].
  final Widget? Function() threadBeside;

  /// The list of channels as the normal view has it. Rows offer a second channel if there is
  /// room for one.
  final Widget Function({
    required void Function(Channel channel) onSelected,
    required bool hasRoomBeside,
  })
  channels;

  /// A channel as the normal view has it, with its name and where to write. Where there is
  /// little room, it can leave out the topic.
  final Widget Function(Channel channel, {VoidCallback? onClose, bool hasTopic})
  channelPart;

  /// The call as the normal view has it, with every sign and warning about it. An interface
  /// that shows the buttons in its own way, from [callControls], leaves those out here. One
  /// that leaves out the shared screens must show [callShares].
  final Widget Function({bool hasButtons, bool hasShares}) callBar;

  /// What the [callBar] says about shared screens and streams during a call, for another
  /// place.
  final Widget Function() callShares;

  /// What the person wants to be told about, with news of its own.
  final NotificationSettingsStore notifications;

  /// What choosing a voice channel does: it joins the call, or shows the channel if they are
  /// in it already or may not join. The normal page says why. Answers whether they joined.
  Future<bool> enter(Channel channel) async {
    if (channel.id == session.callChannel?.id) {
      openCall();
      return false;
    }
    if (!session.canJoin(channel)) {
      open(channel);
      return false;
    }
    return join(channel);
  }

  /// Whether the person wants to hear nothing of [channel]. So it is taken to be while
  /// their choices are not known yet.
  bool isQuiet(Channel channel) =>
      !notifications.isLoaded.value ||
      notifications.settings.value.levelFor(
            serverId: session.serverId ?? '',
            channelId: channel.id,
          ) ==
          NotifyLevel.nothing;

  /// The settings and the other servers, for an edge bar, which has its own way back. Above
  /// every other interface the app shows this and [notices] itself.
  final Widget bar;

  /// Every warning, such as about a recording or the encryption. It has no height while there
  /// is none.
  final Widget notices;

  /// The same one by one, the most serious first, for an interface that shows them itself. A
  /// lost connection is not among them.
  final List<HostNotice> Function() noticeList;

  /// The soundboard while it is open. Only an edge bar has to find a place for it.
  final Widget? board;

  /// Shows the normal view instead, with the reason in words.
  final void Function(String why) giveUp;
}
