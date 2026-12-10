import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../presentation/active_session_screen/active_session_screen.dart';
import '../presentation/email_reports_screen/email_reports_screen.dart';
import '../presentation/gate_management_screen/gate_management_screen.dart';
import '../presentation/login_screen/login_screen.dart';
import '../presentation/manual_entry_screen/manual_entry_screen.dart';
import '../presentation/po_tracker_screen/po_tracker_screen.dart';
import '../presentation/privacy_policy_screen/privacy_policy_screen.dart';
import '../presentation/reset_password_screen/reset_password_screen.dart';
import '../presentation/tracks_screen/tracks_screen.dart';
import '../presentation/session_history_screen/project_selection_screen.dart';
import '../presentation/session_history_screen/session_history_screen.dart';
import '../presentation/settings_screen/settings_screen.dart';
import '../presentation/splash_screen/splash_screen.dart';
import '../services/engineer_auth_service.dart';
import '../widgets/app_scaffold.dart';
import '../presentation/monthly_invoices_screen/monthly_invoices_screen.dart';
import '../presentation/admin_screen/admin_screen.dart';
import '../presentation/project_updates_screen/project_updates_screen.dart';
import '../presentation/tyre_trends_screen/tyre_trends_screen.dart';
import '../presentation/instrumentation_screen/instrumentation_screen.dart';
import '../presentation/muster_screen/muster_screen.dart';
import '../presentation/test_cases_screen/test_cases_screen.dart';
import '../presentation/reconcile_screen/reconcile_screen.dart';
import '../presentation/approvals_screen/approvals_screen.dart';
import '../presentation/approvals_screen/field_account_guard.dart';
import '../presentation/item_register_screen/item_register_screen.dart';

class AppRoutes {
  static const String initial = '/';
  static const String splash = '/';
  static const String login = '/login';
  static const String resetPassword = '/reset-password';
  static const String projectSelection = '/project-selection';
  static const String activeSession = '/active-session-screen';
  static const String sessionHistory = '/session-history-screen';
  static const String gateManagement = '/gate-management-screen';
  static const String poTracker = '/po-tracker-screen';
  static const String resources = '/resources-screen';
  static const String emailReports = '/email-reports-screen';
  static const String manualEntry = '/manual-entry-screen';
  static const String privacyPolicy = '/privacy-policy';
  static const String settings = '/settings-screen';
  static const String monthlyInvoices = '/monthly-invoices-screen';
  static const String admin = '/admin-screen';
  static const String projectUpdates = '/project-updates-screen';
  static const String tyreTrends = '/tyre-trends-screen';
  static const String instrumentation = '/instrumentation-screen';
  static const String testCases = '/test-cases';
  static const String muster = '/muster-screen';
  // The daily log of individual track sessions. `sessionHistory` above is a
  // misnomer kept for its URL - that branch renders the Tracks screen.
  static const String dailyLog = '/daily-log-screen';
  // NATRAX month reconciliation: utilisation sheet -> questions -> invoice.
  static const String reconcile = '/reconcile-screen';
  // Entries from the TrackLog Field app, waiting for the owner (branch 16).
  static const String approvals = '/approvals-screen';
  // Items in / out: the tyre / vehicle / tool register (branch 17).
  static const String itemRegister = '/item-register-screen';
}


/// Bridges Supabase auth events to GoRouter's `refreshListenable`.
///
/// The redirect below reads `isSignedIn` synchronously, so on its own it is
/// only ever consulted during a navigation. A session dying mid-visit would
/// leave the user parked in the shell - signed out, every query failing, but
/// never routed to login.
///
/// Only a real change of signed-in state notifies. `onAuthStateChange` also
/// emits on every token renewal, and refreshing the router on those would
/// rebuild the shell for nothing.
class _AuthRefreshNotifier extends ChangeNotifier {
  _AuthRefreshNotifier() {
    _signedIn = EngineerAuthService.instance.isSignedIn;
    _sub = EngineerAuthService.instance.authStateChanges.listen((_) {
      final signedIn = EngineerAuthService.instance.isSignedIn;
      if (signedIn == _signedIn) return;
      _signedIn = signedIn;
      notifyListeners();
    });
  }

  bool _signedIn = false;
  late final StreamSubscription<dynamic> _sub;

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}

final _authRefreshNotifier = _AuthRefreshNotifier();

/// Tracks whether the app is mid password-reset.
///
/// A recovery link SIGNS THE USER IN. Without this the app simply opened the
/// dashboard, and the only way to change a password was Settings — which asks
/// for the current one, the thing they had forgotten. The flag survives until
/// a new password is saved, so a refresh or a stray tap cannot skip past it.
class _PasswordRecoveryNotifier extends ChangeNotifier {
  _PasswordRecoveryNotifier() {
    _sub = EngineerAuthService.instance.authStateChanges.listen((s) {
      if (s.event == AuthChangeEvent.passwordRecovery) {
        if (_recovering) return;
        _recovering = true;
        notifyListeners();
      } else if (s.event == AuthChangeEvent.signedOut && _recovering) {
        _recovering = false;
        notifyListeners();
      }
    });
  }

  bool _recovering = false;
  bool get recovering => _recovering;

  void clear() {
    if (!_recovering) return;
    _recovering = false;
    notifyListeners();
  }

  late final StreamSubscription<dynamic> _sub;

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}

final _passwordRecoveryNotifier = _PasswordRecoveryNotifier();

/// Called by the reset screen once a new password is saved, or abandoned.
void clearPasswordRecovery() => _passwordRecoveryNotifier.clear();

final GoRouter appRouter = GoRouter(
  initialLocation: AppRoutes.initial,
  refreshListenable:
      Listenable.merge([_authRefreshNotifier, _passwordRecoveryNotifier]),
  redirect: (context, state) {
    final isLoggedIn = EngineerAuthService.instance.isSignedIn;
    final isSplash = state.matchedLocation == AppRoutes.splash;
    final isLogin = state.matchedLocation == AppRoutes.login;
    final isReset = state.matchedLocation == AppRoutes.resetPassword;

    // Checked before the splash exemption: the recovery link lands on the
    // splash route, and letting it through would drop the user in the app
    // with no way to finish setting a password.
    if (_passwordRecoveryNotifier.recovering) {
      return isReset ? null : AppRoutes.resetPassword;
    }
    // Reached any other way, the screen has no recovery session behind it and
    // would fail on save, so it is not a page anyone can simply navigate to.
    if (isReset) return isLoggedIn ? AppRoutes.settings : AppRoutes.login;

    // Allow splash to always show first
    if (isSplash) return null;

    // If not logged in and not on login, redirect to login
    if (!isLoggedIn && !isLogin) return AppRoutes.login;

    // If logged in and on login, redirect to app
    // if (isLoggedIn && isLogin) {
    //   return kIsWeb ? AppRoutes.projectSelection : AppRoutes.activeSession;
    // }

    return null;
  },
  routes: [
    GoRoute(
      path: AppRoutes.initial,
      pageBuilder: (context, state) => CustomTransitionPage(
        key: state.pageKey,
        child: const SplashScreen(),
        transitionDuration: const Duration(milliseconds: 280),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          ),
          child: child,
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.login,
      pageBuilder: (context, state) => CustomTransitionPage(
        key: state.pageKey,
        child: const LoginScreen(),
        transitionDuration: const Duration(milliseconds: 300),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.resetPassword,
      pageBuilder: (context, state) => CustomTransitionPage(
        key: state.pageKey,
        child: const ResetPasswordScreen(),
        transitionDuration: const Duration(milliseconds: 300),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.privacyPolicy,
      pageBuilder: (context, state) => CustomTransitionPage(
        key: state.pageKey,
        child: const PrivacyPolicyScreen(),
        transitionDuration: const Duration(milliseconds: 280),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    ),

    GoRoute(
      path: AppRoutes.emailReports,
      pageBuilder: (context, state) => CustomTransitionPage(
        key: state.pageKey,
        child: const EmailReportsScreen(),
        transitionDuration: const Duration(milliseconds: 280),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    ),
    StatefulShellRoute.indexedStack(
      // FieldAccountGuard: a TrackLog Field (technician) account that is not
      // a writer sees "this account is for the field app" instead of the
      // tabs. Writers and managers pass straight through.
      builder: (context, state, navigationShell) =>
          FieldAccountGuard(child: AppScaffold(navigationShell: navigationShell)),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.activeSession,
              builder: (context, state) => const ActiveSessionScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.sessionHistory,
              builder: (context, state) => const TracksScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.gateManagement,
              builder: (context, state) => const GateManagementScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.manualEntry,
              builder: (context, state) => const ManualEntryScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.monthlyInvoices,
              builder: (context, state) => const MonthlyInvoicesScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.settings,
              builder: (context, state) => const SettingsScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.admin,
              builder: (context, state) => const AdminScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.projectUpdates,
              builder: (context, state) => const ProjectUpdatesScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.tyreTrends,
              builder: (context, state) => const TyreTrendsScreen(),
            ),
          ],
        ),
        // Branch 9: Instrumentation
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.instrumentation,
              builder: (context, state) => const InstrumentationScreen(),
            ),
          ],
        ),
        // Branch 10: Project Selection
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.projectSelection,
              builder: (context, state) => const ProjectSelectionScreen(),
            ),
          ],
        ),
        // Branch 11: Test Cases
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.testCases,
              builder: (context, state) => const TestCasesScreen(),
            ),
          ],
        ),
        // Branch 12: PO Tracker.
        // Was Testing Resources, whose tab was removed. Reused rather than
        // deleted: StatefulShellRoute addresses branches by index, so
        // removing one would shift Muster 13 -> 12 and Daily Log 14 -> 13 and
        // every nav entry pointing at them would open the wrong screen.
        //
        // The PO Tracker used to be a standalone route pushed from Settings.
        // A branch cannot share a path with a top-level GoRoute, so that one
        // is removed - it lives here now and is reached from the nav bar.
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.poTracker,
              builder: (context, state) => const PoTrackerScreen(),
            ),
          ],
        ),
        // Branch 13: Manpower muster
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.muster,
              builder: (context, state) => const MusterScreen(),
            ),
          ],
        ),
        // Branch 14: Daily log - the per-session history for the active
        // project. The screen was fully built but nothing routed to it, so
        // it was unreachable from either navigation bar.
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.dailyLog,
              builder: (context, state) => const SessionHistoryScreen(),
            ),
          ],
        ),
        // Branch 15: NATRAX reconciliation - upload the month's utilisation
        // sheet, answer what does not agree, tally the invoice, settle.
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.reconcile,
              builder: (context, state) => const ReconcileScreen(),
            ),
          ],
        ),
        // Branch 16: Approvals - entries sent from the TrackLog Field app,
        // approved or turned down by a writer (tab shown to writers only).
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.approvals,
              builder: (context, state) => const ApprovalsScreen(),
            ),
          ],
        ),
        // Branch 17: Items in / out - the tyre / vehicle / tool register
        // (10 Dec 2026). Writers only, like Approvals; technicians log from
        // the TrackLog Field app.
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AppRoutes.itemRegister,
              builder: (context, state) => const ItemRegisterScreen(),
            ),
          ],
        ),
      ],
    ),

  ],
);
