import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart';
import '../files/file_saver.dart';
import '../files/file_settings.dart';
import '../files/shared_picture.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';

/// The name of the channel that [picture] is from.
String channelOf(Session session, WallPicture picture) =>
    session.loadedChannel(picture.message.channelId)?.name ??
    'a channel that is gone';

/// Who posted [picture], as the person knows them.
String posterOf(Session session, WallPicture picture) =>
    picture.message.authorId == session.account.id
    ? 'you'
    : picture.message.authorName;

/// The picture [file] as large as its place, cut to fit. It says so if it does not load.
class CutPicture extends StatefulWidget {
  const CutPicture({
    super.key,
    required this.api,
    required this.file,
    this.press,
  });

  final Null9Api api;
  final SharedFile file;

  /// Lies over the picture, and below the buttons that are here without one.
  final Widget? press;

  @override
  State<CutPicture> createState() => _CutPictureState();
}

class _CutPictureState extends State<CutPicture> {
  /// How often the person asked for it.
  int _asked = 0;

  void _ask() => setState(() => _asked++);

  Widget _instead(String text, {IconData? icon, String? button}) {
    final muted = context.palette.muted;
    return Stack(
      fit: StackFit.expand,
      children: [
        ?widget.press,
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  if (icon != null)
                    IgnorePointer(child: Icon(icon, size: 20, color: muted)),
                  IgnorePointer(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: muted),
                      ),
                    ),
                  ),
                  if (button != null)
                    OutlinedButton(onPressed: _ask, child: Text(button)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _picture(BuildContext context, BoxConstraints box) => Image(
    // A new key makes it load again.
    key: ValueKey(_asked),
    // Twice as large, because a wide or a high one is cut.
    image: SharedPicture(
      widget.api,
      widget.file.id,
      maxSide:
          (max(box.maxWidth, box.maxHeight) *
                  2 *
                  MediaQuery.devicePixelRatioOf(context))
              .round(),
    ),
    width: box.maxWidth,
    height: box.maxHeight,
    fit: BoxFit.cover,
    excludeFromSemantics: true,
    frameBuilder: (_, image, _, _) =>
        Stack(fit: StackFit.expand, children: [image, ?widget.press]),
    errorBuilder: (_, error, _) => error is ApiException
        ? _instead(
            'Not loaded',
            icon: Icons.warning_amber_rounded,
            button: 'Try again',
          )
        : _instead('This picture can’t be shown.'),
  );

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.palette.panel,
    child: !FileSettings.loadsPictures(context) && _asked == 0
        ? _instead(widget.file.name, button: 'Show')
        : LayoutBuilder(builder: _picture),
  );
}

/// The name and size of a file that shows no picture here.
class FileFacts extends StatelessWidget {
  const FileFacts(this.file, {super.key});

  final SharedFile file;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    const small = TextStyle(fontSize: 14);
    return LayoutBuilder(
      builder: (context, space) {
        final style = DefaultTextStyle.of(context).style;
        final left = space.maxHeight - _lineHeight(context, style.merge(small));
        // A small tile has room for one line of the name.
        final lines = left < 2 * _lineHeight(context, style) ? 1 : 2;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Icon(Icons.insert_drive_file_outlined, size: 20, color: muted),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: Text(
                      file.name,
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${isClip(file) ? 'A clip' : 'A picture'}, '
                    '${sizeText(file.size)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small.copyWith(color: muted),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  static double _lineHeight(BuildContext context, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: ' ', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }
}

/// One picture or clip on the wall.
class WallTile extends StatelessWidget {
  const WallTile({
    super.key,
    required this.session,
    required this.picture,
    required this.onOpen,
    this.saver = const SystemFileSaver(),
  });

  final Session session;
  final WallPicture picture;
  final VoidCallback onOpen;
  final FileSaver saver;

  String get _label {
    final message = picture.message;
    final text = message.body.isEmpty
        ? ''
        : '. ${readMentions(message.body, session.usernameOf)}';
    return '${isClip(picture.file) ? 'Clip' : 'Picture'} by '
        '${posterOf(session, picture)}, ${dayInWords(message.createdAt)}, '
        'in ${channelOf(session, picture)}$text';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final file = picture.file;
    final press = Material(
      type: MaterialType.transparency,
      child: Semantics(
        label: _label,
        child: InkWell(onTap: onOpen, borderRadius: palette.corners),
      ),
    );
    return ClipRRect(
      borderRadius: palette.corners,
      child: mayBePicture(file)
          ? CutPicture(
              key: ValueKey(file.id),
              api: session.api,
              file: file,
              press: press,
            )
          // A clip, or a picture that is too large to load.
          : ColoredBox(
              color: palette.panel,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  press,
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: IgnorePointer(
                            child: Align(
                              alignment: AlignmentDirectional.topStart,
                              child: ExcludeSemantics(child: FileFacts(file)),
                            ),
                          ),
                        ),
                        SaveFileButton(
                          session.api,
                          file,
                          saver: saver,
                          text: 'Download',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
