import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../certificates/card_order.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'browser_trip.dart';
import 'login_parts.dart';
import 'models.dart';

/// Shows [child], or while the login service can't confirm the sign-in, that the server is
/// paused. What someone wrote in [child] stays there.
class PausedCover extends StatefulWidget {
  const PausedCover({
    super.key,
    required this.app,
    required this.session,
    required this.child,
  });

  final AppModel app;
  final Session session;
  final Widget child;

  @override
  State<PausedCover> createState() => _PausedCoverState();
}

class _PausedCoverState extends State<PausedCover> {
  Session get _session => widget.session;
  late bool _isPaused = _session.isResting;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSession);
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    if (_session.isResting == _isPaused || !mounted) return;
    setState(() => _isPaused = _session.isResting);
    if (_isPaused) {
      // What is open there needs the server.
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('You are back on ${_nameOf(_session)}.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Visibility(visible: !_isPaused, maintainState: true, child: widget.child),
      if (_isPaused) _Paused(app: widget.app, session: _session),
    ],
  );
}

/// The host chose it, so it can't be taken for the login service.
String _nameOf(Session session) => session.server?.name ?? 'the server';

class _Paused extends StatefulWidget {
  const _Paused({required this.app, required this.session});

  final AppModel app;
  final Session session;

  @override
  State<_Paused> createState() => _PausedState();
}

class _PausedState extends State<_Paused> {
  bool _isBusy = false;
  String? _problem;
  LoginTrouble? _trouble;

  Future<void> _signIn() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
      _trouble = null;
    });
    final session = widget.session;
    final browser = session.loginBrowser;
    LoginService? service;
    try {
      service = (await session.api.about()).loginService;
      if (!mounted) return;
      if (service == null || browser == null) {
        throw const TripException(TripProblem.badAddress);
      }
      final login = await goThroughBrowser(
        context,
        service: service,
        server: session.address,
        start: () => BrowserTrip.start(
          browser: browser,
          server: session.address,
          service: service!,
          begin: session.api.startLogin,
        ),
      );
      if (login != null && mounted) {
        final inHand = LoginInHand(login);
        await withSecondStep(
          context,
          server: session.address,
          purpose: CardPurpose.signIn,
          action: (proof) =>
              inHand.use((login) => session.signInAgain(login, proof: proof)),
        );
      }
    } on Exception catch (error) {
      if (!mounted) return;
      _trouble = troubleOf(error, nameOfLogin(context, service));
      if (_trouble == null) _problem = '$error';
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                spacing: 16,
                children: [
                  const Icon(Icons.schedule, size: 40),
                  PageHeading(
                    '${_capital(_nameOf(widget.session))} is paused for you',
                    size: 24,
                    takesFocus: true,
                  ),
                  const Text(
                    "Your login service can't confirm your sign-in right now. "
                    'Null9 asks it again by itself, and you go on where you '
                    'were.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, height: 1.5),
                  ),
                  Text(
                    "What you wrote and didn't send is still here. You don't "
                    'get notifications from this server until then.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      color: palette.muted,
                    ),
                  ),
                  if (_trouble case final trouble?) LoginNote(trouble),
                  if (_problem case final problem?) Problem(problem),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.language),
                        label: const Text('Sign in again'),
                        onPressed: _isBusy ? null : _signIn,
                      ),
                      TextButton(
                        onPressed: _isBusy
                            ? null
                            : () => unawaited(widget.app.signOut()),
                        child: const Text('Sign out'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _capital(String name) =>
      name == 'the server' ? 'The server' : name;
}

/// Says ahead that the server will pause.
class RestsSoon extends StatelessWidget {
  const RestsSoon({
    super.key,
    required this.at,
    required this.isInCall,
    required this.onDismiss,
  });

  final DateTime at;
  final bool isInCall;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Note(
    icon: Icons.schedule,
    title: 'This server pauses for you at ${timeOf(context, at.toLocal())}.',
    text:
        "Your login service can't confirm your sign-in. "
        '${isInCall ? 'Your call ends then too. ' : ''}'
        'If it works again before, this goes away.',
    action: Careful(
      child: OutlinedButton(
        onPressed: onDismiss,
        child: const Text('All right'),
      ),
    ),
  );
}
