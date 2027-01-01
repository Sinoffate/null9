import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:screenshot/screenshot.dart';

import '../files/file_saver.dart';
import '../files/image_check.dart';
import '../files/shared_picture.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../stream_windows/stream_windows.dart';
import 'drawing.dart';
import 'part_picker.dart';
import 'screen_camera.dart';
import 'screenshot_window.dart';

const _leavesOut = 'screenshots.withoutOwnWindows';

/// Whether Null9's own windows are left out of screenshots. This stays on this device.
bool leavesOwnWindowsOut(Settings settings) =>
    settings.choice<bool>(_leavesOut) ?? false;

void setLeavesOwnWindowsOut(Settings settings, bool leavesOut) =>
    settings.setChoice(_leavesOut, leavesOut ? true : null);

/// Another program keeps the mouse or the keyboard, so nothing can be picked.
class _NoInput implements Exception {
  const _NoInput();
}

/// Takes screenshots, from the key to the window that sends or saves them. Nothing leaves
/// here, and nothing is kept, before the person presses a button for it.
class Screenshots {
  Screenshots({
    required this.session,
    required this.settings,
    required this.windows,
    required this.camera,
    required this.isInChat,
    this.saver = const SystemFileSaver(),
  });

  final Session session;
  final Settings settings;
  final StreamWindows windows;
  final ScreenCamera camera;

  /// Whether a private conversation is open. Then no channel is chosen beforehand, so that a
  /// picture for one person doesn't go to a channel.
  final bool Function() isInChat;
  final FileSaver saver;

  final _open = <OtherWindow>{};

  /// From the key until there is a picture to draw on, or none.
  var _isTaking = false;
  var _isDisposed = false;

  /// Takes one. While the person is picking a part, this closes that instead, so that the key
  /// also ends what it began. Throws a [PlatformException] if the system can't open a window.
  Future<void> take() async {
    if (_isTaking) return _stopPicking?.call();
    if (_isDisposed) return;
    _isTaking = true;
    try {
      final Pixels? picture;
      switch (await camera.take(
        withoutOwnWindows:
            camera.leavesWindowsOut && leavesOwnWindowsOut(settings),
      )) {
        case ScreensShot(:final screens):
          final part = await _pick(screens);
          picture = part == null ? null : cutOutOf(screens, part);
        case PickedShot(:final file):
          picture = await _read(file);
      }
      if (picture != null) await _show(ScreenshotPicture(picture));
    } on NoScreenshot catch (problem) {
      switch (problem) {
        case NoScreenshot.canceled:
          break;
        case NoScreenshot.noService:
          await _show(
            const ScreenshotProblem(
              "This desktop has no way for an app to take a screenshot. Take one with "
              "the desktop's own key, and add it to a message. You can mark it up "
              'there.',
              mayTryAgain: false,
            ),
          );
        case NoScreenshot.failed:
          await _show(
            const ScreenshotProblem(
              'The system gave Null9 no picture. Some desktops ask once if an app may '
              'take screenshots, and keep the answer in their settings.',
            ),
          );
      }
    } on _NoInput {
      await _show(
        const ScreenshotProblem(
          'Another program kept the mouse and the keyboard to itself, as some games '
          'do. Open the menu of the game, or show it in a window, and try again.',
        ),
      );
    } on OwnWindowsStay {
      await _show(
        const ScreenshotProblem(
          "Null9's own windows can't be left out on this desktop, because it draws "
          'windows without effects. Turn that off under Hotkeys in the settings to '
          'take screenshots with them.',
        ),
      );
    } finally {
      _isTaking = false;
    }
  }

  static Future<Pixels> _read(Uint8List file) async {
    try {
      final codec = await openPicture(file, maxSide: maxImageSide);
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          return await pixelsOf(image);
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } on NotAPicture {
      throw NoScreenshot.failed;
    }
  }

  /// Has the person pick a part. Null if they closed it. Throws a [_NoInput].
  Future<Rectangle<int>?> _pick(List<ScreenPicture> screens) async {
    final picked = Completer<Rectangle<int>?>();
    void done(Rectangle<int>? part) {
      if (!picked.isCompleted) picked.complete(part);
    }

    final window = await _openWindow(
      title: 'Pick a part of the screen',
      isOverAll: true,
      builder: (_) => PartPicker(
        screens: screens,
        onPicked: done,
        onClosed: () => done(null),
      ),
      onClosing: () => done(null),
      onNoInput: () {
        if (!picked.isCompleted) picked.completeError(const _NoInput());
      },
    );
    if (window == null) return null;
    _stopPicking = () => done(null);
    try {
      return await picked.future;
    } finally {
      _stopPicking = null;
      _close(window);
    }
  }

  void Function()? _stopPicking;

  Future<void> _show(ScreenshotState state) async {
    final content = GlobalKey<ScreenshotWindowState>();
    late final OtherWindow? window;
    window = await _openWindow(
      title: 'Screenshot',
      builder: (_) => ScreenshotWindow(
        key: content,
        session: session,
        picksChannel: !isInChat(),
        saver: saver,
        first: state,
        onClosed: () {
          if (window case final window?) _close(window);
        },
        onTryAgain: () {
          if (window case final window?) _close(window);
          unawaited(take());
        },
      ),
      onClosing: () => unawaited(content.currentState?.close()),
    );
  }

  Future<OtherWindow?> _openWindow({
    required String title,
    required WidgetBuilder builder,
    required VoidCallback onClosing,
    VoidCallback? onNoInput,
    bool isOverAll = false,
  }) async {
    if (_isDisposed) return null;
    final window = await windows.openOther(
      title: title,
      builder: builder,
      onClosing: onClosing,
      onNoInput: onNoInput,
      isOverAll: isOverAll,
      // People who watch a shared screen would see what is not covered yet.
      isOutOfCaptures: true,
    );
    if (_isDisposed) {
      windows.closeOther(window);
      return null;
    }
    _open.add(window);
    return window;
  }

  void _close(OtherWindow window) {
    if (_open.remove(window)) windows.closeOther(window);
  }

  /// Closes all windows, with what is in them. That waits a moment, because the app may be
  /// taking its own screen apart right now.
  void dispose() {
    _isDisposed = true;
    scheduleMicrotask(() {
      _stopPicking?.call();
      _open.toList().forEach(_close);
    });
  }
}
