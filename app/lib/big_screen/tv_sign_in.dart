import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../screens/parts.dart';
import '../state/app_model.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'big_field.dart';
import 'big_screen.dart';
import 'big_shell.dart';
import 'big_side.dart';
import 'pick.dart';

/// Signing in with the remote of a TV. It leads only to an account that exists. Everything else
/// is easier on a phone or a computer, and the normal view has it too.
class TvSignIn extends StatefulWidget {
  const TvSignIn({super.key, required this.app, required this.settings});

  final AppModel app;
  final Settings settings;

  @override
  State<TvSignIn> createState() => _TvSignInState();
}

class _TvSignInState extends State<TvSignIn> {
  final _address = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();

  final _addressNode = FocusNode();
  final _usernameNode = FocusNode();
  final _passwordNode = FocusNode();
  final _codeNode = FocusNode();
  final _signInNode = FocusNode();
  final _normalNode = FocusNode();

  final _fields = List.generate(4, (_) => GlobalKey<BigFieldState>());

  /// The field that the keyboard is open for.
  int? _writing;

  /// Whether the password was right, and the account wants a second step.
  var _isSecond = false;
  SecondStep? _asked;
  var _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    for (final one in [_address, _username, _password, _code]) {
      one.addListener(_onText);
    }
  }

  void _onText() => setState(() {});

  @override
  void dispose() {
    for (final one in [_address, _username, _password, _code]) {
      one.dispose();
    }
    for (final one in [
      _addressNode,
      _usernameNode,
      _passwordNode,
      _codeNode,
      _signInNode,
      _normalNode,
    ]) {
      one.dispose();
    }
    super.dispose();
  }

  bool get _isReady =>
      !_isBusy &&
      (_isSecond
          ? _code.text.trim().isNotEmpty
          : _address.text.trim().isNotEmpty &&
                _username.text.trim().isNotEmpty &&
                _password.text.isNotEmpty);

  Future<void> _signIn() async {
    if (!_isReady) return;
    final wasSecond = _isSecond;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final address = ServerAddress.parse(_address.text);
      // Asked first, so that a new server gets no password before its owner knows.
      if (!_isSecond && (await widget.app.about(address)).needsSetup) {
        _problem =
            'This server is new. Set it up with Null9 on a computer or a phone '
            'first.';
      } else {
        await widget.app.signIn(
          address,
          username: _username.text.trim().toLowerCase(),
          password: _password.text,
          proof: _isSecond ? CodeProof(_code.text) : null,
        );
      }
    } on FormatException catch (error) {
      _problem = error.message;
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.codeNeeded && !_isSecond) {
        _isSecond = true;
        _asked = error.secondStep;
      } else {
        _problem = _isSecond ? explainCode(error) : error.message;
        // The password was changed in the meantime.
        if (_isSecond && error.problem == ApiProblem.signedOut) _leaveSecond();
      }
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (_isSecond != wasSecond) _selectFirst();
  }

  void _leaveSecond() {
    _isSecond = false;
    _asked = null;
    _code.clear();
  }

  /// Once the page is there.
  void _selectFirst() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) (_isSecond ? _codeNode : _passwordNode).requestFocus();
  });

  bool get _canGoBack => _writing != null || _isSecond;

  void _back() {
    if (_writing case final writing?) {
      return _fields[writing].currentState?.stop();
    }
    if (!_isSecond || _isBusy) return;
    setState(() {
      _leaveSecond();
      _problem = null;
    });
    _selectFirst();
  }

  // The selection

  List<FocusNode> get _order => [
    if (_isSecond)
      _codeNode
    else ...[
      _addressNode,
      _usernameNode,
      _passwordNode,
    ],
    _signInNode,
    _normalNode,
  ];

  /// Up and down follow the order of the page. What is nearest would leave out "Sign in",
  /// which stands beside the fields.
  void _move(TraversalDirection direction) {
    if (_writing case final writing?) _fields[writing].currentState?.stop();
    final order = _order;
    final now = order.indexWhere((one) => one.hasFocus);
    final beside = order.length - 2;
    final next = switch (direction) {
      TraversalDirection.up => now - 1,
      TraversalDirection.down => now + 1,
      TraversalDirection.right => now < beside ? beside : now,
      TraversalDirection.left => now >= beside ? beside - 1 : now,
    };
    order[next.clamp(0, order.length - 1)].requestFocus();
  }

  // Drawing

  Widget _field(
    int index,
    String label,
    TextEditingController controller,
    FocusNode node, {
    bool isSecret = false,
    bool isFirst = false,
    TextInputType? keyboardType,
    List<String>? autofillHints,
  }) => Offstage(
    // So the field that is typed in is at the top, where the keyboard doesn't cover it.
    offstage: _writing != null && index < _writing!,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: BigField(
        key: _fields[index],
        label: label,
        controller: controller,
        focusNode: node,
        isSecret: isSecret,
        isExact: true,
        isFirst: isFirst,
        isEnabled: !_isBusy,
        keyboardType: keyboardType,
        autofillHints: autofillHints,
        onWriting: (isWriting) =>
            setState(() => _writing = isWriting ? index : null),
        onDone: () {
          final order = _order;
          order[order.indexOf(node) + 1].requestFocus();
        },
      ),
    ),
  );

  Widget _top() => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Row(
      spacing: 24,
      children: [
        const Mark(width: 54),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              _isSecond ? 'Enter your code' : 'Sign in',
              style: context.palette.heading(26),
            ),
          ),
        ),
        const BigClock(),
      ],
    ),
  );

  Widget _beside() {
    final palette = context.palette;
    final problem = _problem ?? (_isSecond ? null : widget.app.notice);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 20,
      children: [
        if (problem != null)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: TextStyle(
                fontSize: 22,
                height: 1.35,
                color: palette.danger,
              ),
            ),
          ),
        Text(
          !_isSecond
              ? 'For an account that you have already. Press the middle '
                    'button of the remote to type.'
              : _asked?.hasApp ?? true
              ? 'Two-factor sign-in is on for this account. Type the code from '
                    'your authenticator app, or one of your recovery codes.'
              : "A TV can't use security keys or smart cards. Type one of your "
                    'recovery codes. Each one works once.',
          style: TextStyle(fontSize: 20, height: 1.35, color: palette.muted),
        ),
        Pick(
          label: _isBusy ? 'Signing in' : 'Sign in',
          focusNode: _signInNode,
          minHeight: 66,
          colour: _isReady ? palette.accent : null,
          ink: _isReady ? palette.onAccent : palette.muted,
          onSelect: _isReady ? () => unawaited(_signIn()) : null,
          child: Text(
            _isBusy ? 'Signing in…' : 'Sign in',
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        ),
        Pick(
          label: 'Normal view',
          focusNode: _normalNode,
          minHeight: 56,
          onSelect: () => widget.settings.interface = null,
          child: const Text('Normal view', style: TextStyle(fontSize: 22)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWriting = _writing != null;
    return PopScope(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Actions(
        actions: {
          DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
            onInvoke: (intent) => _move(intent.direction),
          ),
        },
        child: Scaffold(
          // The keyboard covers the lower half, and nothing may shrink because of it.
          resizeToAvoidBottomInset: false,
          body: _InProportion(
            child: AutofillGroup(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  BigShell.edge,
                  BigShell.top,
                  BigShell.edge,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Offstage(offstage: isWriting, child: _top()),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: BigShell.gap,
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              // Room for the frame around the selection.
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (_isSecond)
                                    _field(
                                      3,
                                      _asked?.hasApp ?? true
                                          ? 'Code'
                                          : 'Recovery code',
                                      _code,
                                      _codeNode,
                                    )
                                  else ...[
                                    _field(
                                      0,
                                      'Address of your server',
                                      _address,
                                      _addressNode,
                                      isFirst: true,
                                      keyboardType: TextInputType.url,
                                    ),
                                    _field(
                                      1,
                                      'Username',
                                      _username,
                                      _usernameNode,
                                      autofillHints: const [
                                        AutofillHints.username,
                                      ],
                                    ),
                                    _field(
                                      2,
                                      'Password',
                                      _password,
                                      _passwordNode,
                                      isSecret: true,
                                      autofillHints: const [
                                        AutofillHints.password,
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          SizedBox(
                            width: BigShell.besideWidth + 40,
                            child: Offstage(
                              offstage: isWriting,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(8),
                                child: _beside(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: BigShell.below,
                      child: BottomLine(
                        screen: BigScreen.maybeOf(context)!,
                        back: _canGoBack ? 'Back' : 'TV menu',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws [child] as large as the pages of the big screen are.
class _InProportion extends StatelessWidget {
  const _InProportion({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = min(
        box.maxWidth / BigShell.least.width,
        box.maxHeight / BigShell.least.height,
      );
      final size = box.biggest / scale;
      final screen = MediaQuery.of(context);
      return FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery(
            data: screen.copyWith(
              size: size,
              devicePixelRatio: screen.devicePixelRatio * scale,
              padding: EdgeInsets.zero,
              viewPadding: EdgeInsets.zero,
              viewInsets: EdgeInsets.zero,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}
