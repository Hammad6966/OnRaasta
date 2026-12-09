import 'package:flutter/material.dart';
import '../../providers/job_tracking_publisher.dart';

class JobSharingBanner extends StatelessWidget {
  final JobTrackingPublisher? publisher;
  final String jobId;
  const JobSharingBanner(
      {super.key, required this.publisher, required this.jobId});
  @override
  Widget build(BuildContext context) {
    Widget content() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          Expanded(
              child: Text(
                  publisher?.message(jobId) ??
                      'Location sharing is unavailable. Reopen Mechanic Home.',
                  key: const Key('job-location-sharing'),
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant))),
          if (publisher != null)
            TextButton(
                onPressed: publisher!.loading
                    ? null
                    : publisher!.continuingInBackground
                        ? publisher!.stopContinuing
                        : publisher!.reconcile,
                child: Text(publisher!.continuingInBackground
                    ? 'Foreground only'
                    : 'Retry GPS'))
        ]));
    return publisher == null
        ? content()
        : AnimatedBuilder(animation: publisher!, builder: (_, __) => content());
  }
}
