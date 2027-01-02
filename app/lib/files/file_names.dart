import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../theme/palette.dart';
import '../voice_messages/voice_file.dart';
import 'file_list.dart';
import 'file_settings.dart';
import 'shared_picture.dart';

/// The files of a message where there is little room: a name for each, and pictures small.
/// Nothing in it can be pressed.
class FileNames extends StatelessWidget {
  const FileNames({super.key, required this.api, required this.files});

  final Null9Api api;
  final List<SharedFile> files;

  static const _side = 96.0;

  Widget _name(BuildContext context, SharedFile file) {
    final voice = claimedLength(file);
    return Row(
      spacing: 6,
      children: [
        Icon(
          voice == null ? Icons.insert_drive_file_outlined : Icons.mic_none,
          size: 18,
          color: context.palette.muted,
        ),
        Expanded(
          child: Text(
            voice == null
                ? file.title
                : 'Voice message, ${lengthInWords(voice)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _picture(BuildContext context, SharedFile file) => Semantics(
    label: file.sticker == null ? 'Picture ${file.name}' : file.title,
    child: Image(
      image: SharedPicture(
        api,
        file.id,
        maxSide: (_side * MediaQuery.devicePixelRatioOf(context)).round(),
      ),
      excludeFromSemantics: true,
      errorBuilder: (context, _, _) => _name(context, file),
      frameBuilder: (context, image, frame, _) => frame == null
          ? Container(
              width: _side,
              height: _side * 0.75,
              color: context.palette.panel,
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _side,
                maxHeight: _side,
              ),
              child: image,
            ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final loadsPictures = FileSettings.loadsPictures(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        for (final file in files)
          loadsPictures && mayBePicture(file)
              ? _picture(context, file)
              : _name(context, file),
      ],
    );
  }
}
