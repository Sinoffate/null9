import 'package:material_ui/material_ui.dart';

import '../call/call_access.dart';
import '../call/call_service.dart';
import '../updates/updates_view.dart';

class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, required this.calls, required this.state});

  final CallService calls;
  final CallState state;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  final _server = TextEditingController();
  final _token = TextEditingController();
  final _testKey = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _server.dispose();
    _token.dispose();
    _testKey.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    setState(() => _problem = null);
    try {
      await widget.calls.join(
        CallAccess.parse(
          server: _server.text,
          token: _token.text,
          testKey: _testKey.text,
        ),
      );
    } on CallAccessException catch (error) {
      _show(error.message);
    } on CallException catch (error) {
      _show(error.message);
    }
  }

  void _openUpdates() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Updates')),
          body: const SafeArea(child: UpdatesView()),
        ),
      ),
    );
  }

  void _show(String problem) {
    if (mounted) setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final isJoining = widget.state.phase == CallPhase.joining;
    final problem = _problem ?? widget.state.notice;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Null9 test client'),
        actions: [
          TextButton(onPressed: _openUpdates, child: const Text('Updates')),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const Text(
                  'For testing only. Everyone in the call types the same test '
                  'key, which encrypts the call. Share it somewhere other than '
                  'the Null9 server.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _server,
                  enabled: !isJoining,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Server address',
                    hintText: 'wss://calls.example.org',
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _token,
                  enabled: !isJoining,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Call token'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _testKey,
                  enabled: !isJoining,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Test key'),
                ),
                const SizedBox(height: 24),
                if (problem != null) ...[
                  Text(
                    problem,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                FilledButton(
                  onPressed: isJoining ? null : _join,
                  child: Text(isJoining ? 'Joining…' : 'Join call'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
