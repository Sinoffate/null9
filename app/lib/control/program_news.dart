import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'commands.dart';
import 'programs.dart';

/// "Button box muted you". Who sees the screen of a streamer needs no names.
String deedInWords(ProgramDeed deed, {required bool hidesName}) =>
    '${hidesName ? 'A program' : deed.program.name} ${deed.text}';

/// Says in the call panel what a program just did, until something else changes that.
class ProgramNews extends StatefulWidget {
  const ProgramNews({super.key, required this.session});

  final Session session;

  static const lasts = Duration(minutes: 1);

  @override
  State<ProgramNews> createState() => _ProgramNewsState();
}

class _ProgramNewsState extends State<ProgramNews> {
  Programs? _programs;
  StreamSubscription<ProgramDeed>? _from;
  ProgramDeed? _deed;
  (bool, bool, bool, String?)? _then;
  Timer? _goes;

  CallService get _calls => widget.session.calls;
  (bool, bool, bool, String?) get _now => (
    _calls.state.value.isMuted,
    _calls.state.value.isDeafened,
    widget.session.pauseCard.covering.isOn,
    widget.session.callChannel?.id,
  );

  @override
  void initState() {
    super.initState();
    _calls.state.addListener(_onCall);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final programs = ProgramsScope.of(context);
    if (programs == _programs) return;
    _programs = programs;
    unawaited(_from?.cancel());
    _from = programs?.deeds.listen((deed) {
      _goes?.cancel();
      _goes = Timer(ProgramNews.lasts, _clear);
      _then = _now;
      setState(() => _deed = deed);
    });
  }

  void _onCall() {
    if (_deed != null && _now != _then) _clear();
  }

  void _clear() {
    _goes?.cancel();
    if (mounted) setState(() => _deed = null);
  }

  @override
  void dispose() {
    _goes?.cancel();
    unawaited(_from?.cancel());
    _calls.state.removeListener(_onCall);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final deed = _deed;
    if (deed == null) return const SizedBox.shrink();
    final palette = context.palette;
    return Row(
      spacing: 6,
      children: [
        Icon(
          switch (deed.command) {
            Command.mute => Icons.mic_off_outlined,
            Command.deafen => Icons.headset_off_outlined,
            Command.unmute || Command.joinOpen => Icons.mic_none,
            Command.cover => Icons.visibility_off_outlined,
            Command.uncover => Icons.visibility_outlined,
            Command.sound => Icons.play_arrow_outlined,
            _ => Icons.terminal,
          },
          size: 16,
          color: palette.listText,
        ),
        Expanded(
          child: Text(
            deedInWords(
              deed,
              hidesName: StreamerScope.maybeOf(context)?.isOn ?? false,
            ),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: palette.listText,
            ),
          ),
        ),
      ],
    );
  }
}
