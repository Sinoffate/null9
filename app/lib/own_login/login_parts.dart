import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../streamer_mode/covered.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'browser_trip.dart';
import 'models.dart';

/// What to call [service]: its address, and never a name that the server chose.
String nameOfLogin(BuildContext context, LoginService? service) =>
    service == null || StreamerScope.hidesDetails(context)
    ? 'your login service'
    : service.host;

/// Something that went wrong on the way to the login service.
typedef LoginTrouble = ({IconData icon, String title, String text});

/// Null for what has nothing to do with the browser, such as a username that is taken.
LoginTrouble? troubleOf(
  Object error,
  String service, {
  String nothing = 'Nothing happened with your account.',
}) => switch (error) {
  TripException(problem: TripProblem.badAddress) => (
    icon: Icons.warning_amber_rounded,
    title: "This server's login service can't be used.",
    text:
        "Its address isn't a secure web address. Tell the person who runs the "
        'server.',
  ),
  TripException() || ApiException(problem: ApiProblem.loginOver) => (
    icon: Icons.schedule,
    title: 'This try has ended.',
    text: nothing,
  ),
  ApiException(problem: ApiProblem.loginDown) => (
    icon: Icons.warning_amber_rounded,
    title: '${_atStart(service)} doesn\'t answer.',
    text:
        'You can sign in once it is back. An account with a Null9 password can '
        'still sign in with that.',
  ),
  ApiException(problem: ApiProblem.tooFast) => (
    icon: Icons.schedule,
    title: 'Too many tries.',
    text: 'Wait an hour, or sign in with your Null9 password.',
  ),
  ApiException(problem: ApiProblem.offline, :final message) => (
    icon: Icons.warning_amber_rounded,
    title: message,
    text: nothing,
  ),
  _ => null,
};

String _atStart(String name) =>
    name == 'your login service' ? 'Your login service' : name;

class LoginNote extends StatelessWidget {
  const LoginNote(this.trouble, {super.key, this.action});

  final LoginTrouble trouble;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Note(
    icon: trouble.icon,
    title: trouble.title,
    text: trouble.text,
    isBelow: true,
    action: action == null
        ? null
        : Align(alignment: AlignmentDirectional.centerStart, child: action),
  );
}

/// A line with a sign in front of it.
class LoginLine extends StatelessWidget {
  const LoginLine(this.icon, this.text, {super.key, this.detail});

  final IconData icon;
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        Icon(icon, size: 20, color: context.palette.muted),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: const TextStyle(fontSize: 16, height: 1.4)),
              if (detail case final detail?)
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.4,
                    color: context.palette.muted,
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// What to do in the browser, while [trip] goes on.
class TripSteps extends StatelessWidget {
  const TripSteps({
    super.key,
    required this.trip,
    required this.service,
    required this.server,
  });

  final BrowserTrip trip;
  final LoginService service;
  final ServerAddress server;

  @override
  Widget build(BuildContext context) {
    final page = StreamerScope.hidesDetails(context)
        ? 'the server'
        : server.toString();
    return ListenableBuilder(
      listenable: trip,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (trip.hasNoBrowser)
            NoBrowser(trip: trip)
          else ...[
            LoginLine(
              Icons.language,
              'Sign in at ${nameOfLogin(context, service)}, in your browser',
            ),
            LoginLine(
              Icons.check_circle_outline,
              'Then press the button on the page of $page',
            ),
            const LoginLine(
              Icons.laptop_outlined,
              'You come back here by yourself',
            ),
          ],
          Semantics(
            liveRegion: true,
            child: Text(
              'Waiting. This try ends at ${timeOf(context, trip.until)}.',
              style: TextStyle(fontSize: 15, color: context.palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lets the person take the address to a browser themselves.
class NoBrowser extends StatefulWidget {
  const NoBrowser({super.key, required this.trip});

  final BrowserTrip trip;

  @override
  State<NoBrowser> createState() => _NoBrowserState();
}

class _NoBrowserState extends State<NoBrowser> {
  bool _isCopied = false;

  Future<void> _copy() async {
    await Clipboard.setData(
      ClipboardData(text: '${widget.trip.started.address}'),
    );
    if (mounted) setState(() => _isCopied = true);
  }

  @override
  Widget build(BuildContext context) => Note(
    title: 'No browser opened.',
    text:
        "Copy the address, and open it in a browser on this device. Don't send "
        'it to anyone.',
    isBelow: true,
    action: Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        icon: Icon(_isCopied ? Icons.check : Icons.copy_outlined),
        label: Text(_isCopied ? 'Address copied' : 'Copy the address'),
        onPressed: _copy,
      ),
    ),
  );
}

/// Asks before the browser opens, and waits until the person is back. Null if they changed
/// their mind. Throws an [ApiException] that the form before it has to explain, such as for a
/// username that is taken.
Future<FinishedLogin?> goThroughBrowser(
  BuildContext context, {
  required LoginService service,
  required ServerAddress server,
  required Future<BrowserTrip> Function() start,
  bool asks = true,
  String? nothing,
}) async {
  final end = await showDialog<Object>(
    context: context,
    // A click beside it must not end what goes on in the browser.
    barrierDismissible: false,
    builder: (_) => _TripDialog(
      service: service,
      server: server,
      start: start,
      asks: asks,
      nothing: nothing,
    ),
  );
  if (end is ApiException) throw end;
  return end as FinishedLogin?;
}

class _TripDialog extends StatefulWidget {
  const _TripDialog({
    required this.service,
    required this.server,
    required this.start,
    required this.asks,
    required this.nothing,
  });

  final LoginService service;
  final ServerAddress server;
  final Future<BrowserTrip> Function() start;
  final bool asks;
  final String? nothing;

  @override
  State<_TripDialog> createState() => _TripDialogState();
}

class _TripDialogState extends State<_TripDialog> {
  BrowserTrip? _trip;
  bool _isStarting = false;
  LoginTrouble? _trouble;

  @override
  void initState() {
    super.initState();
    if (!widget.asks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _go());
    }
  }

  @override
  void dispose() {
    _trip?.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_isStarting || !mounted) return;
    final name = nameOfLogin(context, widget.service);
    setState(() {
      _isStarting = true;
      _trouble = null;
    });
    try {
      final trip = await widget.start();
      if (!mounted) return trip.dispose();
      setState(() {
        _trip = trip;
        _isStarting = false;
      });
      final login = await trip.back;
      if (mounted) Navigator.pop(context, login);
    } on Exception catch (error) {
      if (!mounted) return;
      final trouble = switch (widget.nothing) {
        final nothing? => troubleOf(error, name, nothing: nothing),
        null => troubleOf(error, name),
      };
      if (trouble == null) return Navigator.pop(context, error);
      _trip?.dispose();
      setState(() {
        _trip = null;
        _isStarting = false;
        _trouble = trouble;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = nameOfLogin(context, widget.service);
    final trip = _trip;
    final isAsking = trip == null && _trouble == null && !_isStarting;
    final cancel = TextButton(
      // So that a second Enter opens nothing.
      autofocus: isAsking,
      onPressed: () => Navigator.pop(context),
      child: Text(_trouble == null ? 'Cancel' : 'Close'),
    );
    return AlertDialog(
      title: Text(trip != null ? 'Go on in your browser' : 'Sign in at $name?'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: trip != null
            ? TripSteps(
                trip: trip,
                service: widget.service,
                server: widget.server,
              )
            : _trouble != null
            ? LoginNote(_trouble!)
            : _question(context),
      ),
      actions: [
        cancel,
        if (trip != null)
          OutlinedButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open it again'),
            onPressed: trip.open,
          )
        else if (_trouble != null)
          FilledButton(onPressed: _go, child: const Text('Try again'))
        else
          FilledButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: Text(_isStarting ? 'One moment…' : 'Open the browser'),
            onPressed: _isStarting ? null : _go,
          ),
      ],
    );
  }

  Widget _question(BuildContext context) {
    const style = TextStyle(fontSize: 16, height: 1.5);
    if (StreamerScope.hidesDetails(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const Text(
            'The server chose this login service. Only sign in there if you '
            'know it. Streamer mode hides its address, but your browser will '
            'show it.',
            style: style,
          ),
          Covered(
            what: 'Address',
            child: SelectableText(widget.service.host, style: style),
          ),
        ],
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'Your browser opens '),
          TextSpan(
            text: widget.service.host,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          TextSpan(
            text:
                '. The server ${widget.server} chose this address. Only sign in '
                'there if you know it.',
          ),
        ],
      ),
      style: style,
    );
  }
}

/// Words between two ways of doing something.
class OrLine extends StatelessWidget {
  const OrLine({super.key});

  @override
  Widget build(BuildContext context) => Row(
    spacing: 12,
    children: [
      const Expanded(child: Divider()),
      Text('or', style: TextStyle(color: context.palette.muted)),
      const Expanded(child: Divider()),
    ],
  );
}
