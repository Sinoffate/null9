import 'dart:ui' show FlutterView;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the runner, and makes the window of the test as wide as the bar.
class FakeEdge {
  FakeEdge() {
    messenger.setMockMethodCallHandler(channel, _answer);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  static const channel = MethodChannel('null9/window');
  static TestDefaultBinaryMessenger get messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Whether this desktop lets the app place its window.
  bool isAllowed = true;
  bool isOn = false;
  bool isLeft = false;
  bool takesKeys = true;

  /// How much of the panel belongs to the window. Null is all of it.
  int? panelHeight;
  Size? _before;

  FlutterView get _view =>
      TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
  double get width => _view.physicalSize.width / _view.devicePixelRatio;

  Future<Object?> _answer(MethodCall call) async {
    // The real one answers later too.
    await null;
    final view = _view as TestFlutterView;
    switch (call.method) {
      case 'setEdge':
        if (!isAllowed) return false;
        final before = _before ??= view.physicalSize;
        final about = call.arguments as Map;
        isOn = true;
        isLeft = about['isLeft'] as bool;
        takesKeys = about['takesKeys'] as bool;
        final height = about['panelHeight'] as int;
        panelHeight = height == 0 ? null : height;
        view.physicalSize = Size(
          (about['width'] as int) * view.devicePixelRatio,
          before.height,
        );
        return true;
      case 'endEdge':
        isOn = false;
        if (_before case final before?) view.physicalSize = before;
        _before = null;
        return null;
    }
    return null;
  }
}
