import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/widgets/screen_section.dart';
import '../../models/app_notification.dart';
import '../../models/bid_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/notification_controller.dart';
import '../../services/api_service.dart';
import '../../services/assignment_service.dart';
import '../../services/notification_service.dart';

class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context) {
    if (context.getInheritedWidgetOfExactType<UncontrolledProviderScope>() ==
        null) {
      return _button(context, 0);
    }
    return Consumer(builder: (context, ref, _) {
      final unread =
          ref.watch(notificationProvider.select((v) => v.unreadCount));
      return _button(context, unread);
    });
  }

  Widget _button(BuildContext context, int unread) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: IconButton(
        tooltip:
            unread == 0 ? 'Notifications' : 'Notifications, $unread unread',
        onPressed: () => context.push('/notifications'),
        icon: Badge(
          isLabelVisible: unread > 0,
          label: Text(unread > 99 ? '99+' : '$unread'),
          child: Icon(Icons.notifications_outlined, color: colors.onSurface),
        ),
      ),
    );
  }
}

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key, this.initialNotificationId});

  final String? initialNotificationId;

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(notificationProvider).refresh();
      final id = notificationIdFrom(widget.initialNotificationId);
      if (id != null) _openFromPush(id);
    });
  }

  Future<void> _openFromPush(String id) async {
    final auth = ref.read(authProvider);
    final epoch = auth.epoch;
    try {
      final item = await NotificationService().getById(id);
      if (mounted && auth.epoch == epoch) await _open(item);
    } on DioException catch (error) {
      if (!mounted || auth.epoch != epoch) return;
      final status = error.response?.statusCode;
      _message([401, 403, 404].contains(status)
          ? 'This notification is no longer available to your account.'
          : 'Could not open the notification. Refresh your inbox to retry.');
    } catch (_) {
      if (mounted && auth.epoch == epoch) {
        _message(
            'Could not open the notification. Refresh your inbox to retry.');
      }
    }
  }

  void _message(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _open(AppNotification item) async {
    if (_opening) return;
    setState(() => _opening = true);
    final auth = ref.read(authProvider);
    final epoch = auth.epoch;
    final mechanic = auth.role == 'mechanic';
    final router = GoRouter.of(context);
    bool current() => mounted && auth.epoch == epoch;
    try {
      final saved = await ref.read(notificationProvider).markRead(item);
      if (!current()) return;
      if (!saved) {
        _message('Could not mark this notification as read. Tap it to retry.');
        return;
      }
      if (mechanic && item.type.startsWith('documents_')) {
        router.push('/document-upload');
        return;
      }
      if (mechanic && item.type == 'approval_changed') {
        router.push('/mechanic-profile-edit');
        return;
      }
      final jobId = item.jobId;
      if (item.type == 'bid_declined') {
        _message('This request was assigned to another mechanic.');
        return;
      }
      if (mechanic && item.type == 'bid_expired') {
        _message('This bid is no longer open for acceptance.');
        return;
      }
      if (jobId == null) {
        _message('There is no related item to open.');
        return;
      }
      if (item.type.startsWith('dispute_')) {
        router.push('/jobs/$jobId/dispute');
        return;
      }
      if (mechanic && item.type == 'nearby_request') {
        final response = await ApiService.instance.dio.get(
            '/jobs/$jobId/opportunity',
            queryParameters: {'details': 'true'});
        final data = objectMap(objectMap(response.data)['data']);
        final request = objectMap(data['request']);
        if (!current()) return;
        if (data['isOpen'] == true && objectId(request['jobId']) == jobId) {
          router.push('/new-request-detail', extra: request);
        } else {
          _message('This request is no longer open for bids.');
        }
        return;
      }
      if (!mechanic &&
          [
            'bid_received',
            'bid_expired',
            'bid_withdrawn',
            'job_cancelled',
            'job_expired'
          ].contains(item.type)) {
        final response = await ApiService.instance.dio.get('/jobs/$jobId');
        final job = objectMap(objectMap(response.data)['data']);
        if (!current()) return;
        if (objectId(job['_id']) != jobId) throw const FormatException();
        if (['pending', 'bidding'].contains(job['status']) &&
            job['acceptedBidId'] == null) {
          router.push('/mechanics-found', extra: job);
          return;
        }
        if (job['status'] == 'cancelled') {
          router.push('/job-history');
          return;
        }
      }
      final booking = await AssignmentService.instance.load(jobId);
      if (!current()) return;
      final status = booking.job['status'];
      if (status == 'cancelled') {
        router.push(mechanic ? '/mechanic-history' : '/job-history');
      } else if (item.type == 'chat_message' &&
          (booking.isActive || status == 'completed')) {
        router.push('/job-chat', extra: booking);
      } else if (mechanic) {
        router.push(booking.isActive ? '/active-job' : '/mechanic-history',
            extra: booking.isActive ? booking : null);
      } else if (booking.isActive || status == 'completed') {
        router.push(
            ['in_progress', 'disputed', 'completed'].contains(status)
                ? '/job-in-progress'
                : '/live-tracking',
            extra: booking);
      } else {
        _message('This job is no longer available.');
      }
    } on AssignmentFailure catch (error) {
      if (current()) _message(error.message);
    } on DioException catch (error) {
      if (!current()) return;
      final status = error.response?.statusCode;
      _message(status == 403 && item.type == 'nearby_request'
          ? 'Go online within your service radius to open this request.'
          : [403, 404, 409].contains(status)
              ? 'This item is no longer available to your account.'
              : 'Could not open this item. Check your connection and retry.');
    } catch (_) {
      if (current()) _message('Could not open this item. Please retry.');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  IconData _icon(String type) => switch (type) {
        'dispute_open' ||
        'dispute_under_review' ||
        'dispute_resolved' =>
          Icons.gavel_outlined,
        'bid_received' ||
        'bid_accepted' ||
        'bid_declined' =>
          Icons.gavel_outlined,
        'nearby_request' => Icons.location_on_outlined,
        'chat_message' => Icons.chat_bubble_outline,
        'documents_approved' ||
        'documents_rejected' =>
          Icons.description_outlined,
        'approval_changed' => Icons.verified_user_outlined,
        'job_cancelled' => Icons.cancel_outlined,
        'job_completed' => Icons.check_circle_outline,
        'job_en_route' || 'job_arrived' => Icons.directions_car_outlined,
        _ => Icons.build_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(notificationProvider);
    final colors = Theme.of(context).colorScheme;
    final items = state.items;
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications'), actions: [
        TextButton(
          onPressed: state.unreadCount == 0 || state.markingAll
              ? null
              : () async {
                  final auth = ref.read(authProvider);
                  final epoch = auth.epoch;
                  final ok = await state.markAll();
                  if (mounted && auth.epoch == epoch && !ok) {
                    _message(
                        'Could not update notifications. Refresh to retry.');
                  }
                },
          child: const Text('Mark all read'),
        ),
      ]),
      body: Column(children: [
        if (state.loading || state.markingAll || _opening)
          const LinearProgressIndicator(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: state.refresh,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: items.length + 1,
              itemBuilder: (context, index) {
                if (index == items.length) {
                  if (state.error != null) {
                    return ListTile(
                      title: Text(state.error!),
                      trailing: TextButton(
                          onPressed: state.retry, child: const Text('Retry')),
                    );
                  }
                  if (state.hasMore) {
                    return Center(
                        child: TextButton(
                      onPressed: state.loading ? null : state.loadMore,
                      child: const Text('Load more'),
                    ));
                  }
                  if (items.isEmpty && !state.loading) {
                    return const SectionEmptyState(
                        icon: Icons.notifications_none_rounded,
                        title: 'No notifications yet.',
                        message: 'Updates about your jobs will appear here.');
                  }
                  return const SizedBox.shrink();
                }
                final item = items[index];
                return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      key: ValueKey(item.id),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      tileColor: item.unread
                          ? colors.primary.withValues(alpha: .09)
                          : null,
                      leading: IconTile(_icon(item.type),
                          tint: item.unread
                              ? colors.primary
                              : colors.onSurfaceVariant),
                      title: Text(item.title,
                          style: TextStyle(
                            fontWeight: item.unread
                                ? FontWeight.bold
                                : FontWeight.normal,
                          )),
                      subtitle: Text(
                          '${item.message}\n${DateFormat.yMMMd().add_jm().format(item.createdAt.toLocal())}'),
                      trailing: item.unread
                          ? Icon(Icons.circle,
                              size: 9,
                              color: colors.primary,
                              semanticLabel: 'Unread')
                          : null,
                      onTap: _opening ? null : () => _open(item),
                    ));
              },
            ),
          ),
        ),
      ]),
    );
  }
}
