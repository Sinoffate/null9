import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../big_screen/pick.dart';
import '../files/file_list.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'wall_tile.dart';

/// Such as "Mako put your picture on the wall", about [news] from one message.
String wallNewsTitle(List<PutUpPicture> news, {String? on}) =>
    '${news.first.putByName} put '
    '${news.length == 1 ? 'your picture' : '${news.length} of your pictures'} '
    'on the wall${on == null ? '' : ' of $on'}';

/// Who sees it there.
String wallNewsText(Session session, List<PutUpPicture> news) =>
    switch (session.loadedChannel(news.first.channelId)?.name) {
      final name? => 'Everyone who can see $name can find it there.',
      null => 'Everyone who can see its channel can find it there.',
    };

/// Tells someone that others put their picture on the wall, and lets them take it off.
class WallNewsNote extends StatefulWidget {
  const WallNewsNote({super.key, required this.session, required this.news});

  final Session session;

  /// From one message, and put up by one person.
  final List<PutUpPicture> news;

  @override
  State<WallNewsNote> createState() => _WallNewsNoteState();
}

class _WallNewsNoteState extends State<WallNewsNote> {
  bool _isBusy = false;
  String? _problem;

  Future<void> _takeOff() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      // What is off the wall is no news any more.
      await widget.session.setOnWall(
        widget.news.first.messageId,
        isUp: false,
        fileIds: [for (final one in widget.news) one.file.id],
      );
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final file = widget.news.first.file;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (mayBePicture(file))
              ClipRRect(
                borderRadius: palette.corners,
                child: SizedBox(
                  width: 112,
                  height: 72,
                  child: CutPicture(
                    key: ValueKey(file.id),
                    api: widget.session.api,
                    file: file,
                  ),
                ),
              )
            else
              Icon(Icons.image_outlined, color: palette.muted),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${wallNewsTitle(widget.news)}. ',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        TextSpan(
                          text: wallNewsText(widget.session, widget.news),
                        ),
                      ],
                    ),
                    style: const TextStyle(fontSize: 16),
                  ),
                  if (_problem case final problem?) Text(problem),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _isBusy ? null : () => unawaited(_takeOff()),
                        child: const Text('Take it off'),
                      ),
                      Careful(
                        child: OutlinedButton(
                          onPressed: _isBusy
                              ? null
                              : () => unawaited(
                                  widget.session.photoWall.sawNews(widget.news),
                                ),
                          child: const Text('Fine'),
                        ),
                      ),
                    ],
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
