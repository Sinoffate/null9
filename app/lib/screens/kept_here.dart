import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../costs/costs_view.dart';
import '../decisions/decisions_view.dart';
import '../state/session.dart';
import '../tasks/tasks_view.dart';
import 'pins_view.dart';
import 'shared_view.dart';

/// What a channel collects, each in a tab of its own.
enum KeptTab {
  pins('Pins'),
  decisions('Decisions'),
  tasks('Tasks'),
  files('Files'),

  /// Only for people on a list of shared costs, and those who were asked to join one.
  costs('Costs');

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
    this.costListId,
    required this.onCostList,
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

  /// The list of shared costs that was chosen, or null for the first one.
  final String? costListId;
  final ValueChanged<String?> onCostList;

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
  late final bool _loadsCosts = widget.session.hasCosts(widget.channel);

  @override
  void initState() {
    super.initState();
    if (_loadsDecisions) {
      widget.session.decisions.lists.show(widget.channel.id);
    }
    if (_loadsCosts) widget.session.costs.titles.show(widget.channel.id);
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
    if (_loadsCosts) widget.session.costs.titles.hide(widget.channel.id);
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
          KeptTab.files => SharedView(
            session: widget.session,
            channel: widget.channel,
            onOpen: widget.onOpen,
          ),
          KeptTab.costs => CostsView(
            session: widget.session,
            channel: widget.channel,
            listId: widget.costListId,
            onList: widget.onCostList,
          ),
        },
      ),
    ],
  );
}
