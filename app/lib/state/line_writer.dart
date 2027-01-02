import 'package:flutter/widgets.dart';

import '../message_body/message_controller.dart';
import 'session.dart';
import 'timeline.dart';

/// Whether [text] is something to do, and not a message.
bool isCommand(String text) => text.startsWith('/');

/// The one line that writes to whichever text channel is open, and takes commands.
///
/// Each channel keeps what was begun there, so that nothing is sent to another one.
class LineWriter {
  LineWriter(this._session, {this._isChannelShown = true}) {
    _session.addListener(_follow);
    text.addListener(_keep);
    _follow();
  }

  final Session _session;
  late final text = MessageController(triesLater: () => _session.triesLater);
  final focus = FocusNode();
  Timeline? _timeline;
  bool _wasCommand = false;

  /// Whether the open text channel is on screen. Without it the line takes commands only,
  /// so that nothing goes to a channel that the person isn't looking at.
  bool get isChannelShown => _isChannelShown;
  bool _isChannelShown;
  set isChannelShown(bool value) {
    if (value == _isChannelShown) return;
    _isChannelShown = value;
    _follow();
  }

  /// What was begun in the channel on screen before a command stood in place of it.
  String get begun => isCommand(text.text) ? _timeline?.draft ?? '' : '';

  void _follow() {
    final next = _isChannelShown ? _session.timeline : null;
    if (identical(next, _timeline)) return;
    if (_timeline case final old?) _session.typing.stopped(old);
    // First, or the old one would keep the text of the new one.
    _timeline = next;
    if (!isCommand(text.text)) text.text = next?.draft ?? '';
  }

  void _keep() {
    final wasCommand = _wasCommand;
    _wasCommand = isCommand(text.text);
    if (_wasCommand) return;
    final begun = _timeline?.draft ?? '';
    if (wasCommand && text.text.isEmpty && begun.isNotEmpty) {
      // The command stood in place of it.
      text.value = TextEditingValue(
        text: begun,
        selection: TextSelection.collapsed(offset: begun.length),
      );
      return;
    }
    _timeline?.draft = text.text;
  }

  void dispose() {
    _session.removeListener(_follow);
    if (_timeline case final open?) _session.typing.stopped(open);
    text.dispose();
    focus.dispose();
  }
}
