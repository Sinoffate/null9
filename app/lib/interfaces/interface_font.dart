import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A font that only one interface uses. It is read from the app when that interface opens for
/// the first time, so that nobody else pays for it. Until then, and for letters that it
/// lacks, texts show in the app's font.
class InterfaceFont {
  InterfaceFont(this.family, this._files, {required this.licence});

  final String family;
  final List<String> _files;

  /// The file with its licence.
  final String licence;

  Future<void>? _loading;

  /// Texts that use it draw themselves again once it is there. It never fails.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final loader = FontLoader(family);
    for (final file in _files) {
      loader.addFont(rootBundle.load(file));
    }
    try {
      await loader.load();
    } on Exception catch (error) {
      // The app's font does as well.
      debugPrint('Font $family: ${error.runtimeType}');
    }
  }
}
