import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'task.dart';
import 'tasks_view.dart';

/// The person's own open tasks from all servers, by channel.
class YourTasks extends StatefulWidget {
  const YourTasks({
    super.key,
    required this.session,
    required this.onOpen,
    required this.onOpenMessage,
  });

  final Session session;

  /// Shows a task in its channel.
  final ValueChanged<Task> onOpen;

  /// Leads to the message that a task was made from.
  final void Function(Message message) onOpenMessage;

  @override
  State<YourTasks> createState() => _YourTasksState();
}

class _YourTasksState extends State<YourTasks> with TaskListing<YourTasks> {
  Session get _session => widget.session;

  @override
  late final TaskDoing doing = TaskDoing(
    context,
    _session,
    onOpenMessage: (message) => widget.onOpenMessage(message),
  );

  @override
  void initState() {
    super.initState();
    // Not while the page is being built, as others listen too.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _session.tasks.showMine();
    });
  }

  @override
  void dispose() {
    _session.tasks.hideMine();
    super.dispose();
  }

  /// In the order of the servers and their channels. Tasks whose channel this person can't
  /// see, or that has not loaded yet, are left out.
  List<({ServerDetails server, Channel channel, List<Task> tasks})>
  get _groups {
    final byChannel = <String, List<Task>>{};
    for (final task in withTicked(_session.tasks.mine ?? const [])) {
      (byChannel[task.channelId] ??= []).add(task);
    }
    final servers = [for (final server in _session.servers) server.id];
    final found = [
      for (final MapEntry(key: id, value: tasks) in byChannel.entries)
        if (_session.placeOf(id) case (:final server, :final channel))
          (server: server, channel: channel, tasks: tasks),
    ];
    return found..sort((a, b) {
      final byServer = servers
          .indexOf(a.server.id)
          .compareTo(servers.indexOf(b.server.id));
      if (byServer != 0) return byServer;
      final channels = a.server.channels;
      return channels.indexOf(a.channel).compareTo(channels.indexOf(b.channel));
    });
  }

  @override
  List<Task> get shownTasks => [for (final group in _groups) ...group.tasks];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final store = _session.tasks;
      final mine = store.mine;
      if (mine == null) {
        return store.hasMineFailed
            ? NoTasks(
                icon: Icons.warning_amber_rounded,
                title: 'Your tasks could not be loaded',
                text: 'Check your connection.',
                action: OutlinedButton(
                  onPressed: () => unawaited(store.loadMine()),
                  child: const Text('Try again'),
                ),
              )
            : const Center(child: Text('Loading tasks…'));
      }
      final groups = _groups;
      final shown = shownTasks;
      onShown(shown);
      if (shown.isEmpty) {
        return const NoTasks(
          icon: taskIcon,
          title: 'Nothing to do',
          text: 'Tasks that you take or get in any channel show here.',
        );
      }
      var at = 0;
      return ListView(
        padding: context.palette.page(),
        children: [
          for (final (:server, :channel, :tasks) in groups)
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PlaceHeading(channel: channel, server: server),
                    for (final task in tasks)
                      ...rowOf(
                        task,
                        channel,
                        place: (at: ++at, of: shown.length),
                        isOwn: true,
                        onOpen: () => widget.onOpen(task),
                      ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}
