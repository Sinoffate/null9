import 'package:flutter/widgets.dart';

import '../call/call_service.dart';
import '../stream_details/stream_details_button.dart';

/// What a window of its own shows, for as long as it goes on. So it goes on when the app
/// shows something else.
abstract interface class WindowSource {
  /// Tells it apart from others that are open. Two sources with the same id are the same.
  Object get id;

  /// What its window and its picture are called.
  String get title;

  /// Fires when anything else may have changed.
  Listenable get changes;

  /// Null while it goes on.
  StreamEnd? get end;
}

/// A window with a page that is no stream.
abstract interface class WindowPage implements WindowSource {
  Widget page({
    required bool isFullScreen,
    required ValueChanged<bool> onFullScreen,
  });

  /// The person wants to close the window. If this gives false, it stays until there is an
  /// [end].
  bool askToClose();
}

/// Someone's shared screen, which the app and the windows show.
abstract interface class StreamSource implements WindowSource {
  /// Who shares.
  String get name;

  /// What stands in place of the picture. Null if there is one, and it is encrypted.
  String? get waiting;

  Widget picture();

  /// Whether this person points at the picture, and so nothing may lie over it.
  bool get isPointing;

  /// What stands beside the buttons for the window and the full screen. While someone uses
  /// one of them, it calls [onHold] with true, so that the controls stay on screen.
  List<Widget> controls({ValueChanged<bool>? onHold});

  /// What stands beside the picture in a window, with a way to close it. Null if there is
  /// nothing.
  Widget? side({required VoidCallback onClose});
}

/// How the shared screen of someone is called.
String screenTitle(String name) => "$name's screen";

class StreamEnd {
  /// Everything that shows the stream closes at once.
  const StreamEnd.now() : message = null;

  /// Windows say [message] for a moment, and then close.
  const StreamEnd(String this.message);

  final String? message;
}

/// What someone else in the call shares.
class CallShareSource implements StreamSource {
  CallShareSource(this._calls, CallShare share)
    : id = share.id,
      name = share.name;

  final CallService _calls;

  @override
  final String id;
  @override
  final String name;
  @override
  String get title => screenTitle(name);

  @override
  Listenable get changes => _calls.state;

  CallState get _state => _calls.state.value;
  CallShare? get _share =>
      _state.shares.where((share) => share.id == id).firstOrNull;

  @override
  String? get waiting {
    if (_share?.isEncrypted ?? false) return null;
    if (_state.phase == CallPhase.reconnecting) return 'Reconnecting';
    return _state.overdue.contains(id)
        ? 'Screen off, encryption not confirmed'
        : 'Checking encryption on what $name shares';
  }

  @override
  StreamEnd? get end {
    if (_share != null) return null;
    return switch (_state.phase) {
      CallPhase.reconnecting => null,
      CallPhase.inCall => StreamEnd('$name stopped sharing'),
      _ => const StreamEnd.now(),
    };
  }

  @override
  Widget picture() {
    final share = _share;
    return share == null ? const SizedBox.shrink() : _calls.pictureOf(share);
  }

  @override
  bool get isPointing => false;
  @override
  List<Widget> controls({ValueChanged<bool>? onHold}) => [
    if (_share case final share?)
      StreamDetailsButton(
        sharer: name,
        measure: () => _calls.detailsOf(share),
        onHold: onHold,
      ),
  ];

  @override
  Widget? side({required VoidCallback onClose}) => null;
}
