import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// The room that a sticker has in a chat: about four lines of text high. It grows with the size
/// of the text, up to a point.
Size stickerBox(BuildContext context) {
  const most = 160.0;
  return Size(most, min(most, MediaQuery.textScalerOf(context).scale(16) * 6));
}
