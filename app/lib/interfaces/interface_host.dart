import 'package:flutter/widgets.dart';

import '../api/models.dart';
import '../recording/recordings.dart';
import '../screens/beside.dart';
import '../screens/call_bar.dart';
import '../state/call_volumes.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../whispers/whispers.dart';

/// A page that looks the same in every interface.
enum InterfacePage {
  search,
  threads,
  streams,
  settings,
  serverSettings,
  people,
}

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
    required this.closePage,
    required this.toggleSoundboard,
    required this.pick,
    required this.page,
    required this.isThreadBeside,
    required this.thread,
    required this.channelPart,
    required this.callBar,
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
  final VoidCallback closePage;

  /// Null where there is no soundboard.
  final VoidCallback? toggleSoundboard;

  /// Runs [CallActions.share], unless its window is open already.
  final Future<void> Function(Future<void> Function() share) pick;

  /// The page, stream or shared screen that is open in place of a channel, or null. Only for
  /// an interface that shows those itself, as are the next two.
  final Widget? Function() page;

  /// Whether an open thread stands beside its channel, or in its place.
  final bool isThreadBeside;
  final Widget Function() thread;

  /// A channel as the normal view has it, with its name and where to write. Where there is
  /// little room, it can leave out the topic.
  final Widget Function(Channel channel, {VoidCallback? onClose, bool hasTopic})
  channelPart;

  /// The call as the normal view has it, with every sign and warning about it. An interface
  /// that shows the buttons in its own way, from [callControls], leaves those out here.
  final Widget Function({bool hasButtons}) callBar;
}
