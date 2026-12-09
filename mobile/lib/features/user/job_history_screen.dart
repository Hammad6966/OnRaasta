import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/widgets/history_job_card.dart';
import '../../providers/history_controller.dart';
import '../../services/history_service.dart';

class JobHistoryScreen extends StatefulWidget {
  const JobHistoryScreen({super.key, this.mechanic = false, this.service});
  final bool mechanic;
  final HistoryService? service;
  @override
  State<JobHistoryScreen> createState() => _JobHistoryScreenState();
}

class _JobHistoryScreenState extends State<JobHistoryScreen>
    with WidgetsBindingObserver {
  late final HistoryController _history;
  int _filter = 0;
  static const labels = ['All', 'Active', 'Completed', 'Cancelled'];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _history =
        HistoryController(service: widget.service, mechanic: widget.mechanic)
          ..addListener(_changed);
    _history.load();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _history.load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _history.removeListener(_changed);
    _history.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
          body: SafeArea(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(children: [
                  if (Navigator.canPop(context))
                    IconButton(
                        onPressed: () => context.pop(),
                        icon: Icon(Icons.arrow_back,
                            color: Theme.of(context).colorScheme.onSurface)),
                  Text(widget.mechanic ? 'Assigned Job History' : 'Job History',
                      style: TextStyle(
                          fontFamily: 'Syne',
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSurface)),
                  const Spacer(),
                  IconButton(
                      onPressed: () => _history.load(),
                      icon: Icon(Icons.refresh,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant)),
                ])),
            SizedBox(
                height: 52,
                child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (var i = 0; i < labels.length; i++)
                        Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                                label: Text(labels[i]),
                                selected: _filter == i,
                                selectedColor: Theme.of(context)
                                    .colorScheme
                                    .primaryContainer,
                                backgroundColor: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainer,
                                onSelected: (_) {
                                  setState(() => _filter = i);
                                  _history.filter(
                                      status: i == 0
                                          ? null
                                          : labels[i].toLowerCase());
                                })),
                    ])),
            if (_history.loading) const LinearProgressIndicator(),
            if (_history.error != null)
              Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Text(_history.error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                    TextButton(
                        onPressed: () => _history.load(),
                        child: const Text('Retry'))
                  ])),
            Expanded(
                child: RefreshIndicator(
                    onRefresh: () => _history.load(),
                    child: ListView(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          if (!_history.loading &&
                              _history.jobs.isEmpty &&
                              _history.error == null)
                            Padding(
                                padding: EdgeInsets.all(32),
                                child: Center(
                                    child: Text('No jobs found',
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant)))),
                          for (final job in _history.jobs)
                            HistoryJobCard(
                                job: job,
                                service: _history.service,
                                mechanic: widget.mechanic),
                          if (_history.hasMore)
                            TextButton(
                                onPressed: _history.loading
                                    ? null
                                    : () => _history.load(more: true),
                                child: const Text('Load More')),
                        ]))),
          ])));
}
