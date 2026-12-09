import '../theme/onraasta_theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../models/history_models.dart';
import '../../models/bid_model.dart';
import '../../services/history_service.dart';
import '../../services/assignment_service.dart';
import '../../services/profile_service.dart';
import '../../services/auth_service.dart';
import 'status_badge.dart';

class HistoryJobCard extends StatelessWidget {
  const HistoryJobCard(
      {super.key,
      required this.job,
      required this.service,
      this.mechanic = false});
  final HistoryJob job;
  final HistoryService service;
  final bool mechanic;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.build_rounded, color: colors.primary),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(job.description,
                    style: TextStyle(
                        fontFamily: 'Syne',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface)),
                if (!mechanic)
                  Text(job.mechanicName,
                      style: TextStyle(color: colors.onSurfaceVariant)),
              ])),
          StatusBadge(status: job.status)
        ]),
        Divider(color: colors.outlineVariant),
        Text(job.date, style: TextStyle(color: colors.onSurfaceVariant)),
        Text(
            '${job.data['pricingStatus'] == 'booked' ? 'Booked' : 'Agreed'}: ${job.total}',
            style: TextStyle(color: colors.secondary)),
        if (mechanic && job.data['pricingStatus'] == 'booked')
          Text('Calculated net: ${pkr(job.pricing['netMinor'])}',
              style: TextStyle(color: colors.success)),
        TextButton(
            onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => _JobDetail(
                    id: job.id, service: service, mechanic: mechanic)),
            child: const Text('View Details')),
        TextButton(
            onPressed: () => context.push('/jobs/${job.id}/files'),
            child: Text(job.status == 'completed'
                ? 'Photos and receipt'
                : 'Job photos')),
        if (job.data['disputeId'] != null ||
            job.status == 'disputed' ||
            !mechanic && job.status == 'in_progress')
          TextButton(
            onPressed: () => context.push('/jobs/${job.id}/dispute'),
            child: Text(
                job.status == 'in_progress' ? 'Raise dispute' : 'View dispute'),
          ),
      ]),
    );
  }
}

class _JobDetail extends StatefulWidget {
  const _JobDetail(
      {required this.id, required this.service, required this.mechanic});
  final String id;
  final HistoryService service;
  final bool mechanic;
  @override
  State<_JobDetail> createState() => _JobDetailState();
}

class _JobDetailState extends State<_JobDetail> {
  Map<String, dynamic>? job;
  String? error;
  bool loading = true, opening = false;
  late final int epoch;
  @override
  void initState() {
    super.initState();
    epoch = AuthService.instance.epoch;
    AuthService.instance.addListener(_session);
    load();
  }

  void _session() {
    if (mounted && epoch != AuthService.instance.epoch) Navigator.pop(context);
  }

  @override
  void dispose() {
    AuthService.instance.removeListener(_session);
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final data = await widget.service.detail(widget.id);
      if (mounted && epoch == AuthService.instance.epoch) {
        setState(() => job = data);
      }
    } catch (e) {
      if (mounted) setState(() => error = profileError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> resume() async {
    if (opening) return;
    setState(() => opening = true);
    try {
      final booking = await AssignmentService.instance.load(widget.id);
      if (!mounted || epoch != AuthService.instance.epoch) return;
      final route = widget.mechanic
          ? '/active-job'
          : ['in_progress', 'disputed', 'completed']
                  .contains(booking.job['status'])
              ? '/job-in-progress'
              : '/live-tracking';
      final router = GoRouter.of(context);
      Navigator.pop(context);
      router.push(route, extra: booking);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e is AssignmentFailure ? e.message : profileError(e);
          opening = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Job Details'),
          content: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                if (loading) const CircularProgressIndicator(),
                if (job != null) ...[
                  Text(job!['description'] as String? ??
                      'Description unavailable'),
                  StatusBadge(status: job!['status'] as String? ?? ''),
                  Text('Created: ${historyDate(job!['createdAt'])}'),
                  if (job!['status'] == 'completed')
                    Text('Completed: ${historyDate(job!['completedAt'])}'),
                  Text(job!['status'] == 'completed'
                      ? 'Booked amount: ${pkr(objectMap(job!['accounting'])['totalMinor'])}'
                      : 'Agreed amount: ${pkr(objectMap(job!['agreedPricing'])['totalMinor'])}'),
                  const Text('Payment is handled outside OnRaasta.'),
                  if (objectId(job!['acceptedBidId']) != null &&
                      job!['status'] != 'cancelled')
                    TextButton(
                        onPressed: loading || opening ? null : resume,
                        child: Text(opening
                            ? 'Loading assignment...'
                            : 'Open Assignment')),
                ],
                if (error != null)
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ])),
          actions: [
            TextButton(
                onPressed: loading ? null : load, child: const Text('Refresh')),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'))
          ]);
}
