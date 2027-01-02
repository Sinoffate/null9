import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/keys/terminals.dart';
import '../call/watch_agreement.dart';
import 'terminal_part.dart';
import 'terminal_screen.dart';
import 'terminal_sender.dart';

enum OwnTerminalPhase {
  /// The shell doesn't run yet.
  starting,

  /// Only the person who has it sees it.
  private,

  /// Everyone in the call can read it.
  live,

  /// They see that there is a pause.
  paused,

  /// The shell has ended.
  ended,
}

/// What the call would see, for the person to agree to.
@immutable
class TerminalQuestion {
  const TerminalQuestion(
    this.picture, {
    required this.channelId,
    required this.hasChanged,
  });

  final TerminalPicture picture;

  /// The call that it is about. The answer counts for no other.
  final String channelId;

  /// Whether the screen holds more than one picture can.
  bool get lacksRows => picture.left == TerminalLeft.rows;

  /// Whether the person agreed to another picture, and something was printed meanwhile.
  final bool hasChanged;
}

/// A terminal of this person, and what the call may see of it. Nothing goes to the call before
/// they agreed to it, and nothing that was on the screen during a pause.
///
/// See `docs/shared-terminal.md`.
class OwnTerminal extends ChangeNotifier {
  /// [_callChannelId] gives the channel of the call that we are in.
  /// [_startSharing] makes the group of those who watch, or gives null without a call.
  /// [_makeSender] sends to them.
  OwnTerminal({
    required Future<TerminalPart> Function(void Function(PartAnswer) onAnswer)
    start,
    required this._callChannelId,
    required this._startSharing,
    required this._makeSender,
    this._read = readTerminalPicture,
  }) {
    unawaited(_begin(start));
  }

  /// What a new terminal has before its window says how large it is.
  static const _columns = 80;
  static const _height = 24;
  static const _frame = Duration(milliseconds: 16);

  final String? Function() _callChannelId;
  final SharedWatch? Function() _startSharing;
  final TerminalSender Function(
    SharedWatch share,
    void Function({required bool whole}) askForPicture,
    void Function() onChanged,
  )
  _makeSender;
  final TerminalPicture? Function({required List<int> bytes}) _read;

  /// What its owner sees.
  final screen = TerminalScreen();

  OwnTerminalPhase get phase => _phase;
  OwnTerminalPhase _phase = OwnTerminalPhase.starting;

  /// What the person has to agree to before the call sees anything.
  TerminalQuestion? get question => _question;
  TerminalQuestion? _question;

  /// Whether the pause came by itself, because text from an earlier one is back.
  bool get isOldTextBack => _isOldTextBack;
  bool _isOldTextBack = false;

  /// Why the shell ended.
  PartEnd? get end => _end;
  PartEnd? _end;

  /// Who watches. Null while it is not shared.
  SharedWatch? get share => _share;
  SharedWatch? _share;

  /// Why others don't see it any more, if that wasn't the person's own wish.
  OwnShareEnd? get shareEnd => _shareEnd;
  OwnShareEnd? _shareEnd;

  bool get isShared => _share != null;

  /// Whether nothing can go out now, because the connection was lost.
  bool get isReconnecting => _sender?.isReconnecting ?? false;

  /// Whether others got something new right before the person paused or stopped, perhaps in a
  /// hurry.
  bool get wasJustSeen => _wasJustSeen;
  bool _wasJustSeen = false;

  /// The most that had to be left out for the others since it is shared.
  TerminalLeft get left => _left;
  TerminalLeft _left = TerminalLeft.nothing;

  /// Whether what the person types goes into it now.
  bool hasKeyboard = false;

  TerminalPart? _part;
  TerminalSender? _sender;
  var _size = (_columns, _height);

  /// The answers to `hide` that are still to come. Until then, pictures for the call can be
  /// from before.
  int _hiding = 0;

  /// The person agreed, and the program has not said yet whether the screen still is the same.
  bool _isShowing = false;
  bool _agreedBefore = false;

  /// The call that the person is asked about, from the press of a button until others see it.
  /// Someone can move them to another one meanwhile.
  String? _askedIn;
  bool get _isSameCall => _askedIn != null && _askedIn == _callChannelId();

  /// Whether nothing was shown because the call changed before the person had agreed, or
  /// right after.
  bool get isWithdrawn => _isWithdrawn;
  bool _isWithdrawn = false;
  Completer<bool>? _busy;
  Timer? _next;
  bool _isClosed = false;

  Future<void> _begin(
    Future<TerminalPart> Function(void Function(PartAnswer) onAnswer) start,
  ) async {
    final TerminalPart part;
    try {
      part = await start(_hear);
    } on Exception {
      return _over(PartEnd.noShell);
    }
    if (_isClosed) return part.close();
    _part = part;
    part
      ..begin(_size.$1, _size.$2)
      ..askForPicture(PictureFor.window, whole: true);
  }

  // What the person does

  void press(TerminalKey key) => _part?.press(key);

  /// Text that the person typed. Control characters are keys, so none get in here.
  void type(String text) {
    final typed = text.replaceAll(_control, '');
    if (typed.isNotEmpty) _part?.type(typed);
  }

  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');

  /// The most that can be pasted at once. False if [text] is longer.
  static const mostPasted = 512 * 1024;

  bool paste(String text) {
    if (text.length > mostPasted) return false;
    _part?.paste(text);
    return true;
  }

  /// Its window has another size.
  void resize(int columns, int rows) {
    final size = (columns.clamp(20, 300), rows.clamp(5, 100));
    if (size == _size) return;
    _size = size;
    _part?.resize(size.$1, size.$2);
  }

  /// Asks what the call would see. It comes as [question].
  void ask() {
    if (phase != OwnTerminalPhase.private && phase != OwnTerminalPhase.paused) {
      return;
    }
    _agreedBefore = false;
    _isWithdrawn = false;
    _askedIn = _callChannelId();
    if (_askedIn == null) {
      _shareEnd = OwnShareEnd.failed;
      return notifyListeners();
    }
    _part?.look();
  }

  /// The person does not want to show it after all.
  void decline() {
    if (_question == null) return;
    _question = null;
    _askedIn = null;
    notifyListeners();
  }

  /// The person agreed to the [question]. If the screen has changed since, the next one comes.
  /// Does nothing if rows had to be left out of it, because the call could get those later.
  void show() {
    final asked = _question;
    if (asked == null || _hiding > 0 || _isShowing) return;
    if (asked.lacksRows) return;
    if (!_isSameCall) return _withdraw();
    _part?.show(asked.picture.number);
    _awaitProof();
  }

  /// The person wants the call to see what comes now, on an empty screen.
  void showEmpty() {
    if (_question == null || _hiding > 0 || _isShowing) return;
    if (!_isSameCall) return _withdraw();
    _part?.showEmpty();
    _awaitProof();
  }

  /// The program shows that it agrees with a first picture. Nobody watches before that.
  void _awaitProof() {
    _question = null;
    _isShowing = true;
    _part?.askForPicture(PictureFor.call, whole: true);
    notifyListeners();
  }

  /// Takes back the question, and the answer to it if nothing went out yet.
  void _withdraw() {
    if (_askedIn == null) return;
    _askedIn = null;
    _question = null;
    _isWithdrawn = true;
    if (_isShowing) _hide();
    notifyListeners();
  }

  /// From now on, nothing of it goes to the call.
  void pause() {
    if (phase != OwnTerminalPhase.live && !_isShowing) return;
    if (phase == OwnTerminalPhase.live) {
      _wasJustSeen = _sender?.wasJustSeen ?? false;
      _phase = OwnTerminalPhase.paused;
    }
    _askedIn = null;
    _hide();
    notifyListeners();
  }

  void _hide() {
    _isShowing = false;
    _sender?.setLive(isLive: false);
    if (_part == null) return;
    _hiding++;
    _part?.hide();
  }

  /// Nobody else sees it any more. The person still has it.
  void stopSharing() {
    if (_share == null && !_isShowing) return;
    pause();
    _question = null;
    _askedIn = null;
    _endShare();
    if (phase == OwnTerminalPhase.paused) _phase = OwnTerminalPhase.private;
    notifyListeners();
  }

  /// Whether a program still runs in it, to ask before closing it. False if nothing says so
  /// soon.
  Future<bool> isBusy() {
    final part = _part;
    if (part == null) return Future.value(false);
    if (_busy == null) {
      _busy = Completer();
      part.askIfBusy();
    }
    return _busy!.future.timeout(
      const Duration(seconds: 1),
      onTimeout: () => false,
    );
  }

  /// Ends the shell, and everything with it.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _next?.cancel();
    _endShare();
    _part?.close();
    _part = null;
    screen.clear();
  }

  // What the call does

  /// We may be in another call now, or in none.
  void callChanged() {
    if (!_isSameCall) _withdraw();
  }

  /// The group of those who watch changed. Runs before the server hears of it.
  void shareChanged() {
    final share = _share;
    if (share == null) return;
    if (share.end case final end?) {
      _shareEnd = end;
      stopSharing();
      return;
    }
    _sender?.shareChanged();
    if (!_isClosed) notifyListeners();
  }

  void _endShare() {
    _sender?.close();
    _sender = null;
    final share = _share;
    _share = null;
    _left = TerminalLeft.nothing;
    share?.stop();
  }

  // What the program says

  void _hear(PartAnswer answer) {
    if (_isClosed) return;
    switch (answer) {
      case PartStarted():
        _phase = OwnTerminalPhase.private;
        notifyListeners();
      case PartPicture(:final what, :final bytes):
        final picture = _read(bytes: bytes);
        // The program is ours, so this can't be a mistake of someone else.
        if (picture == null) return _broke();
        _look(what, bytes, picture);
      case PartHidden(:final why):
        _hidden(why);
      case PartBusy(:final isBusy):
        _busy?.complete(isBusy);
        _busy = null;
      case PartEnded(:final why):
        _over(why);
    }
  }

  void _look(PictureFor what, Uint8List bytes, TerminalPicture picture) {
    switch (what) {
      case PictureFor.window:
        screen.add(picture);
        // A program that prints without end must not keep the processor busy with pictures.
        _next = Timer(_frame, () => _part?.askForPicture(PictureFor.window));
      case PictureFor.look:
        // One that was asked for before the call could see it is of no use any more.
        final channelId = _askedIn;
        if (phase == OwnTerminalPhase.live || _isShowing || channelId == null) {
          return;
        }
        if (!_isSameCall) return _withdraw();
        _question = TerminalQuestion(
          picture,
          channelId: channelId,
          hasChanged: _agreedBefore,
        );
        notifyListeners();
      case PictureFor.call:
        if (_hiding > 0) return;
        if (_isShowing) {
          if (!_isSameCall) return _withdraw();
          _isShowing = false;
          if (!_goLive()) return;
        }
        if (phase != OwnTerminalPhase.live) return;
        _sender?.take(bytes);
        if (picture.left.index > _left.index) {
          _left = picture.left;
          notifyListeners();
        }
    }
  }

  /// False if there is nobody to show it to.
  bool _goLive() {
    if (_share == null) {
      final share = _share = _startSharing();
      if (share == null) {
        _hide();
        _shareEnd = OwnShareEnd.failed;
        notifyListeners();
        return false;
      }
      _sender = _makeSender(
        share,
        ({required whole}) =>
            _part?.askForPicture(PictureFor.call, whole: whole),
        notifyListeners,
      );
    }
    _askedIn = null;
    _shareEnd = null;
    _wasJustSeen = false;
    _isOldTextBack = false;
    _phase = OwnTerminalPhase.live;
    _sender!.setLive(isLive: true);
    notifyListeners();
    return true;
  }

  void _hidden(WhyHidden why) {
    switch (why) {
      case WhyHidden.asked:
        if (_hiding > 0) _hiding--;
      case WhyHidden.oldText:
        _sender?.setLive(isLive: false);
        if (_isShowing) _askedIn = null;
        _isShowing = false;
        if (phase == OwnTerminalPhase.live) {
          _phase = OwnTerminalPhase.paused;
          _isOldTextBack = true;
        }
        notifyListeners();
      case WhyHidden.changed:
        if (!_isShowing) return;
        _isShowing = false;
        _agreedBefore = true;
        _part?.look();
        notifyListeners();
    }
  }

  void _broke() {
    final part = _part;
    _over(PartEnd.crashed);
    part?.close();
  }

  void _over(PartEnd why) {
    if (_end != null) return;
    _end = why;
    _next?.cancel();
    _part = null;
    _question = null;
    _isShowing = false;
    _phase = OwnTerminalPhase.ended;
    _busy?.complete(false);
    _busy = null;
    // The last picture may still be on its way out.
    final sender = _sender;
    if (sender == null) {
      _endShare();
    } else {
      unawaited(
        sender.finish().then((_) {
          _endShare();
          if (!_isClosed) notifyListeners();
        }),
      );
    }
    if (!_isClosed) notifyListeners();
  }
}
