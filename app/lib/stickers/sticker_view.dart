import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_settings.dart';
import '../files/file_source.dart';
import '../files/outgoing_file.dart';
import '../files/picture_motion.dart';
import '../files/shared_picture.dart';
import '../permissions/parts.dart' show problemText;
import '../profiles/person_picture.dart';
import '../screens/parts.dart' show windowTitle;
import '../state/session.dart';
import '../theme/palette.dart';
import 'sticker_box.dart';
import 'sticker_picture.dart';
import 'sticker_to_send.dart';

const stickerIcon = Icons.sticky_note_2_outlined;

/// Lets the stickers below it be sent again where they are.
class StickerScope extends InheritedWidget {
  const StickerScope({super.key, required this.onSend, required super.child});

  /// Null for someone who can't write there.
  final ValueChanged<OutgoingFile>? onSend;

  static StickerScope? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StickerScope>();

  // Only asked when something is pressed.
  @override
  bool updateShouldNotify(StickerScope old) => false;
}

/// A sticker in a message. It stands alone, without a frame or a name.
class StickerInChat extends StatefulWidget {
  const StickerInChat({
    super.key,
    required this.api,
    required this.file,
    required this.serverId,
  });

  /// Where the content of a private message comes from.
  final FileSource api;

  /// It has a sticker.
  final SharedFile file;

  /// The server that the message is on. Null for a private message, and while it is not known.
  final String? serverId;

  @override
  State<StickerInChat> createState() => _StickerInChatState();
}

class _StickerInChatState extends State<StickerInChat> {
  bool _isAsked = false;
  int _tries = 0;

  @override
  Widget build(BuildContext context) {
    final session = ProfileScope.of(context)?.notifier;
    final origin = widget.file.sticker!;
    final isPrivate = origin.serverId != null;
    // A server doesn't hear that someone looks at one of its stickers in a private message.
    final list = isPrivate
        ? session?.stickers.known(origin.serverId!)
        : session?.stickersOf(widget.serverId);
    final name = list?.byId[origin.id]?.name ?? stickerNameOf(widget.file.name);
    if (widget.file.isGone) return GoneSticker(name);
    if (list != null && !list.byId.containsKey(origin.id)) {
      return GoneSticker(name);
    }
    if (!FileSettings.loadsPictures(context) && !_isAsked) {
      return _NameOnly(name, onShow: () => setState(() => _isAsked = true));
    }
    final maxSide = (160 * MediaQuery.devicePixelRatioOf(context)).round();
    final picture = isPrivate || session == null
        ? SharedPicture(widget.api, widget.file.id, maxSide: maxSide)
        : StickerPicture(session, origin.id, maxSide: maxSide);
    final box = stickerBox(context);
    final mayMove =
        ProfileScope.of(context)
            ?.moves(context, isPointedAt: false, isLarge: true) ??
        !MediaQuery.disableAnimationsOf(context);
    return PictureMotionControl(
      builder: (context, button) => Image(
        key: ValueKey(_tries),
        image: picture,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        errorBuilder: (_, error, _) => switch (error) {
          ApiException(problem: ApiProblem.gone || ApiProblem.notFound) =>
            GoneSticker(name),
          ApiException() => _NameOnly(
            name,
            action: 'Try again',
            onShow: () => setState(() => _tries++),
          ),
          _ => _NameOnly(name),
        },
        frameBuilder: (context, image, frame, _) {
          if (frame == null) {
            return Semantics(
              label: 'Loading the sticker $name',
              child: SizedBox.square(dimension: box.height),
            );
          }
          final shown = Semantics(
            container: true,
            label: 'Sticker: $name',
            button: true,
            child: Tooltip(
              message: name,
              excludeFromSemantics: true,
              // Holding a finger on a message does something else.
              triggerMode: TooltipTriggerMode.manual,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: context.palette.corners,
                  onTap: session == null
                      ? null
                      : () => unawaited(
                          _showCard(context, session, name, picture),
                        ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                      maxWidth: box.width,
                      maxHeight: box.height,
                    ),
                    child: image,
                  ),
                ),
              ),
            ),
          );
          if (mayMove || !picture.isMoving) return shown;
          return Stack(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 20),
                child: shown,
              ),
              PositionedDirectional(top: 0, end: 0, child: button),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showCard(
    BuildContext context,
    Session session,
    String name,
    ImageProvider picture,
  ) {
    final origin = widget.file.sticker!;
    final send = StickerScope.of(context)?.onSend;
    final serverId = origin.serverId ?? widget.serverId;
    final OutgoingFile Function()? again;
    if (origin.serverId == null) {
      final sticker = session.stickersOf(serverId)?.byId[origin.id];
      again = sticker == null ? null : () => stickerToShare(session, sticker);
    } else {
      again = session.servers.any((server) => server.id == serverId)
          // What is in the message goes again, and the server hears nothing of it.
          ? () => stickerFromPrivate(widget.api, widget.file)
          : null;
    }
    final card = _StickerCard(
      session: session,
      id: origin.id,
      name: name,
      serverId: serverId,
      isPrivate: origin.serverId != null,
      picture: picture,
      onSend: send == null || again == null ? null : () => send(again!()),
    );
    return defaultTargetPlatform == TargetPlatform.android
        ? showModalBottomSheet<void>(
            context: context,
            backgroundColor: context.palette.panel,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => card,
          )
        : showDialog<void>(
            context: context,
            builder: (_) => Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: card,
              ),
            ),
          );
  }
}

/// What a press on a sticker shows.
class _StickerCard extends StatelessWidget {
  const _StickerCard({
    required this.session,
    required this.id,
    required this.name,
    required this.serverId,
    required this.isPrivate,
    required this.picture,
    required this.onSend,
  });

  final Session session;
  final String id;
  final String name;
  final String? serverId;
  final bool isPrivate;
  final ImageProvider picture;

  /// Null if it can't be sent from here.
  final VoidCallback? onSend;

  ServerSticker? get _sticker =>
      serverId == null ? null : session.stickers.known(serverId!)?.byId[id];

  String get _about {
    final server = session.servers
        .where((server) => server.id == serverId)
        .firstOrNull;
    if (server == null) {
      return 'It is from a server that you aren’t on, so you can’t send it.';
    }
    final sticker = _sticker;
    if (sticker == null) return 'A sticker of ${server.name}';
    String who(String id) => id == session.account.id
        ? 'you'
        : session.nameOf(id, serverId: serverId);
    final by = 'Made by ${who(sticker.addedBy)}';
    return switch (sticker.posterId) {
      final poster? when poster != sticker.addedBy =>
        '$by from a picture of ${who(poster)}',
      _ => by,
    };
  }

  @override
  Widget build(BuildContext context) {
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    final isMember = session.servers.any((server) => server.id == serverId);
    final isPoster = _sticker?.posterId == session.account.id;
    final buttons = [
      OutlinedButton.icon(
        autofocus: true,
        onPressed: onSend == null
            ? null
            : () {
                Navigator.pop(context);
                onSend!();
              },
        icon: const Icon(stickerIcon),
        label: const Text('Send it too'),
      ),
      if (isPoster)
        OutlinedButton(
          onPressed: () => unawaited(_takeBack(context)),
          child: const Text('Take it back'),
        ),
      if (isMember)
        OutlinedButton(
          onPressed: () => unawaited(_takeOff(context)),
          child: const Text('It shows me. Take it off'),
        ),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Row(
            spacing: 20,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints.tightFor(
                  width: 110,
                  height: 110,
                ),
                child: PictureMotionControl(
                  builder: (_, _) => Image(
                    image: picture,
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(name, style: windowTitle(context)),
                    ),
                    Text(
                      _about,
                      style: TextStyle(color: context.palette.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (isTouch)
            ...buttons
          else
            Wrap(spacing: 10, runSpacing: 10, children: buttons),
        ],
      ),
    );
  }

  Future<void> _takeBack(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    try {
      await session.stickers.change(
        serverId!,
        (api) => api.removeSticker(serverId!, id),
      );
      messenger.showSnackBar(
        const SnackBar(content: Text('The sticker is gone for everyone.')),
      );
    } on ApiException catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(problemText(session, error))),
      );
    }
  }

  /// At once, and without asking: whoever is in a picture doesn't have to explain anything.
  Future<void> _takeOff(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    Future<bool> set({required bool off}) async {
      try {
        await session.stickers.change(
          serverId!,
          (api) => api.stickerShowsMe(id, off: off),
        );
        return true;
      } on ApiException catch (error) {
        messenger.showSnackBar(
          SnackBar(content: Text(problemText(session, error))),
        );
        return false;
      }
    }

    if (!await set(off: true)) return;
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 10),
        content: const Text('The sticker is gone for everyone.'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => unawaited(set(off: false)),
        ),
      ),
    );
  }
}

/// What a message shows once its sticker was taken out.
class GoneSticker extends StatelessWidget {
  const GoneSticker(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CustomPaint(
      foregroundPainter: _Dashes(palette.muted, palette.corners),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(stickerIcon, size: 18, color: palette.muted),
            Flexible(
              child: Text(
                '$name, a sticker that was taken out',
                style: TextStyle(fontSize: 15, color: palette.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// For people whose pictures don't load by themselves, and for what can't be shown.
class _NameOnly extends StatelessWidget {
  const _NameOnly(this.name, {this.onShow, this.action = 'Show'});

  final String name;
  final VoidCallback? onShow;
  final String action;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      Icon(stickerIcon, size: 18, color: context.palette.muted),
      Flexible(child: Text('Sticker: $name')),
      if (onShow case final show?)
        TextButton(onPressed: show, child: Text(action)),
    ],
  );
}

class _Dashes extends CustomPainter {
  const _Dashes(this._colour, this._corners);

  final Color _colour;
  final BorderRadius _corners;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(_corners.toRRect((Offset.zero & size).deflate(0.5)));
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..color = _colour;
    for (final part in path.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += 7) {
        canvas.drawPath(part.extractPath(at, min(at + 4, part.length)), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) =>
      old._colour != _colour || old._corners != _corners;
}
