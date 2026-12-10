import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import './app_navigation.dart';
import '../routes/app_routes.dart';
import '../services/approvals_watch.dart';
import '../services/engineer_auth_service.dart';
import '../services/field_submission_service.dart';
import '../services/project_registry.dart';
import '../theme/admin_tone.dart';
import '../theme/app_theme.dart';

class AppScaffold extends StatelessWidget {
  final StatefulNavigationShell navigationShell;

  /// The light bar's role read, handed to [AppNavigation]: a widget test has
  /// no database.
  @visibleForTesting
  final Future<NavRole> Function()? loadRole;

  const AppScaffold({required this.navigationShell, this.loadRole, super.key});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 900;
    final light = context.isLight;

    if (isWide) {
      // The Android app on a tablet keeps the dark look: its rail is drawn
      // dark throughout.
      return light
          ? Theme(
              data: AppTheme.darkTheme,
              child: _WideScaffold(navigationShell: navigationShell),
            )
          : _WideScaffold(navigationShell: navigationShell);
    }
    if (light) return _buildLight(context);

    return Scaffold(
      extendBody: true,
      backgroundColor: const Color(0xFF050811),
      body: Stack(
        children: [
          // Goodyear background image with dark overlay — applied globally
          Positioned.fill(
            child: Image.asset(
              'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png',
              fit: BoxFit.cover,
              semanticLabel: 'Goodyear racing team wallpaper',
            ),
          ),
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0xFF042024).withAlpha(225), // Premium deep teal-green gradient start
                    const Color(0xFF030712).withAlpha(245), // Dark space black gradient end
                  ],
                  stops: const [0.0, 0.7],
                ),
              ),
            ),
          ),
          navigationShell,
        ],
      ),
      bottomNavigationBar:
          AppNavigation(navigationShell: navigationShell, loadRole: loadRole),
    );
  }

  /// Pages drawn for the light theme: the four on the app's bar - Projects,
  /// Settings, Muster and Approvals (Muster and Approvals pick their colours
  /// by the theme's brightness, in muster_palette.dart and
  /// approvals_style.dart). Every other page is still drawn dark
  /// throughout, so in the light Android app it keeps the dark theme and
  /// the dark wallpaper, exactly as before, until it gets its own light
  /// look: the Analyser and the PO Tracker, which the Projects page opens.
  /// By the page on top, not the tab: a programme card pushes the Analyser
  /// onto the Projects tab. Add a page here when it reads well on light.
  static const _lightPages = {
    AppRoutes.projectSelection,
    AppRoutes.settings,
    AppRoutes.muster,
    AppRoutes.approvals,
  };

  /// The Android app's frame (the owner, 9 Dec 2026: "make it light the
  /// admin app"): a plain light page under the light bar.
  Widget _buildLight(BuildContext context) {
    final router = GoRouter.of(context);
    return ListenableBuilder(
      listenable: router.routerDelegate,
      builder: (context, _) =>
          _lightFrame(context, dark: !_lightPages.contains(router.state.uri.path)),
    );
  }

  Widget _lightFrame(BuildContext context, {required bool dark}) {
    final darkPage = dark;
    return Scaffold(
      extendBody: true,
      backgroundColor: darkPage ? const Color(0xFF050811) : LightTone.page,
      body: Stack(
        children: [
          if (darkPage) ...[
            Positioned.fill(
              child: Image.asset(
                'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png',
                fit: BoxFit.cover,
                semanticLabel: 'Goodyear racing team wallpaper',
              ),
            ),
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      const Color(0xFF042024).withAlpha(225),
                      const Color(0xFF030712).withAlpha(245),
                    ],
                    stops: const [0.0, 0.7],
                  ),
                ),
              ),
            ),
          ],
          // Keyed, so the pages keep their state when the wallpaper comes
          // and goes in front of them.
          KeyedSubtree(
            key: const ValueKey('app-pages'),
            child: Theme(
              data: darkPage ? AppTheme.darkTheme : Theme.of(context),
              child: navigationShell,
            ),
          ),
        ],
      ),
      bottomNavigationBar:
          AppNavigation(navigationShell: navigationShell, loadRole: loadRole),
    );
  }
}

/// Wide-screen layout: persistent left rail navigation + content area.
class _WideScaffold extends StatefulWidget {
  final StatefulNavigationShell navigationShell;
  const _WideScaffold({required this.navigationShell});

  @override
  State<_WideScaffold> createState() => _WideScaffoldState();
}

class _WideScaffoldState extends State<_WideScaffold> {
  bool _isManager = false;

  /// Whether this account may write, per public.tracklog_writers - the same
  /// table every RLS write policy checks. Starts false so a read-only user
  /// never sees Manual Entry flash into view before the check returns.
  bool _canWrite = false;
  EngineerProfile? _profile;

  /// Re-reads the Approvals badge every few minutes (writers only).
  Timer? _pendingPoll;

  @override
  void initState() {
    super.initState();
    _loadRole();
    // Programmes added from the app, so every picker offers them wherever
    // the session starts - not only once the Projects screen has loaded.
    ProjectRegistry.instance.load();
  }

  @override
  void dispose() {
    _pendingPoll?.cancel();
    super.dispose();
  }

  Future<void> _loadRole() async {
    final profile = await EngineerAuthService.instance.getCurrentProfile();
    final canWrite = await EngineerAuthService.instance.canWrite();
    if (mounted) {
      setState(() {
        _profile = profile;
        _isManager = profile?.userRole == 'manager';
        _canWrite = canWrite;
      });
      if (canWrite) _startPendingPoll();
    }
  }

  /// Field-app entries waiting for approval, for the badge. A missing table
  /// (migration not applied) leaves the count at 0: no badge, no error.
  void _startPendingPoll() {
    // Phone notification in TrackLog Admin (Android only; a no-op on web).
    unawaited(ApprovalsWatch.start());
    FieldSubmissionService.instance.refreshPendingCount();
    _pendingPoll?.cancel();
    _pendingPoll = Timer.periodic(const Duration(minutes: 3),
        (_) => FieldSubmissionService.instance.refreshPendingCount());
  }

  List<_NavItem> _getItems() {
    final items = <_NavItem>[];
    
    // 0. Projects
    items.add(const _NavItem(
      icon: Icons.workspaces_outlined,
      activeIcon: Icons.workspaces,
      label: 'Projects',
      branch: 10,
    ));

    // 1. Analyser
    items.add(const _NavItem(
      icon: Icons.analytics_outlined,
      activeIcon: Icons.analytics_rounded,
      label: 'Analyser',
      branch: 4,
    ));

    // 1b. History (branch 14) - hidden from the web rail at the user's request
    // (13 Nov 2026): the Analyser's month table covers it. The route and the
    // screen stay, and mobile still has the tab; put this item back to show
    // it on web again.

    // 2. Sessions (mobile only, center tab)
    if (!kIsWeb) {
      items.add(const _NavItem(
        icon: Icons.play_circle_outline_rounded,
        activeIcon: Icons.play_circle_filled_rounded,
        label: 'Sessions',
        branch: 0,
      ));
    }

    // 3. Tracks - hidden from the web rail at the user's request (12 Nov
    // 2026). The route (branch 1) and the screen stay, and mobile still has
    // the tab; put this item back to show it on web again.

    // 4. Manual Entry - owners only.
    //
    // Hidden rather than disabled: a read-only user has nothing to do on that
    // screen, and every save would be refused by RLS anyway. The database is
    // the boundary; this only stops the app offering a dead end.
    if (_canWrite) {
      items.add(const _NavItem(
        icon: Icons.edit_note_outlined,
        activeIcon: Icons.edit_note_rounded,
        label: 'Manual Entry',
        branch: 3,
      ));
      // 4b. Approvals - entries from the TrackLog Field app, writers only
      // (they are the ones the database lets approve). Mobile has it too.
      items.add(_NavItem(
        icon: Icons.approval_outlined,
        activeIcon: Icons.approval,
        label: 'Approvals',
        branch: 16,
        badge: FieldSubmissionService.instance.pendingCount,
      ));
      // 4c. Items in / out - the tyre / vehicle / tool register (10 Dec
      // 2026), writers only like Approvals.
      items.add(const _NavItem(
        icon: Icons.inventory_2_outlined,
        activeIcon: Icons.inventory_2,
        label: 'Items',
        branch: 17,
      ));
    }

    // 5. Settings
    items.add(const _NavItem(
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings,
      label: 'Settings',
      branch: 5,
    ));

    // 6. Admin
    if (_isManager) {
      items.add(const _NavItem(
        icon: Icons.admin_panel_settings_outlined,
        activeIcon: Icons.admin_panel_settings_rounded,
        label: 'Admin',
        branch: 6,
      ));
    }

    // 7. Updates, then Instruments
    //
    // Updates (branch 7) is back on the web rail (7 Dec 2026): it now carries
    // the NATRAX mail log and each utilisation sheet's reconciliation, next
    // to the project posts. Trends (branch 8) stays hidden from the web rail;
    // its route still exists and the screen still builds, so restoring it is
    // putting its _NavItem back. Mobile lists both; see app_navigation.dart.
    if (kIsWeb) {
      items.addAll([
        const _NavItem(
          icon: Icons.campaign_outlined,
          activeIcon: Icons.campaign,
          label: 'Updates',
          branch: 7,
        ),
        const _NavItem(
          icon: Icons.precision_manufacturing_outlined,
          activeIcon: Icons.precision_manufacturing,
          label: 'Instruments',
          branch: 9,
        ),
      ]);
    }

    // 8. Test Cases
    items.add(const _NavItem(
      icon: Icons.checklist_rtl_outlined,
      activeIcon: Icons.checklist_rtl,
      label: 'Test Cases',
      branch: 11,
    ));

    // 9. PO Tracker - purchase orders, drawdown and attachments. Moved out
    // of Settings, which is where it used to be buried.
    items.add(const _NavItem(
      icon: Icons.receipt_long_outlined,
      activeIcon: Icons.receipt_long,
      label: 'PO Tracker',
      branch: 12,
    ));

    // 10. Muster - daily contract manpower headcount.
    items.add(const _NavItem(
      icon: Icons.how_to_reg_outlined,
      activeIcon: Icons.how_to_reg,
      label: 'Muster',
      branch: 13,
    ));

    // 11. Reconcile - NATRAX utilisation sheet against our record, then
    // against the invoice, one month at a time.
    items.add(const _NavItem(
      icon: Icons.fact_check_outlined,
      activeIcon: Icons.fact_check,
      label: 'Reconcile',
      branch: 15,
    ));

    return items;
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.navigationShell.currentIndex;
    final items = _getItems();

    return Scaffold(
      backgroundColor: const Color(0xFF050811),
      body: Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png',
              fit: BoxFit.cover,
              semanticLabel: 'Goodyear racing team wallpaper',
            ),
          ),
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0xFF042024).withAlpha(225), // Premium deep teal-green gradient start
                    const Color(0xFF030712).withAlpha(245), // Dark space black gradient end
                  ],
                  stops: const [0.0, 0.7],
                ),
              ),
            ),
          ),
          Row(
            children: [
              // Left rail
              ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                  child: Container(
                    width: 220,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A1025).withAlpha(153),
                      border: Border(
                        right: BorderSide(
                          color: const Color(0xFF849495).withAlpha(50),
                          width: 1,
                        ),
                      ),
                    ),
                    child: SafeArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 24),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Row(
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFF00F3FF,
                                    ).withAlpha(30),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: const Color(
                                        0xFF00F3FF,
                                      ).withAlpha(80),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.track_changes,
                                    color: Color(0xFF00F3FF),
                                    size: 18,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                const Text(
                                  'TrackLog',
                                  style: TextStyle(
                                    fontFamily: 'Space Grotesk',
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFFdfe2f0),
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 32),
                          // Scrolls, so the last tabs are never cut off on a
                          // shorter window — Reconcile, the twelfth, was out of
                          // reach below the profile on a laptop screen.
                          Expanded(
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final item in items)
                                    _RailItem(
                                      item: item,
                                      isActive: item.branch == current,
                                      onTap: () {
                                        widget.navigationShell.goBranch(
                                          item.branch,
                                          initialLocation: item.branch == current,
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (_profile != null || EngineerAuthService.instance.currentUser != null)
                            _buildProfileSection(context),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Content
              Expanded(child: widget.navigationShell),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProfileSection(BuildContext context) {
    final name = _profile?.engineerName ??
        EngineerAuthService.instance.currentUser?.email?.split('@').first ??
        'User';
    final role = _profile?.department ?? (_isManager ? 'Manager' : 'Engineer');
    final initials = name.isNotEmpty
        ? name.substring(0, name.length < 2 ? name.length : 2).toUpperCase()
        : 'U';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      margin: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1025).withAlpha(150),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF849495).withAlpha(60),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFF00F3FF).withAlpha(30),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF00F3FF).withAlpha(85),
                    width: 1.5,
                  ),
                ),
                child: Center(
                  child: Text(
                    initials,
                    style: const TextStyle(
                      fontFamily: 'Space Grotesk',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF00F3FF),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFdfe2f0),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      role,
                      style: const TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF6B7490),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(color: Color(0xFF3a494b)),
          const SizedBox(height: 8),
          InkWell(
            onTap: () async {
              await EngineerAuthService.instance.signOut();
              if (context.mounted) {
                context.go('/login');
              }
            },
            borderRadius: BorderRadius.circular(8),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.logout_rounded,
                    color: Color(0xFFFFB4AB),
                    size: 16,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Logout',
                    style: TextStyle(
                      fontFamily: 'Space Grotesk',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFFB4AB),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}


class _RailItem extends StatelessWidget {
  final _NavItem item;
  final bool isActive;
  final VoidCallback onTap;

  const _RailItem({
    required this.item,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isActive
              ? const Color(0xFF00F3FF).withAlpha(30)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isActive
              ? Border.all(color: const Color(0xFF00F3FF).withAlpha(80))
              : null,
        ),
        child: Row(
          children: [
            Icon(
              isActive ? item.activeIcon : item.icon,
              color: isActive
                  ? const Color(0xFF00F3FF)
                  : const Color(0xFF6B7490),
              size: 20,
            ),
            const SizedBox(width: 12),
            Text(
              item.label,
              style: TextStyle(
                fontFamily: 'Space Grotesk',
                fontSize: 13,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive
                    ? const Color(0xFF00F3FF)
                    : const Color(0xFF6B7490),
              ),
            ),
            if (item.badge != null) ...[
              const Spacer(),
              ValueListenableBuilder<int>(
                valueListenable: item.badge!,
                builder: (context, n, _) => n <= 0
                    ? const SizedBox.shrink()
                    : Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFB547),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$n',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Colors.black,
                          ),
                        ),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int branch;

  /// A count shown on the item when above zero (Approvals: entries waiting).
  final ValueListenable<int>? badge;
  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.branch,
    this.badge,
  });
}
