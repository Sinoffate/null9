import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/call_service.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'invite_links.dart';

/// Asks someone who is signed in what to do with an invite from a link. Nothing is sent
/// before they answer. Without a session, the welcome screen takes it instead.
class InviteQuestion extends StatefulWidget {
  const InviteQuestion({
    super.key,
    required this.links,
    required this.session,
    required this.child,
  });

  final InviteLinks links;
  final Session session;
  final Widget child;

  @override
  State<InviteQuestion> createState() => _InviteQuestionState();
}

class _InviteQuestionState extends State<InviteQuestion> {
  bool _isAsking = false;
  Timer? _afterCall;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _note;

  @override
  void initState() {
    super.initState();
    widget.links.addListener(_ask);
    widget.session.calls.state.addListener(_onCall);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    widget.links.removeListener(_ask);
    widget.session.calls.state.removeListener(_onCall);
    _afterCall?.cancel();
    super.dispose();
  }

  bool get _isInCall =>
      widget.session.calls.state.value.phase != CallPhase.idle;

  /// An invite that waited for the end of a call is next. Changing to another channel ends a
  /// call too, so this waits a moment.
  void _onCall() {
    _afterCall?.cancel();
    if (!_isInCall) _afterCall = Timer(const Duration(seconds: 2), _ask);
  }

  /// One at a time. The newest of those that came in between is next.
  Future<void> _ask({bool lookNow = false}) async {
    if (_isAsking || !mounted || !widget.links.hasInvite) return;
    // A window over a call would be in the way of its buttons.
    if (_isInCall && !lookNow) {
      final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
      final note = _note = messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 30),
          persist: false,
          showCloseIcon: true,
          content: const Text('You opened an invite. It can wait.'),
          action: SnackBarAction(
            label: 'Look at it',
            onPressed: () => _ask(lookNow: true),
          ),
        ),
      );
      unawaited(
        note.closed.then((_) {
          if (_note == note) _note = null;
        }),
      );
      return;
    }
    _note?.close();
    _note = null;
    _isAsking = true;
    while (mounted) {
      final invite = widget.links.take();
      if (invite == null) break;
      await showDialog<void>(
        context: context,
        builder: (_) => _InviteDialog(invite: invite, session: widget.session),
      );
    }
    _isAsking = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog({required this.invite, required this.session});

  final Invitation invite;
  final Session session;

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  bool _isBusy = false;
  String? _problem;

  Future<void> _use() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.acceptInvite(widget.invite.code);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final address = widget.invite.address;
    final isHere = address == widget.session.address;
    final isHidden = StreamerScope.hidesDetails(context);
    return AlertDialog(
      title: const Text('Join this server?'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            InviteAddress(
              isHidden
                  ? (isHere ? 'Your own address' : 'Another address')
                  : '$address',
            ),
            Text(
              isHere
                  ? 'You are signed in there already.'
                  : 'You are signed in somewhere else. To use the invite, copy it, '
                        'sign out, and choose "I have an invite".',
            ),
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Not now'),
        ),
        if (isHere)
          FilledButton(
            onPressed: _isBusy ? null : _use,
            child: const Text('Go on'),
          )
        else
          FilledButton(
            onPressed: () {
              unawaited(
                Clipboard.setData(ClipboardData(text: '${widget.invite}')),
              );
              Navigator.pop(context);
            },
            child: const Text('Copy invite'),
          ),
      ],
    );
  }
}

/// The address from a link, with a neutral sign, because nothing is known about that server
/// before the person goes on.
class InviteAddress extends StatelessWidget {
  const InviteAddress(
    this.address, {
    super.key,
    this.about = 'The address in the invite',
  });

  final String address;
  final String about;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      spacing: 14,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.dns_outlined, color: palette.text),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                address,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(about, style: TextStyle(color: palette.muted)),
            ],
          ),
        ),
      ],
    );
  }
}
