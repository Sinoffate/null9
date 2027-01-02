import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// What the program of a terminal says.
sealed class PartAnswer {
  const PartAnswer();
}

/// The shell runs.
class PartStarted extends PartAnswer {
  const PartStarted();
}

/// What a picture is for.
enum PictureFor {
  /// The window of the person who shares.
  window,

  /// Everyone else.
  call,

  /// For the person who shares, so that they can agree to it. It must never go to the call.
  look,
}

/// A picture, not checked yet.
class PartPicture extends PartAnswer {
  const PartPicture(this.what, this.bytes);

  final PictureFor what;
  final Uint8List bytes;
}

/// Why the call may see no more of the terminal.
enum WhyHidden {
  /// We asked for it.
  asked,

  /// Text from a pause is back, which the person never agreed to.
  oldText,

  /// The screen is not the one any more that the person agreed to.
  changed,
}

class PartHidden extends PartAnswer {
  const PartHidden(this.why);

  final WhyHidden why;
}

/// Whether something runs in the shell.
class PartBusy extends PartAnswer {
  const PartBusy({required this.isBusy});

  final bool isBusy;
}

/// Why a terminal ended.
enum PartEnd {
  /// The shell ended by itself.
  shell,

  /// Null9 runs as an administrator.
  administrator,

  /// The shell could not be started.
  noShell,

  /// It did not understand us.
  command,

  /// It ended without a word, said something that makes no sense, or we ended it.
  crashed,
}

/// The last one. It always comes, and only once.
class PartEnded extends PartAnswer {
  const PartEnded(this.why);

  final PartEnd why;
}

/// A key without a character.
enum TerminalKeyName {
  enter,
  tab,
  backspace,
  escape,
  up,
  down,
  right,
  left,
  home,
  end,
  insert,
  delete,
  pageUp('page_up'),
  pageDown('page_down');

  const TerminalKeyName([this._text]);

  final String? _text;
}

/// A key that the person pressed in their own terminal.
class TerminalKey {
  const TerminalKey(
    TerminalKeyName this._name, {
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
  });

  /// A key with a character, when Ctrl or Alt is held.
  const TerminalKey.char(
    String this._name, {
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
  });

  /// F1 to F12.
  const TerminalKey.f(
    int this._name, {
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
  });

  final Object _name;
  final bool ctrl;
  final bool alt;
  final bool shift;

  Map<String, Object?> toJson() => {
    'name': switch (_name) {
      final TerminalKeyName name => name._text ?? name.name,
      final String char => {'char': char},
      final number => {'f': number},
    },
    if (ctrl) 'ctrl': true,
    if (alt) 'alt': true,
    if (shift) 'shift': true,
  };
}

/// The program that runs a shell for a shared terminal, and what we say to it. See
/// `app/terminal_part/README.md`. We treat what it says like something from a stranger.
class TerminalPart {
  /// Takes over a program that has just started. [_onAnswer] gets everything it says, at once
  /// and in order.
  TerminalPart(this._program, this._onAnswer) {
    // It can end while we write.
    _program.stdin.done.ignore();
    _program.stderr.drain<void>().ignore();
    final isSilent = Completer<void>();
    _program.stdout.listen(_hear, onDone: isSilent.complete);
    // Its last words can arrive after its end. A program in the shell could keep the pipe
    // open for longer.
    unawaited(
      _program.exitCode.then((_) async {
        await isSilent.future.timeout(_lastWords, onTimeout: () {});
        _finish(PartEnd.crashed);
      }),
    );
  }

  /// Where the program is, next to the app itself. We never look for it anywhere else.
  /// Null where the app comes without it.
  static String? installed() {
    if (!Platform.isLinux && !Platform.isWindows) return null;
    final name = Platform.isWindows ? 'null9-terminal.exe' : 'null9-terminal';
    final program = File(
      '${File(Platform.resolvedExecutable).parent.path}/$name',
    );
    return program.existsSync() ? program.path : null;
  }

  /// Starts [program], which belongs to the app. The person's shell gets our environment, but
  /// nothing that is about Null9.
  static Future<TerminalPart> start(
    String program,
    void Function(PartAnswer answer) onAnswer,
  ) async => TerminalPart(
    await Process.start(
      program,
      const [],
      environment: environmentFrom(Platform.environment),
      includeParentEnvironment: false,
    ),
    onAnswer,
  );

  static Map<String, String> environmentFrom(Map<String, String> ours) => {
    for (final MapEntry(key: name, :value) in ours.entries)
      if (!name.toUpperCase().startsWith('NULL9_')) name: value,
  };

  /// The largest picture.
  static const _longest = 60 * 1024;

  /// How long the shell gets to end. The program itself ends it by force after 2 seconds.
  static const _goodbye = Duration(seconds: 4);
  static const _lastWords = Duration(seconds: 1);

  final Process _program;
  final void Function(PartAnswer answer) _onAnswer;
  final _head = Uint8List(5);
  int _headLength = 0;
  Uint8List _body = Uint8List(0);
  int _bodyLength = 0;
  Timer? _leaving;
  bool _isOver = false;

  /// Starts the shell. This comes first, and only once.
  void begin(int columns, int rows) => _say({
    'start': {'columns': columns, 'rows': rows},
  });

  void resize(int columns, int rows) => _say({
    'size': {'columns': columns, 'rows': rows},
  });

  void press(TerminalKey key) => _say({'key': key});

  /// Typed text without control characters.
  void type(String text) => _say({'text': text});
  void paste(String text) => _say({'paste': text});

  /// Asks for one picture, as soon as there is something new. A [whole] one has every row and
  /// comes at once.
  void askForPicture(PictureFor side, {bool whole = false}) => _say({
    'picture': {'for': side.name, if (whole) 'whole': true},
  });

  /// Asks for a picture of what the call would see.
  void look() => _say('look');

  /// The call may see the screen from now on, if it still is the one with this number.
  void show(int number) => _say({
    'show': {'looked_at': number},
  });

  /// Empties the screen, and lets the call see what comes.
  void showEmpty() => _say({'show': 'empty'});
  void hide() => _say('hide');
  void askIfBusy() => _say('busy');

  /// Ends the shell, and then the program.
  void close() {
    if (_isOver || _leaving != null) return;
    _leaving = Timer(_goodbye, _kill);
    unawaited(_program.stdin.close().catchError((_) {}));
  }

  void _say(Object command) {
    if (_isOver || _leaving != null) return;
    _program.stdin.writeln(jsonEncode(command));
  }

  void _hear(List<int> bytes) {
    var i = 0;
    while (i < bytes.length && !_isOver) {
      if (_headLength < _head.length) {
        _head[_headLength++] = bytes[i++];
        if (_headLength < _head.length) continue;
        final length = ByteData.sublistView(_head).getUint32(1, Endian.little);
        final isRight = switch (_head[0]) {
          0 => length == 0,
          3 || 4 || 5 => length == 1,
          1 || 2 || 6 => length > 0 && length <= _longest,
          _ => false,
        };
        if (!isRight) return _kill();
        _body = Uint8List(length);
        _bodyLength = 0;
      }
      final count = min(bytes.length - i, _body.length - _bodyLength);
      _body.setRange(_bodyLength, _bodyLength + count, bytes, i);
      _bodyLength += count;
      i += count;
      if (_bodyLength < _body.length) return;
      _headLength = 0;
      if (!_understand(_head[0], _body)) return _kill();
    }
  }

  /// Takes in one answer. False if it makes no sense.
  bool _understand(int kind, Uint8List body) {
    T? one<T>(List<T> values) => values.elementAtOrNull(body.single);
    final PartAnswer? answer;
    switch (kind) {
      case 0:
        answer = const PartStarted();
      case 1:
        answer = PartPicture(PictureFor.window, body);
      case 2:
        answer = PartPicture(PictureFor.call, body);
      case 3:
        final why = one(WhyHidden.values);
        answer = why == null ? null : PartHidden(why);
      case 4:
        answer = switch (body.single) {
          0 => const PartBusy(isBusy: false),
          1 => const PartBusy(isBusy: true),
          _ => null,
        };
      case 5:
        // It can't know that it crashed.
        final why = one(PartEnd.values);
        if (why == null || why == PartEnd.crashed) return false;
        _finish(why);
        // It ends by itself now, but we make sure.
        _leaving ??= Timer(_goodbye, _kill);
        return true;
      default:
        answer = PartPicture(PictureFor.look, body);
    }
    if (answer == null) return false;
    _onAnswer(answer);
    return true;
  }

  /// Ends the program at once, whatever it is doing. The shell ends with it.
  void _kill() {
    _leaving?.cancel();
    _program.kill(ProcessSignal.sigkill);
    _finish(PartEnd.crashed);
  }

  /// What the program does after this counts for nothing.
  void _finish(PartEnd why) {
    if (_isOver) {
      _leaving?.cancel();
      return;
    }
    _isOver = true;
    _leaving?.cancel();
    _leaving = null;
    _onAnswer(PartEnded(why));
  }
}
