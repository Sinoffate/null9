import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../counters/counters_view.dart';
import '../decisions/decisions_view.dart';
import '../incidents/timeline_tab.dart';
import '../state/session.dart';
import '../tasks/tasks_view.dart';
import '../whiteboard/kept_board_list.dart';
import '../whiteboard/kept_boards.dart';
import 'pins_view.dart';
import 'shared_view.dart';

/// What a channel collects, each in a tab of its own.
enum KeptTab {
  timeline('Timeline'),
  pins('Pins'),
  decisions('Decisions'),
  tasks('Tasks'),
  files('Files'),

  /// Only in voice channels.
  boards('Boards'),
  counters('Counters');

  const KeptTab(this.label);
  final String label;
}

/// The tabs of what is kept in a channel. With only one there is nothing to choose.
class KeptHere extends StatefulWidget {
  const KeptHere({
    super.key,
    required this.session,
    required this.channel,
    required this.tabs,
    required this.open,
    required this.onTab,
    required this.onOpen,
    this.decision,
    this.taskId,
    required this.onTask,
    required this.boards,
    required this.onBoard,
  });

  final Session session;
  final Channel channel;

  /// Never empty.
  final List<KeptTab> tabs;
  final KeptTab open;
  final ValueChanged<KeptTab> onTab;

  /// Leads to a message.
  final void Function(Message message) onOpen;

  /// The decision to go to.
  final DecisionSpot? decision;

  /// The task that is open, or null for the list.
  final String? taskId;
  final ValueChanged<String?> onTask;

  /// The whiteboards that were kept here.
  final KeptBoardList boards;

  /// Shows the one that is open again.
  final VoidCallback onBoard;

  @override
  State<KeptHere> createState() => _KeptHereState();
}

class _KeptHereState extends State<KeptHere> with TickerProviderStateMixin {
  late TabController _controller = _newController();

  TabController _newController() => TabController(
    length: widget.tabs.length,
    vsync: this,
    initialIndex: widget.tabs.indexOf(widget.open),
  );

  /// Also behind the other tabs, because only the list says whether there is a tab for it.
  late final bool _loadsDecisions = widget.session.showsDecisions;

  @override
  void initState() {
    super.initState();
    if (_loadsDecisions) {
      widget.session.decisions.lists.show(widget.channel.id);
    }
  }

  @override
  void didUpdateWidget(KeptHere old) {
    super.didUpdateWidget(old);
    if (widget.tabs.length != old.tabs.length) {
      _controller.dispose();
      _controller = _newController();
    } else {
      // Something else can open a tab too.
      _controller.index = widget.tabs.indexOf(widget.open);
    }
  }

  @override
  void dispose() {
    if (_loadsDecisions) {
      widget.session.decisions.lists.hide(widget.channel.id);
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.tabs.length > 1)
        TabBar(
          controller: _controller,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [for (final tab in widget.tabs) Tab(text: tab.label)],
          onTap: (index) => widget.onTab(widget.tabs[index]),
        ),
      Expanded(
        child: switch (widget.open) {
          KeptTab.timeline => TimelineTab(
            session: widget.session,
            channel: widget.channel,
            incident: widget.session.incidentOf(widget.channel)!,
            onOpenMessage: widget.onOpen,
          ),
          KeptTab.pins => PinsView(
            session: widget.session,
            channel: widget.channel,
            onOpen: widget.onOpen,
          ),
          KeptTab.decisions => DecisionsView(
            session: widget.session,
            channel: widget.channel,
            onOpen: widget.onOpen,
            spot: widget.decision,
          ),
          KeptTab.tasks => TasksView(
            session: widget.session,
            channel: widget.channel,
            taskId: widget.taskId,
            onTask: widget.onTask,
            onOpenMessage: widget.onOpen,
          ),
          KeptTab.boards => KeptBoards(
            session: widget.session,
            channel: widget.channel,
            boards: widget.boards.of(widget.channel.id),
            onDeleted: widget.boards.load,
            onOpened: (_) => widget.onBoard(),
          ),
          KeptTab.files => SharedView(
            session: widget.session,
            channel: widget.channel,
            onOpen: widget.onOpen,
          ),
          KeptTab.counters => CountersView(
            session: widget.session,
            channel: widget.channel,
          ),
        },
      ),
    ],
  );
}
