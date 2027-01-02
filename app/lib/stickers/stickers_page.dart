import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_list.dart' show sizeText;
import '../files/file_picker.dart';
import '../files/picture_motion.dart';
import '../gifs/gifs_page.dart' show problemWithGifName;
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'sticker_maker.dart';
import 'sticker_picture.dart';

/// The stickers of the server on screen, for people who may make them.
class StickersPage extends StatefulWidget {
  const StickersPage({
    super.key,
    required this.session,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final FilePicker picker;

  @override
  State<StickersPage> createState() => _StickersPageState();
}

class _StickersPageState extends State<StickersPage> {
  /// How many the page shows at first, and adds each time.
  static const _atOnce = 50;

  late final String _serverId = widget.session.serverId!;
  int _shown = _atOnce;

  Session get _session => widget.session;

  Future<void> _rename(ServerSticker sticker) => askName(
    context,
    _session,
    title: 'Rename ${sticker.name}',
    label: 'Name',
    action: 'Rename',
    initial: sticker.name,
    onName: (name) async {
      if (problemWithGifName(name) case final problem?) {
        throw FormatException(problem);
      }
      final other = _session.stickersOf(_serverId)?.called(name);
      if (other != null && other.id != sticker.id) {
        throw FormatException('There is a sticker "$name" already.');
      }
      await _session.stickers.change(
        _serverId,
        (api) => api.renameSticker(_serverId, sticker.id, name),
      );
    },
  );

  Future<void> _takeOut(ServerSticker sticker) => askFirst(
    context,
    _session,
    title: 'Take out "${sticker.name}"?',
    text:
        'It also goes from the messages that have it. Its name stays there as '
        'text.',
    action: 'Take it out',
    onAction: () => _session.stickers.change(
      _serverId,
      (api) => api.removeSticker(_serverId, sticker.id),
    ),
  );

  String _dayOf(DateTime at) {
    final now = DateTime.now();
    return DateUtils.isSameDay(at, now)
        ? 'today'
        : dayInWords(at, withYear: at.year != now.year);
  }

  Widget _row(ServerSticker sticker) {
    final by = sticker.addedBy == _session.account.id
        ? 'you'
        : _session.nameOf(sticker.addedBy);
    return Row(
      key: ValueKey(sticker.id),
      spacing: 16,
      children: [
        StickerImage(_session, sticker, side: 56),
        Expanded(
          child: PermissionRow(
            title: sticker.name,
            detail:
                'Added by $by, ${_dayOf(sticker.addedAt)}. '
                '${sizeText(sticker.size)}',
            keepsBeside: true,
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Rename ${sticker.name}',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => unawaited(_rename(sticker)),
                ),
                IconButton(
                  tooltip: 'Take out ${sticker.name}',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => unawaited(_takeOut(sticker)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final list = _session.stickersOf(_serverId);
      if (list == null) return const Muted('Loading…');
      final StickerList(:all, :max) = list;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (list.isFull)
                const Text(
                  'There is no room for more stickers. Take one out first.',
                  style: TextStyle(fontSize: 16),
                )
              else
                FilledButton.icon(
                  onPressed: () => unawaited(
                    makeStickerFromFile(
                      context,
                      _session,
                      _serverId,
                      picker: widget.picker,
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Make a sticker from a file'),
                ),
              Muted('${all.length} of $max'),
            ],
          ),
          if (all.isEmpty)
            const Muted(
              'There are none yet. A sticker can also be made from a picture in a '
              'channel, in the menu of its message.',
            ),
          PictureMotionControl(
            builder: (_, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final one in all.take(_shown)) _row(one)],
            ),
          ),
          if (all.length > _shown)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _shown += _atOnce),
                child: Text('Show more (${all.length - _shown} left)'),
              ),
            ),
        ],
      );
    },
  );
}
