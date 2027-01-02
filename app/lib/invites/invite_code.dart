import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../keep_light/waiting.dart';
import '../permissions/models.dart' show Invite;
import '../permissions/timeouts.dart' show momentText;
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import '../two_factor/qr_picture.dart';

Future<void> showInviteCode(
  BuildContext context,
  Session session,
  String code,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Invite someone'),
    scrollable: true,
    content: SizedBox(
      width: 520,
      child: InviteCode(session: session, code: code),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  ),
);

/// An invite to the server on screen, as a picture for the camera of a phone, and as a link.
/// It goes away as soon as the invite is used up or has ended, so that nobody tries a dead
/// one.
class InviteCode extends StatefulWidget {
  const InviteCode({
    super.key,
    required this.session,
    required this.code,
    this.onAnother,
  });

  final Session session;
  final String code;

  /// Null where no other one can be made.
  final VoidCallback? onAnother;

  @override
  State<InviteCode> createState() => _InviteCodeState();
}

enum _Fate { works, used, ended }

class _InviteCodeState extends State<InviteCode> {
  late final String _serverId;
  late Object _seen;

  /// Null until the server answered.
  bool? _hasPage;
  Invite? _invite;
  _Fate _fate = _Fate.works;
  Timer? _end;

  /// Changes when someone joins, and with other news of the server.
  Object get _now => (widget.session.server?.seq, widget.session.membersState);

  Invitation get _invitation => Invitation(widget.session.address, widget.code);

  @override
  void initState() {
    super.initState();
    _serverId = widget.session.serverId!;
    _seen = _now;
    widget.session.addListener(_follow);
    unawaited(_look());
    unawaited(_lookForPage());
  }

  @override
  void dispose() {
    widget.session.removeListener(_follow);
    _end?.cancel();
    super.dispose();
  }

  void _follow() {
    final now = _now;
    if (widget.session.serverId != _serverId || now == _seen) return;
    _seen = now;
    unawaited(_look());
  }

  Future<void> _look() async {
    final List<Invite> invites;
    try {
      invites = await widget.session.api.permissions.invites(_serverId);
    } on ApiException {
      // It is asked again with the next news.
      return;
    }
    if (!mounted) return;
    final invite = invites
        .where((invite) => invite.code == widget.code)
        .firstOrNull;
    setState(() {
      _invite = invite;
      _fate = switch (invite) {
        // The server leaves out those that ended or were deleted.
        null => _Fate.ended,
        Invite(:final uses, :final maxUses) when uses >= maxUses => _Fate.used,
        Invite(isUsable: false) => _Fate.ended,
        _ => _Fate.works,
      };
    });
    _end?.cancel();
    if (invite != null && _fate == _Fate.works) {
      _end = Timer(invite.expiresAt.difference(DateTime.now()), () {
        setState(() => _fate = _Fate.ended);
      });
    }
  }

  Future<void> _lookForPage() async {
    final hasPage = await widget.session.api.hasInvitePage();
    if (mounted) setState(() => _hasPage = hasPage);
  }

  Future<void> _copy(String text) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: text));
    messenger?.showSnackBar(const SnackBar(content: Text('Invite copied.')));
  }

  static String _people(int count) => count == 1 ? '1 person' : '$count people';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(color: palette.muted);
    final another = widget.onAnother;
    if (_fate != _Fate.works) {
      final isUsed = _fate == _Fate.used;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Icon(
            isUsed ? Icons.check_circle_outline : Icons.schedule,
            size: 48,
            color: palette.muted,
          ),
          Semantics(
            liveRegion: true,
            child: Text(
              isUsed ? 'This invite is used up' : 'This invite no longer works',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            isUsed
                ? 'Everyone it was for has joined.'
                : 'Its time is over, or someone deleted it.',
            textAlign: TextAlign.center,
            style: muted,
          ),
          if (another != null)
            Center(
              child: FilledButton(
                onPressed: another,
                child: const Text('Make another'),
              ),
            ),
        ],
      );
    }
    final hasPage = _hasPage;
    if (hasPage == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: WaitingRing()),
      );
    }
    // An older server has no page to open.
    final text = hasPage ? _invitation.link : '$_invitation';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        Covered(
          what: 'Your invite',
          child: Column(
            key: ValueKey(text),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              if (hasPage)
                QrPicture(text, label: 'Picture code of the invite', size: 224),
              SelectableText(
                text,
                style: const TextStyle(
                  fontFamily: Palette.codeFont,
                  fontSize: 16,
                ),
              ),
            ],
          ),
        ),
        Text(
          hasPage
              ? "Point a phone's camera at the code, or send the link. It opens a "
                    'page of this server, with Null9 to download and a button to '
                    'join.'
              : 'This server has no picture codes yet. They come when whoever runs '
                    'it installs an update.',
        ),
        if (_invite case final invite?)
          Text(
            'It works for ${_people(invite.maxUses - invite.uses)}, and ends: '
            '${momentText(context, invite.expiresAt)}',
          ),
        Text(
          'Anyone who has this can join, so show it only to those you mean.',
          style: muted,
        ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton(
              onPressed: () => _copy(text),
              child: Text(hasPage ? 'Copy link' : 'Copy invite'),
            ),
            if (another != null)
              OutlinedButton(
                onPressed: another,
                child: const Text('Make another'),
              ),
          ],
        ),
      ],
    );
  }
}
