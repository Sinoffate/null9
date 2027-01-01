import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'browser_trip.dart';
import 'login_parts.dart';
import 'models.dart';

/// What shows that it is the person, as far as they have got with that.
class IdentityController extends ChangeNotifier {
  IdentityController({required this.isTied});

  /// Whether the account has no password, and signs in at the login service instead.
  final bool isTied;
  final password = TextEditingController();

  /// As long as the server waits for the last button.
  static const _counts = Duration(minutes: 5);

  FinishedLogin? _login;
  DateTime? _until;
  Timer? _end;
  bool _isOver = false;

  /// Until when the fresh sign-in counts.
  DateTime? get until => _until;

  /// Whether one counted, and no longer does.
  bool get isOver => _isOver;

  bool get isReady => !isTied || _login != null;

  /// Only once [isReady].
  Identity get identity => switch (_login) {
    final login? => FreshSignIn(login),
    null => Password(password.text),
  };

  /// The server took the ticket of [login].
  void confirmed(FinishedLogin login) {
    _login = login.withoutTicket;
    _until = DateTime.now().add(_counts);
    _isOver = false;
    _end?.cancel();
    _end = Timer(_counts, expire);
    notifyListeners();
  }

  /// Nothing that was given so far counts any more.
  void expire() {
    _end?.cancel();
    password.clear();
    if (_login == null) return;
    _login = null;
    _isOver = true;
    notifyListeners();
  }

  /// To hear what the server says about it.
  void heard(ApiException error) {
    if (error.problem case ApiProblem.loginNeeded || ApiProblem.loginOver) {
      expire();
    }
  }

  @override
  void dispose() {
    _end?.cancel();
    password.dispose();
    super.dispose();
  }
}

/// Where a serious step asks who the person is: for the password, or for a fresh sign-in at
/// the login service if the account is tied to it.
class IdentityField extends StatefulWidget {
  const IdentityField({
    super.key,
    required this.session,
    required this.controller,
    required this.aim,
    this.isEnabled = true,
    this.autofocus = false,
    this.onSubmitted,
  });

  final Session session;
  final IdentityController controller;
  final LoginAim aim;
  final bool isEnabled;
  final bool autofocus;
  final VoidCallback? onSubmitted;

  @override
  State<IdentityField> createState() => _IdentityFieldState();
}

class _IdentityFieldState extends State<IdentityField> {
  final _confirmed = FocusNode(skipTraversal: true);
  BrowserTrip? _trip;
  LoginService? _service;
  bool _isBusy = false;
  LoginTrouble? _trouble;

  IdentityController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    if (_controller.isTied) unawaited(_look());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _trip?.dispose();
    _confirmed.dispose();
    super.dispose();
  }

  /// Only for its name.
  Future<void> _look() async {
    try {
      final service = (await widget.session.api.about()).loginService;
      if (mounted) setState(() => _service = service);
    } on ApiException {
      // Asked again with the button.
    }
  }

  Future<void> _confirm() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _trouble = null;
    });
    final session = widget.session;
    final api = session.api;
    final aim = widget.aim;
    try {
      final service = _service ??= (await api.about()).loginService;
      if (!mounted) return;
      final browser = session.loginBrowser;
      if (service == null || browser == null) {
        throw const TripException(TripProblem.badAddress);
      }
      final trip = await BrowserTrip.start(
        browser: browser,
        server: session.address,
        service: service,
        begin: (secretHash, back) => api.startOwnLogin(secretHash, back, aim),
      );
      if (!mounted) return trip.dispose();
      setState(() => _trip = trip);
      final login = await trip.back;
      if (!mounted) return;
      if (login != null) {
        await api.confirmLogin(login, aim);
        if (!mounted) return;
        _controller.confirmed(login);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _confirmed.requestFocus();
        });
      }
    } on Exception catch (error) {
      if (!mounted) return;
      _trouble = _explain(error);
    } finally {
      _trip?.dispose();
      _trip = null;
      _isBusy = false;
    }
    if (mounted) setState(() {});
  }

  LoginTrouble _explain(Exception error) {
    final name = nameOfLogin(context, _service);
    return switch (error) {
      ApiException(problem: ApiProblem.someoneElse) => (
        icon: Icons.warning_amber_rounded,
        title: 'That was another login.',
        text:
            'This account is tied to a different person at $name. Sign in there '
            'as yourself.',
      ),
      ApiException(problem: ApiProblem.loginDown) => (
        icon: Icons.warning_amber_rounded,
        title: "Your login service doesn't answer.",
        text:
            'You can go on once it is back. Is it urgent? The person who runs '
            'the server can do it for you.',
      ),
      ApiException(problem: ApiProblem.tooFast) => (
        icon: Icons.schedule,
        title: 'Too many tries.',
        text: 'Wait an hour, then try again.',
      ),
      _ =>
        troubleOf(error, name, nothing: 'Nothing has changed.') ??
            (
              icon: Icons.warning_amber_rounded,
              title: "That didn't work.",
              text: '$error',
            ),
    };
  }

  /// What the page in the browser says too.
  String get _step => switch (widget.aim) {
    LoginAim.deleteAccount => 'deleting your account',
    LoginAim.updateServer => 'updating the server',
    LoginAim.startOver => 'starting over with private messages',
    LoginAim.changeSecondStep => 'changing your two-factor sign-in',
    LoginAim.tie => 'tying your account',
  };

  @override
  Widget build(BuildContext context) {
    if (!_controller.isTied) {
      return LabelledField(
        label: 'Password',
        controller: _controller.password,
        isEnabled: widget.isEnabled,
        isSecret: true,
        autofocus: widget.autofocus,
        autofillHints: const [AutofillHints.password],
        onSubmitted: widget.onSubmitted,
      );
    }
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: _content(context),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    Widget title(String text, {IconData? icon}) => Row(
      spacing: 8,
      children: [
        if (icon != null) Icon(icon, size: 20),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
    final confirm = FilledButton.icon(
      icon: const Icon(Icons.open_in_new),
      label: Text(_isBusy ? 'One moment…' : 'Confirm in the browser'),
      onPressed: _isBusy || !widget.isEnabled ? null : _confirm,
    );
    if (_controller.until case final until? when _controller.isReady) {
      return [
        Focus(
          focusNode: _confirmed,
          child: Semantics(
            liveRegion: true,
            container: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                title('It is you', icon: Icons.check_circle_outline),
                Muted(
                  'This counts for $_step, on this device, until '
                  '${timeOf(context, until)}.',
                ),
              ],
            ),
          ),
        ),
      ];
    }
    if (_trip case final trip?) {
      return [
        title('Go on in your browser'),
        Muted(
          'The page there says that this is for $_step. If it says something '
          'else, close it.',
        ),
        ListenableBuilder(
          listenable: trip,
          builder: (_, _) =>
              trip.hasNoBrowser ? NoBrowser(trip: trip) : const SizedBox(),
        ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(onPressed: trip.cancel, child: const Text('Stop')),
            OutlinedButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open it again'),
              onPressed: trip.open,
            ),
          ],
        ),
      ];
    }
    return [
      if (_trouble case final trouble?)
        LoginNote(trouble)
      else if (_controller.isOver)
        const LoginNote((
          icon: Icons.schedule,
          title: 'The time is up.',
          text: 'Confirm once more. Nothing has changed.',
        ))
      else ...[
        title('First, confirm that it is you'),
        Muted(
          'This account has no Null9 password. So you sign in at '
          '${nameOfLogin(context, _service)} once more. It may ask for your '
          'password again, even if you signed in today.',
        ),
      ],
      confirm,
    ];
  }
}
