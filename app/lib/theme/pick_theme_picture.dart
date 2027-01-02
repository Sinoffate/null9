import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import '../files/file_picker.dart';
import '../files/image_check.dart';
import 'make_theme_picture.dart';
import 'theme_picture.dart';

/// Lets the person pick a picture, and makes it ready as [makeThemePicture] does. Null if
/// they closed the window. Throws a [ThemePictureProblem].
Future<ThemePicture?> pickThemePicture(
  FilePicker picker, {
  required Color behind,
}) async {
  try {
    final file = (await picker.pick()).firstOrNull;
    if (file == null) return null;
    if (file.size > maxImageBytes) throw const FileSystemException();
    final bytes = BytesBuilder(copy: false);
    await file.read(maxImageBytes).forEach(bytes.add);
    return await makeThemePicture(bytes.takeBytes(), behind: behind);
  } on FileSystemException {
    throw const ThemePictureProblem(
      'That file could not be read, or it is too large.',
    );
  }
}
