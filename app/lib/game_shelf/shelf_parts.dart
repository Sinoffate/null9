import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart';
import '../message_body/message_body.dart';
import '../permissions/parts.dart' show Muted, problemText;
import '../screens/call_places.dart';
import '../screens/message_tile.dart' show ReadableWidth;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'covered_field.dart';
import 'shelf.dart';

/// A box with a picture, a title, a line and a button, where nothing else is.
class ShelfState extends StatelessWidget {
  const ShelfState({
    super.key,
    required this.icon,
    required this.title,
    this.text,
    this.button,
  });

  final IconData icon;
  final String title;
  final String? text;
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 430),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Icon(icon, size: 28),
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: palette.heading(18),
              ),
            ),
            if (text case final text?)
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: palette.muted),
              ),
            ?button,
          ],
        ),
      ),
    );
  }
}

/// Opens a window for people who may edit the shelf of a server. It closes when they may not any
/// more. The buttons of a call stay in reach beside it, so that pressing one loses nothing.
Future<void> showShelfWindow(
  BuildContext context,
  Session session,
  String serverId,
  Widget window,
) => showCallWindow<void>(
  context,
  _OnlyForEditors(session: session, serverId: serverId, child: window),
  keepsCall: true,
);

class _OnlyForEditors extends StatefulWidget {
  const _OnlyForEditors({
    required this.session,
    required this.serverId,
    required this.child,
  });

  final Session session;
  final String serverId;
  final Widget child;

  @override
  State<_OnlyForEditors> createState() => _OnlyForEditorsState();
}

class _OnlyForEditorsState extends State<_OnlyForEditors> {
  late final _shelves = widget.session.shelves;
  late bool _canEdit = _mayEdit;

  bool get _mayEdit => _shelves.of(widget.serverId)?.canEdit ?? false;

  @override
  void initState() {
    super.initState();
    _shelves.addListener(_look);
  }

  @override
  void dispose() {
    _shelves.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (!_canEdit || _mayEdit) return;
    // What is in it is gone at once, and then the window too.
    setState(() => _canEdit = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      // Questions that it asked are above it.
      Navigator.of(context)
        ..popUntil((one) => one == route)
        ..removeRoute(route);
    });
  }

  @override
  Widget build(BuildContext context) =>
      _canEdit ? widget.child : const SizedBox();
}

/// A gray shape where something is still loading.
class GrayShape extends StatelessWidget {
  const GrayShape({super.key, this.width, required this.height});

  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: context.palette.line,
      borderRadius: context.palette.corners,
    ),
  );
}

/// A part of a page on a ground of its own.
class ShelfCard extends StatelessWidget {
  const ShelfCard({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: context.palette.panel,
    borderRadius: context.palette.corners,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );
}

/// What a section says, now or before: its text, its addresses and passwords, and its files.
class SectionBody extends StatelessWidget {
  const SectionBody({
    super.key,
    required this.session,
    required this.place,
    required this.text,
    required this.fields,
    required this.files,
    required this.uncovered,
    required this.author,
  });

  final Session session;

  /// The id of the section or the version.
  final String place;
  final String text;
  final List<ShelfField> fields;
  final List<SharedFile> files;
  final Uncovered uncovered;
  final String author;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      if (text.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ReadableWidth(
            child: MessageBody(
              text: text,
              mentionName: session.nameOf,
              emoji: session.emojiOf(session.serverId)?.byName,
              hasMoments: session.triesLater,
              hasSpoilers: session.triesLater,
            ),
          ),
        ),
      if (fields.isNotEmpty)
        Column(
          children: [
            for (final (index, field) in fields.indexed)
              CoveredField(
                key: ValueKey(index),
                place: '$place $index',
                field: field,
                uncovered: uncovered,
              ),
          ],
        ),
      if (files.isNotEmpty)
        FileList(api: session.api, files: files, author: author),
      if (text.isEmpty && fields.isEmpty && files.isEmpty)
        const Muted('Nothing written here yet'),
    ],
  );
}

/// Changes something on the shelf of a server and loads it again, or says why that did not
/// work out. Answers whether it did.
Future<bool> changeShelf(
  BuildContext context,
  Session session,
  String serverId,
  Future<void> Function() change,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await change();
    return true;
  } on ApiException catch (error) {
    final text = error.problem == ApiProblem.conflict
        ? 'Someone else changed this just now. Look at it again first.'
        : problemText(session, error);
    messenger.showSnackBar(SnackBar(content: Text(text)));
    return false;
  } finally {
    await session.shelves.load(serverId);
  }
}

/// Says that the shelf is not what it is on the server now. Nothing shows while it is.
class ShelfConnection extends StatelessWidget {
  const ShelfConnection({super.key, required this.time});

  final String time;

  @override
  Widget build(BuildContext context) => Note(
    icon: Icons.sync,
    title: 'Connecting again.',
    text: 'You see the shelf as it was at $time.',
  );
}
