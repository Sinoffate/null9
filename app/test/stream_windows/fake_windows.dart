import 'dart:async';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/stream_windows/window_system.dart';

/// Windows that nobody sees. They draw into views of their own, as real ones do.
class FakeWindows implements WindowSystem {
  FakeWindows(this._tester);

  final WidgetTester _tester;
  final opened = <int, FlutterView>{};
  final log = <String>[];
  Object? failure;

  /// Holds back opening until it completes.
  Completer<void>? holdOpen;
  var _lastView = 100;

  late void Function(int view) askToClose;
  late void Function(int view, bool hasFocus) focus;

  @override
  set onClosing(void Function(int view) report) => askToClose = report;
  late void Function(int view) refuseInput;

  @override
  set onNoInput(void Function(int view) report) => refuseInput = report;
  @override
  set onFocus(void Function(int view, bool hasFocus) report) => focus = report;

  @override
  Future<int> open({
    required String title,
    required bool isFullScreen,
    bool isOverAll = false,
    bool isOutOfCaptures = false,
  }) async {
    log.add(
      'open $title${isFullScreen ? ' in full screen' : ''}'
      '${isOverAll ? ' over everything' : ''}'
      '${isOutOfCaptures ? ', out of captures' : ''}',
    );
    await holdOpen?.future;
    if (failure case final failure?) throw failure;
    final id = ++_lastView;
    opened[id] = _FakeView(_tester.view, id);
    return id;
  }

  @override
  Future<void> setFullScreen(int view, bool isFullScreen) async =>
      log.add('full screen $isFullScreen');

  @override
  Future<void> close(int view) async {
    log.add('close');
    opened.remove(view);
  }

  @override
  FlutterView? viewOf(int view) => opened[view];
}

class _FakeView extends TestFlutterView {
  _FakeView(TestFlutterView view, this.viewId)
    : super(
        view: view,
        platformDispatcher: view.platformDispatcher,
        display: view.display,
      );

  @override
  final int viewId;

  // The engine of the tests knows only one view.
  @override
  void render(Scene scene, {Size? size}) {}
  @override
  void updateSemantics(SemanticsUpdate update) {}
}
