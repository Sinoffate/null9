import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import 'models.dart';

/// Lets anything below it open the photo wall at a picture of a message, or the quote book at
/// a quote.
class WallNavigation extends InheritedWidget {
  const WallNavigation({
    super.key,
    required this.open,
    required this.openQuote,
    required super.child,
  });

  final void Function(Message message) open;
  final void Function(String quoteId) openQuote;

  /// Null in the window of a stream, which has no such page.
  static void Function(Message message)? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WallNavigation>()?.open;

  /// The same for the quote book.
  static void Function(String quoteId)? quotesOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WallNavigation>()?.openQuote;

  @override
  bool updateShouldNotify(WallNavigation oldWidget) => false;
}

/// The files of [message] that this person may put on the wall now.
List<SharedFile> mayPutUp(Session session, Message message) {
  final channel = session.loadedChannel(message.channelId);
  if (!session.showsWall ||
      message.isDeleted ||
      channel == null ||
      !channel.may('send_messages') ||
      session.server?.timedOutUntil != null) {
    return const [];
  }
  final isMine = message.authorId == session.account.id;
  final marks = {for (final mark in message.wall) mark.fileId: mark};
  return [
    for (final file in message.files)
      if (fitsOnWall(file))
        if (marks[file.id] case final mark
            when mark == null || !mark.isUp && !mark.isForGood && isMine)
          file,
  ];
}

/// Whether this person may take [picture] off without being in it.
bool mayTakeOff(Session session, WallPicture picture) =>
    picture.message.authorId == session.account.id ||
    picture.mark.putBy == session.account.id ||
    (session.loadedChannel(picture.message.channelId)?.may('manage_messages') ??
        false);

/// What the menu of [message] offers for the wall.
List<Widget> wallRows(BuildContext context, Session session, Message message) {
  if (!session.showsWall) return const [];
  final toPutUp = mayPutUp(session, message);
  final up = picturesOnWall(message);
  final toTakeOff = [
    for (final picture in up)
      if (mayTakeOff(session, picture)) picture.file,
  ];
  final open = WallNavigation.maybeOf(context);
  return [
    if (toPutUp.isNotEmpty)
      MenuRow(
        icon: Icons.image_outlined,
        text: 'Put on the wall',
        onPressed: () => unawaited(putOnWall(context, session, message)),
      ),
    if (up.isNotEmpty && open != null)
      MenuRow(
        icon: Icons.image_outlined,
        text: 'Show on the wall',
        onPressed: () => open(message),
      ),
    if (toTakeOff.isNotEmpty)
      MenuRow(
        icon: Icons.close,
        text: 'Take off the wall',
        onPressed: () => unawaited(
          takeOffWall(
            ScaffoldMessenger.of(context),
            session,
            message,
            toTakeOff,
          ),
        ),
      ),
  ];
}

/// Puts up all pictures of [message] that this person may, and says so.
Future<void> putOnWall(
  BuildContext context,
  Session session,
  Message message,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final files = _idsOf(mayPutUp(session, message));
  await _attempt(messenger, () async {
    await session.setOnWall(message.id, isUp: true, fileIds: files);
    _say(
      messenger,
      [
        if (files.length == 1)
          'It is on the wall now.'
        else
          'They are on the wall now.',
        if (message.authorId != session.account.id)
          '${session.nameOf(message.authorId)} is told.',
      ].join(' '),
      undo: () => session.setOnWall(message.id, isUp: false, fileIds: files),
    );
  });
}

/// Takes [files] of [message] off, and says so. [showsMe] is for someone who is in the
/// picture. Returns whether it worked.
Future<bool> takeOffWall(
  ScaffoldMessengerState messenger,
  Session session,
  Message message,
  List<SharedFile> files, {
  bool showsMe = false,
}) => _attempt(messenger, () async {
  final ids = _idsOf(files);
  final after = await session.setOnWall(
    message.id,
    isUp: false,
    fileIds: ids,
    showsMe: showsMe,
  );
  final mayUndo =
      // Whoever is in it, and nobody else, can change their mind for a moment.
      showsMe || _idsOf(mayPutUp(session, after)).toSet().containsAll(ids);
  _say(
    messenger,
    [
      if (files.length == 1)
        'It is off the wall.'
      else
        'They are off the wall.',
      if (showsMe) 'Nobody can put it back.',
    ].join(' '),
    undo: mayUndo
        ? () => session.setOnWall(message.id, isUp: true, fileIds: ids)
        : null,
  );
}, tooOften: showsMe ? _noMoreToday : null);

const _noMoreToday =
    'You can do this again tomorrow. Someone who may manage messages can help '
    'today.';

List<String> _idsOf(List<SharedFile> files) => [
  for (final file in files) file.id,
];

Future<bool> _attempt(
  ScaffoldMessengerState messenger,
  Future<void> Function() action, {
  String? tooOften,
}) async {
  try {
    await action();
    return true;
  } on ApiException catch (error) {
    final isTooOften = error.problem == ApiProblem.tooFast;
    _say(messenger, isTooOften ? tooOften ?? error.message : error.message);
    return false;
  }
}

void _say(
  ScaffoldMessengerState messenger,
  String text, {
  Future<void> Function()? undo,
}) {
  if (!messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        // The server waits as long before it tells the person who posted the picture.
        duration: undo == null
            ? const Duration(seconds: 4)
            : const Duration(seconds: 10),
        persist: false,
        action: undo == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => unawaited(_attempt(messenger, undo)),
              ),
      ),
    );
}

/// Puts one file of a message on the wall or takes it off, from its picture in the chat.
class WallButton extends StatefulWidget {
  const WallButton({
    super.key,
    required this.session,
    required this.message,
    required this.file,
  });

  final Session session;
  final Message message;
  final SharedFile file;

  @override
  State<WallButton> createState() => _WallButtonState();
}

class _WallButtonState extends State<WallButton> {
  /// The picture stays open while its message changes, so this follows only what this button
  /// did.
  late Message _message = widget.message;
  bool _isBusy = false;

  Future<void> _set({required bool isUp}) async {
    setState(() => _isBusy = true);
    await _attempt(ScaffoldMessenger.of(context), () async {
      _message = await widget.session.setOnWall(
        _message.id,
        isUp: isUp,
        fileIds: [widget.file.id],
      );
    });
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final id = widget.file.id;
    final mayPut = mayPutUp(session, _message).any((file) => file.id == id);
    final isUpAndMine =
        session.showsWall &&
        picturesOnWall(_message)
            .any((one) => one.file.id == id && mayTakeOff(session, one));
    if (!mayPut && !isUpAndMine) return const SizedBox.shrink();
    return OutlinedButton(
      onPressed: _isBusy ? null : () => unawaited(_set(isUp: mayPut)),
      child: Text(mayPut ? 'Put on the wall' : 'Take off the wall'),
    );
  }
}
