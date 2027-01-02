import 'package:flutter/services.dart';

/// A web view with YouTube's player, which the system lays over the app's own picture. There
/// is one at most. It gets its page from here and keeps nothing afterwards.
///
/// The other half is `youtube_window` in `windows/runner` and `linux/runner`, and
/// `YoutubeWindow.kt` on Android.
class YoutubeWindow {
  YoutubeWindow({
    required this.onSaid,
    required this.onLink,
    required this.onGone,
  }) : _number = ++_last {
    _open = this;
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('null9/youtube');
  static int _last = 0;
  static YoutubeWindow? _open;

  /// Something of a page that was closed can still arrive later.
  final int _number;

  final void Function(Object? text) onSaid;

  /// Someone pressed a link in the player.
  final void Function(Uri address) onLink;

  /// The web view is gone, such as after its program ended.
  final VoidCallback onGone;

  static Future<Object?> _onCall(MethodCall call) async {
    final open = _open;
    if (call.arguments case {'number': final int number}
        when number == open?._number) {
      final text = (call.arguments as Map<Object?, Object?>)['text'];
      switch (call.method) {
        case 'said':
          open!.onSaid(text);
        case 'link':
          if (readLink(text) case final address?) open!.onLink(address);
        case 'gone':
          open!.onGone();
      }
    }
    return null;
  }

  /// Only pages of YouTube open from here. Null for any other.
  static Uri? readLink(Object? text) {
    if (text is! String || text.length > 2000) return null;
    final address = Uri.tryParse(text);
    final isKnown =
        address != null &&
        address.scheme == 'https' &&
        address.userInfo.isEmpty &&
        address.port == 443 &&
        const {
          'youtube.com',
          'www.youtube.com',
          'youtu.be',
          'm.youtube.com',
        }.contains(address.host);
    return isKnown ? address : null;
  }

  /// False if this device has no web view for it.
  Future<bool> open(String page) async {
    try {
      return await _channel.invokeMethod<bool>('open', {
            'number': _number,
            'page': page,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Shows it at [place], in pixels of the screen.
  void show(Rect place) => _tell('show', {
    'x': place.left.round(),
    'y': place.top.round(),
    'width': place.width.round(),
    'height': place.height.round(),
  });

  void hide() => _tell('hide');

  /// Gives the page an order. It is only ever one of the follower's.
  void say(String command) => _tell('say', command);

  void close() {
    if (_open != this) return;
    _open = null;
    _tell('close');
  }

  void _tell(String method, [Object? about]) {
    if (_open != this && method != 'close') return;
    // An answer only says that the window is gone, which it also says by itself.
    _channel.invokeMethod<void>(method, about).ignore();
  }
}
