import 'package:flutter/material.dart';

import '../../core/theme/onraasta_theme.dart';
import '../../models/booking_arguments.dart';
import '../../services/job_contact_service.dart';
import 'job_chat_screen.dart';

class JobContactActions extends StatelessWidget {
  final AcceptedBooking booking;
  final bool mechanic;
  final bool enabled;
  const JobContactActions(
      {super.key,
      required this.booking,
      required this.mechanic,
      required this.enabled});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(children: [
      Expanded(
          child: OutlinedButton.icon(
        onPressed: enabled
            ? () => callAssignedPerson(context, booking, mechanic: mechanic)
            : null,
        icon: Icon(Icons.phone_rounded, color: colors.success, size: 20),
        label: const Text('Call'),
        style: OutlinedButton.styleFrom(
            foregroundColor: colors.onSurface,
            backgroundColor: colors.surfaceContainer,
            side: BorderSide(color: colors.outlineVariant),
            minimumSize: const Size(0, 48),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14))),
      )),
      const SizedBox(width: 12),
      Expanded(
          child: OutlinedButton.icon(
        onPressed: enabled
            ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) =>
                    JobChatScreen(booking: booking, mechanic: mechanic)))
            : null,
        icon: Icon(Icons.message_rounded, color: colors.primary, size: 20),
        label: const Text('Chat'),
        style: OutlinedButton.styleFrom(
            foregroundColor: colors.onSurface,
            backgroundColor: colors.surfaceContainer,
            side: BorderSide(color: colors.outlineVariant),
            minimumSize: const Size(0, 48),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14))),
      )),
    ]);
  }
}
