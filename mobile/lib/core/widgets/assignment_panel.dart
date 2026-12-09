import 'package:flutter/material.dart';

import '../../models/booking_arguments.dart';
import '../../providers/assignment_controller.dart';
import 'onraasta_card.dart';
import 'screen_section.dart';
import 'status_badge.dart';

class AssignmentPanel extends StatelessWidget {
  const AssignmentPanel({
    super.key,
    required this.controller,
    required this.onOpen,
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  final AssignmentInboxController controller;
  final void Function(AcceptedBooking) onOpen;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final active = controller.bookings;
          final jobs = [...active, ...controller.recentClosed];
          final typography = Theme.of(context).textTheme;
          return Padding(
            padding: margin,
            child: OnRaastaCard(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 14),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeading('Assigned jobs',
                        action: IconButton(
                          tooltip: 'Refresh assignments',
                          onPressed:
                              controller.loading ? null : controller.refresh,
                          icon: const Icon(Icons.refresh_rounded),
                        )),
                    if (controller.loading)
                      const LinearProgressIndicator(
                          semanticsLabel: 'Loading assignments'),
                    if (controller.error case final error?)
                      ScreenNotice(
                          icon: Icons.error_outline,
                          message: error,
                          error: true),
                    if (active.isEmpty &&
                        !controller.loading &&
                        controller.error == null)
                      Text('No active assignments.',
                          style: typography.bodySmall),
                    if (jobs.isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 180),
                        child: ListView.builder(
                          shrinkWrap: true,
                          primary: false,
                          padding: EdgeInsets.zero,
                          itemCount: jobs.length,
                          itemBuilder: (_, index) {
                            final booking = jobs[index];
                            final description = booking.job['description'];
                            return ListTile(
                              key: ValueKey('assignment-${booking.jobId}'),
                              minVerticalPadding: 10,
                              contentPadding: const EdgeInsets.only(right: 4),
                              title: Text(
                                  description is String
                                      ? description
                                      : 'Saved job',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis),
                              subtitle: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  StatusBadge(
                                      status: '${booking.job['status']}'),
                                  Text(booking.bid.priceLabel)
                                ],
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => onOpen(booking),
                            );
                          },
                        ),
                      ),
                  ]),
            ),
          );
        },
      );
}
