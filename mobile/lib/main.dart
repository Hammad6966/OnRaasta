import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'core/theme/dark_theme.dart';
import 'core/navigation/app_back_button_dispatcher.dart';
import 'core/widgets/home_tab_scaffold.dart';
import 'core/theme/light_theme.dart';
import 'core/theme/onraasta_theme.dart';
import 'features/auth/splash_screen.dart';
import 'features/auth/role_selection_screen.dart';
import 'features/auth/signup_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/otp_screen.dart';
import 'models/registration_challenge.dart';
import 'features/user/user_home_screen.dart';
import 'features/user/safety_screen.dart';
import 'features/user/report_breakdown_screen.dart';
import 'features/user/bidding_routes.dart';
import 'features/mechanic/mechanic_home_screen.dart' show MechanicHomeWrapper;
import 'features/user/user_profile_screen.dart';
import 'features/user/obd_panel_screen.dart';
import 'features/user/job_history_screen.dart';
import 'features/shared/job_dispute_screen.dart';
import 'features/shared/job_files_screen.dart';
import 'features/mechanic/mechanic_profile_edit.dart';
import 'features/mechanic/mechanic_earnings_screen.dart';
import 'features/mechanic/document_upload_screen.dart';
import 'features/mechanic/mechanic_ratings_screen.dart';
import 'features/shared/notifications_screen.dart';
import 'features/shared/job_chat_screen.dart';
import 'models/booking_arguments.dart';
import 'providers/notification_controller.dart';
import 'providers/theme_provider.dart';
import 'services/auth_service.dart';
import 'services/push_notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Lock to portrait
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Load .env
  await dotenv.load(fileName: '.env');

  // Allow runtime font fetching
  GoogleFonts.config.allowRuntimeFetching = true;

  AuthService.instance.bindSocket();

  // Hydrate persisted theme before first frame
  const storage = FlutterSecureStorage();
  final themeNotifier = await ThemeNotifier.create(storage);

  runApp(
    ProviderScope(
      overrides: [
        themeProvider.overrideWith((_) => themeNotifier),
      ],
      child: const OnRaastaApp(),
    ),
  );
}

// ── Router ───────────────────────────────────────────────────────────────────

const _publicPaths = [
  '/splash',
  '/login',
  '/signup',
  '/otp',
  '/role-selection'
];

final _router = GoRouter(
  initialLocation: '/splash',
  debugLogDiagnostics: false,
  refreshListenable: AuthService.instance,
  redirect: (context, state) {
    if (AuthService.instance.status == SessionStatus.signedOut &&
        !_publicPaths.contains(state.uri.path)) {
      return '/login';
    }
    return null;
  },
  routes: [
    GoRoute(
      path: '/splash',
      builder: (_, __) => const SplashScreen(),
    ),
    GoRoute(
      path: '/role-selection',
      builder: (_, __) => const RoleSelectionScreen(),
    ),
    GoRoute(
      path: '/signup',
      builder: (_, state) {
        final role = (state.extra as String?) ?? 'user';
        return SignupScreen(role: role);
      },
    ),
    GoRoute(
      path: '/login',
      builder: (_, __) => const LoginScreen(),
    ),
    GoRoute(
      path: '/otp',
      redirect: (_, state) => state.extra is Map &&
              (state.extra as Map)['challenge'] is RegistrationChallenge
          ? null
          : '/login',
      builder: (_, state) {
        final extra = state.extra as Map<String, dynamic>? ?? {};
        return OtpScreen(
          phone: extra['phone'] as String? ?? '',
          challenge: extra['challenge'] as RegistrationChallenge,
        );
      },
    ),
    GoRoute(
      path: '/user-home',
      builder: (_, __) => const UserHomeWrapper(),
    ),
    GoRoute(
      path: '/notifications',
      builder: (_, state) => NotificationsScreen(
          initialNotificationId: state.uri.queryParameters['notificationId']),
    ),
    GoRoute(
      path: '/safety',
      redirect: (_, __) =>
          AuthService.instance.role == 'mechanic' ? '/mechanic-home' : null,
      builder: (_, state) => SafetyScreen(
          jobId: state.extra is String ? state.extra as String : null),
    ),
    GoRoute(
      path: '/job-chat',
      builder: (_, state) {
        final booking = AcceptedBooking.tryParse(state.extra);
        return booking == null
            ? const InvalidBiddingArgumentsPage()
            : JobChatScreen(
                booking: booking,
                mechanic: AuthService.instance.role == 'mechanic',
              );
      },
    ),
    GoRoute(
      path: '/report-breakdown',
      builder: (_, __) => const ReportBreakdownScreen(),
    ),
    GoRoute(
      path: '/mechanics-found',
      builder: (_, state) => mechanicsFoundPage(state.extra),
    ),
    GoRoute(
      path: '/mechanic-profile',
      builder: (_, state) => mechanicProfilePage(state.extra),
    ),
    GoRoute(
      path: '/live-tracking',
      builder: (_, state) => liveTrackingPage(state.extra),
    ),
    GoRoute(
      path: '/user-profile',
      builder: (_, __) => const UserProfileScreen(),
    ),
    GoRoute(
      path: '/obd-diagnostics',
      redirect: (_, __) =>
          AuthService.instance.role == 'mechanic' ? '/mechanic-home' : null,
      builder: (_, __) => const ObdPanelScreen(),
    ),
    GoRoute(
      path: '/mechanic-home',
      builder: (_, __) => const MechanicHomeWrapper(),
    ),
    GoRoute(
      path: '/new-request-detail',
      builder: (_, state) {
        return opportunityPage(state.extra);
      },
    ),
    GoRoute(
      path: '/submit-bid',
      builder: (_, state) {
        return opportunityPage(state.extra, submit: true);
      },
    ),
    GoRoute(
      path: '/job-in-progress',
      builder: (context, state) => jobInProgressPage(state.extra),
    ),
    GoRoute(
      path: '/active-job',
      builder: (_, state) {
        return activeJobPage(state.extra);
      },
    ),
    GoRoute(
      path: '/rate-review',
      builder: (_, state) {
        return rateReviewPage(state.extra);
      },
    ),
    GoRoute(
      path: '/jobs/:id/files',
      builder: (_, state) => JobFilesScreen(
        key: ValueKey(state.pathParameters['id']),
        jobId: state.pathParameters['id']!,
      ),
    ),
    GoRoute(
      path: '/jobs/:id/dispute',
      builder: (_, state) => JobDisputeScreen(
        key: ValueKey(state.pathParameters['id']),
        jobId: state.pathParameters['id']!,
      ),
    ),
    GoRoute(
      path: '/job-history',
      builder: (_, __) => const JobHistoryScreen(),
    ),
    GoRoute(
      path: '/mechanic-profile-edit',
      builder: (_, __) => const MechanicProfileEditScreen(),
    ),
    GoRoute(
      path: '/mechanic-history',
      builder: (_, __) => const JobHistoryScreen(mechanic: true),
    ),
    GoRoute(
      path: '/mechanic-earnings',
      builder: (_, __) => const MechanicEarningsScreen(),
    ),
    GoRoute(
      path: '/document-upload',
      builder: (_, __) => const DocumentUploadScreen(),
    ),
    GoRoute(
      path: '/mechanic-ratings',
      builder: (_, __) => const MechanicRatingsScreen(),
    ),
  ],
);

// ── User home wrapper (bottom nav shell) ─────────────────────────────────────

class UserHomeWrapper extends StatelessWidget {
  const UserHomeWrapper({super.key});

  static const _pages = <Widget>[
    UserHomeScreen(),
    JobHistoryScreen(),
    UserProfileScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return HomeTabScaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      pages: _pages,
      navigationColor: theme.colorScheme.surface,
      selectedColor: theme.colorScheme.primary,
      unselectedColor: theme.colorScheme.onSurfaceVariant,
      items: const [
        BottomNavigationBarItem(icon: Icon(Icons.home_rounded), label: 'Home'),
        BottomNavigationBarItem(
            icon: Icon(Icons.history_rounded), label: 'History'),
        BottomNavigationBarItem(
            icon: Icon(Icons.person_rounded), label: 'Profile'),
      ],
    );
  }
}

// ── App root ─────────────────────────────────────────────────────────────────

final _backButtonDispatcher = AppBackButtonDispatcher(_router);

class OnRaastaApp extends ConsumerStatefulWidget {
  const OnRaastaApp({super.key});

  @override
  ConsumerState<OnRaastaApp> createState() => _OnRaastaAppState();
}

class _OnRaastaAppState extends ConsumerState<OnRaastaApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late final PushNotificationService _push;
  String? _pendingPush;
  bool _hadSession = false;

  @override
  void initState() {
    super.initState();
    final auth = AuthService.instance;
    _hadSession = auth.status == SessionStatus.authenticated;
    auth.addListener(_sessionChanged);
    _router.routeInformationProvider.addListener(_openPendingPush);
    _push = PushNotificationService(
      auth: auth,
      refreshInbox: () => ref.read(notificationProvider).onPushReceived(),
      showForeground: _showUpdate,
      openNotification: _queuePush,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _push.start();
    });
  }

  void _sessionChanged() {
    final status = AuthService.instance.status;
    if (status == SessionStatus.signedOut && _hadSession) {
      _hadSession = false;
      _pendingPush = null;
      _messenger.currentState?.clearSnackBars();
    }
    if (status == SessionStatus.authenticated) _hadSession = true;
    _openPendingPush();
  }

  void _showUpdate(String id) {
    final path = _router.routeInformationProvider.value.uri.path;
    if (_publicPaths.contains(path) || path == '/notifications') return;
    final epoch = AuthService.instance.epoch;
    _messenger.currentState?.showSnackBar(SnackBar(
      content: const Text('You have a new OnRaasta update.'),
      action: SnackBarAction(
          label: 'View',
          onPressed: () {
            if (AuthService.instance.epoch == epoch) _queuePush(id);
          }),
    ));
  }

  void _queuePush(String id) {
    _pendingPush = id;
    _openPendingPush();
  }

  bool get _canOpenPush =>
      mounted &&
      _pendingPush != null &&
      AuthService.instance.status == SessionStatus.authenticated &&
      !_publicPaths.contains(_router.routeInformationProvider.value.uri.path);

  void _openPendingPush() {
    if (!_canOpenPush) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canOpenPush) return;
      final id = _pendingPush!;
      _pendingPush = null;
      _router.push(
          Uri(path: '/notifications', queryParameters: {'notificationId': id})
              .toString());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    AuthService.instance.removeListener(_sessionChanged);
    _router.routeInformationProvider.removeListener(_openPendingPush);
    _push.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeProvider);
    ref.watch(notificationProvider.select((_) => null));

    return MaterialApp.router(
      title: 'OnRaasta',
      scaffoldMessengerKey: _messenger,
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: themeMode,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: onRaastaSystemUi(Theme.of(context)),
        child: child!,
      ),
      routerDelegate: _router.routerDelegate,
      routeInformationParser: _router.routeInformationParser,
      routeInformationProvider: _router.routeInformationProvider,
      backButtonDispatcher: _backButtonDispatcher,
    );
  }
}
