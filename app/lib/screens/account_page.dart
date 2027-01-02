import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/host_info.dart';
import '../api/null9_api.dart';
import '../own_login/signing_in.dart';
import '../profiles/profile_editor.dart';
import '../quotes/quote_setting.dart';
import '../reports/sent_reports_page.dart';
import '../sounds/join_sound_editor.dart';
import '../state/session.dart';
import '../stats/stats_setting.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../two_factor/two_factor_section.dart';
import 'delete_account.dart';
import 'host_panel.dart';
import 'parts.dart';
import 'voice_pages.dart';

/// The person's account, who runs the server it is on, and the way to delete it.
class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.session, required this.settings});

  final Session session;
  final Settings settings;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  bool _isDeleting = false;
  bool _isInReports = false;
  HostInfo? _host;
  bool _hasFailed = false;
  late final StreamSubscription<void> _reconnections;

  @override
  void initState() {
    super.initState();
    _reconnections = widget.session.reconnections.listen((_) => _loadHost());
    unawaited(_loadHost());
  }

  @override
  void dispose() {
    unawaited(_reconnections.cancel());
    super.dispose();
  }

  Future<void> _loadHost() async {
    setState(() => _hasFailed = false);
    try {
      _host = await widget.session.api.about();
    } on ApiException {
      _hasFailed = true;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_isInReports) {
      return SentReportsPage(
        session: widget.session,
        onBack: () => setState(() => _isInReports = false),
      );
    }
    final account = widget.session.account;
    final voice = VoiceScope.of(context);
    final muted = TextStyle(fontSize: 16, color: context.palette.muted);
    final children = _isDeleting
        ? [
            DeleteAccount(
              session: widget.session,
              onCancel: () => setState(() => _isDeleting = false),
            ),
          ]
        : [
            const PageHeading('Your profile'),
            Text(
              StreamerScope.hidesDetails(context)
                  ? 'Streamer mode hides your username and the address.'
                  : '${account.username} on ${widget.session.address}',
              style: muted,
            ),
            const SizedBox(height: 16),
            ProfileEditor(session: widget.session),
            const SizedBox(height: 28),
            JoinSoundEditor(
              session: widget.session,
              volume: voice.settings.joinSounds,
              speakerId: voice.speakerForSounds,
            ),
            const SizedBox(height: 28),
            SigningIn(session: widget.session, service: _host?.loginService),
            QuoteSetting(session: widget.session),
            StatsSetting(session: widget.session),
            TwoFactorSection(session: widget.session),
            const SizedBox(height: 28),
            const PageHeading('About this server'),
            const SizedBox(height: 12),
            if (_host case final host?)
              HostPanel(info: host)
            else if (_hasFailed)
              Note(
                text: 'Could not reach the server',
                action: OutlinedButton(
                  onPressed: _loadHost,
                  child: const Text('Try again'),
                ),
              )
            else
              Text('Loading…', style: muted),
            if (widget.session.triesNext) ...[
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  onPressed: () => setState(() => _isInReports = true),
                  child: const Text('Reports you sent'),
                ),
              ),
            ],
            const SizedBox(height: 20),
            ListenableBuilder(
              listenable: widget.settings,
              builder: (context, _) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show others when you are typing'),
                subtitle: const Text(
                  'People who can read the channel see your name while you '
                  'type, but never the text. This is for this device only.',
                ),
                value: widget.settings.sharesTyping,
                onChanged: (isOn) => widget.settings.sharesTyping = isOn,
              ),
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: widget.settings,
              builder: (context, _) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use the same settings on all your devices'),
                subtitle: const Text(
                  'Your look, your themes, closed channel groups and the like '
                  'follow your account, and whoever runs the server could read '
                  'them. Microphone, hotkeys and privacy choices stay on each '
                  'device. Turn this off to leave this device out.',
                ),
                value: widget.settings.sharesSettings,
                onChanged: (isOn) => widget.settings.sharesSettings = isOn,
              ),
            ),
            const SizedBox(height: 24),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton(
                onPressed: () => setState(() => _isDeleting = true),
                child: const Text('Delete account'),
              ),
            ),
          ];
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Material(
          type: MaterialType.transparency,
          child: ListView(
            // Starts at the top when the way to delete the account opens.
            key: ValueKey(_isDeleting),
            padding: context.palette.page(top: 12),
            children: children,
          ),
        ),
      ),
    );
  }
}
