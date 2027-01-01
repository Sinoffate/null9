import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/host_info.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../permissions/timeouts.dart' show momentText;
import '../screens/parts.dart' show PageHeading;
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'report_window.dart' show hostContactText;

/// What this person reported, and whether someone looked at it.
class SentReportsPage extends StatefulWidget {
  const SentReportsPage({
    super.key,
    required this.session,
    required this.onBack,
  });

  final Session session;
  final VoidCallback onBack;

  @override
  State<SentReportsPage> createState() => _SentReportsPageState();
}

class _SentReportsPageState extends State<SentReportsPage> {
  late final StreamSubscription<void> _changes;
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _changes = widget.session.reportUpdates.listen((update) {
      if (update is LiveReportHandled) setState(() => _version++);
    });
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<(HostInfo, Map<String, List<SentReport>>)> _load() async {
    final api = widget.session.api;
    final found = <String, List<SentReport>>{};
    for (final server in [...widget.session.servers]) {
      final sent = await api.reports.sent(server.id);
      if (sent.isNotEmpty) found[server.id] = sent;
    }
    try {
      return (await api.about(), found);
    } on ApiException {
      return (HostInfo.nothing, found);
    }
  }

  String _aboutSent(SentReport report, String serverId) {
    final channel = report.channelId == null
        ? null
        : widget.session.servers
              .where((server) => server.id == serverId)
              .whereType<ServerDetails>()
              .expand((server) => server.channels)
              .where((channel) => channel.id == report.channelId)
              .firstOrNull
              ?.name;
    final place = channel == null ? '' : ' in $channel';
    return switch (report.kind) {
      ReportKind.message => 'Message$place',
      ReportKind.file => 'File$place',
      ReportKind.person => 'A person$place',
      ReportKind.privateMessage => 'Private messages',
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: palette.page(top: 12),
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back),
                label: const Text('Back to your account'),
              ),
            ),
            const PageHeading('Reports you sent'),
            const SizedBox(height: 12),
            Loaded(
              load: _load,
              version: _version,
              builder: (context, found, _) {
                final (host, sent) = found;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    if (sent.isEmpty)
                      const Text(
                        'You have not reported anything. "Report…" is in the '
                        'menu of every message, file and person.',
                        style: TextStyle(fontSize: 16),
                      ),
                    for (final MapEntry(key: serverId, value: reports)
                        in sent.entries) ...[
                      SectionTitle(
                        widget.session.servers
                                .where((server) => server.id == serverId)
                                .firstOrNull
                                ?.name ??
                            'A server',
                      ),
                      for (final report in reports)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: palette.panel,
                            borderRadius: palette.corners,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(
                                _aboutSent(report, serverId),
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                report.progress.text,
                                style: const TextStyle(fontSize: 16),
                              ),
                              Muted(
                                '${momentText(context, report.createdAt)} · '
                                'Report ${report.code}',
                              ),
                            ],
                          ),
                        ),
                    ],
                    if (sent.isNotEmpty)
                      const Muted(
                        "Null9 doesn't say what was decided about someone else.",
                      ),
                    const SizedBox(height: 4),
                    const SectionTitle('Is it urgent?'),
                    Text(
                      'If someone is in danger, call the emergency number where '
                      'you are. Whoever runs this server: '
                      '${hostContactText(host, context)}',
                      style: const TextStyle(fontSize: 16),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
