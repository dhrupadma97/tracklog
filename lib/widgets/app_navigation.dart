import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../core/app_export.dart';
import '../services/approvals_watch.dart';
import '../services/engineer_auth_service.dart';
import '../services/field_submission_service.dart';
import '../services/project_registry.dart';

// V4 Premium — Glow Pill + Bounce + Gradient + Teal top-accent — LOCKED
class AppNavigation extends StatefulWidget {
  final StatefulNavigationShell navigationShell;
  const AppNavigation({required this.navigationShell, super.key});

  @override
  State<AppNavigation> createState() => _AppNavigationState();
}

class _AppNavigationState extends State<AppNavigation>
    with TickerProviderStateMixin {
  late AnimationController _pillController;
  final Map<int, AnimationController> _bounceControllers = {};
  int _lastIndex = 0;
  bool _isManager = false;

  /// Whether this account may write, per public.tracklog_writers - the same
  /// table every RLS write policy checks. Starts false so a read-only user
  /// never sees Manual Entry flash into view before the check returns.
  bool _canWrite = false;

  List<_TabSpec> get _tabs {
    final list = <_TabSpec>[];

    // 0. Projects
    list.add(const _TabSpec(
      icon: 'workspaces_outlined',
      selectedIcon: 'workspaces',
      label: 'Projects',
      branchIndex: -1,
    ));

    // 1. Analyser
    list.add(const _TabSpec(
      icon: 'analytics',
      selectedIcon: 'analytics',
      label: 'Analyser',
      branchIndex: 4,
    ));

    // 1b. History - history for the active project (tracks, manpower, workshop).
    list.add(const _TabSpec(
      icon: 'receipt_long_outlined',
      selectedIcon: 'receipt_long',
      label: 'History',
      branchIndex: 14,
    ));

    // 2. Sessions (mobile only, center tab)
    if (!kIsWeb) {
      list.add(const _TabSpec(
        icon: 'play_circle_outline',
        selectedIcon: 'play_circle',
        label: 'Sessions',
        branchIndex: 0,
      ));
    }

    // 3. Tracks (web only)
    if (kIsWeb) {
      list.add(const _TabSpec(
        icon: 'map',
        selectedIcon: 'map',
        label: 'Tracks',
        branchIndex: 1,
      ));
    }

    // 4. Manual Entry - owners only, matching the web rail.
    if (_canWrite) {
      list.add(const _TabSpec(
        icon: 'edit_note',
        selectedIcon: 'edit_note',
        label: 'Manual Entry',
        branchIndex: 3,
      ));
      // 4b. Approvals - entries from the TrackLog Field app, writers only,
      // matching the web rail. The badge is the number waiting.
      list.add(_TabSpec(
        icon: 'approval_outlined',
        selectedIcon: 'approval',
        label: 'Approvals',
        branchIndex: 16,
        badge: FieldSubmissionService.instance.pendingCount,
      ));
    }

    // 5. Settings
    list.add(const _TabSpec(
      icon: 'settings',
      selectedIcon: 'settings',
      label: 'Settings',
      branchIndex: 5,
    ));

    // 6. Admin
    if (_isManager) {
      list.add(const _TabSpec(
        icon: 'admin_panel_settings',
        selectedIcon: 'admin_panel_settings',
        label: 'Admin',
        branchIndex: 6,
      ));
    }

    // 7. Updates & Trends (web only)
    if (kIsWeb) {
      list.addAll([
        const _TabSpec(
          icon: 'campaign',
          selectedIcon: 'campaign',
          label: 'Updates',
          branchIndex: 7,
        ),
        const _TabSpec(
          icon: 'trending_up',
          selectedIcon: 'trending_up',
          label: 'Trends',
          branchIndex: 8,
        ),
      ]);
    }

    // 8. Instruments (web + mobile) — instrumentation setup planner
    list.add(const _TabSpec(
      icon: 'precision_manufacturing',
      selectedIcon: 'precision_manufacturing',
      label: 'Instruments',
      branchIndex: 9,
    ));

    // 9. Test Cases
    list.add(const _TabSpec(
      icon: 'checklist_rtl_outlined',
      selectedIcon: 'checklist_rtl',
      label: 'Test Cases',
      branchIndex: 11,
    ));

    // 10. PO Tracker — purchase orders, drawdown and attachments.
    list.add(const _TabSpec(
      icon: 'receipt_long_outlined',
      selectedIcon: 'receipt_long',
      label: 'PO Tracker',
      branchIndex: 12,
    ));

    // 11. Muster — daily contract manpower headcount. Filled in from site, so
    // it stays on mobile as well as web.
    list.add(const _TabSpec(
      icon: 'how_to_reg_outlined',
      selectedIcon: 'how_to_reg',
      label: 'Muster',
      branchIndex: 13,
    ));

    // 12. Reconcile — NATRAX utilisation sheet and invoice, month by month.
    list.add(const _TabSpec(
      icon: 'fact_check_outlined',
      selectedIcon: 'fact_check',
      label: 'Reconcile',
      branchIndex: 15,
    ));

    return list;
  }

  @override
  void initState() {
    super.initState();
    _pillController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _loadRole();
    ProjectRegistry.instance.load();
  }

  void _ensureBounceController(int index) {
    if (!_bounceControllers.containsKey(index)) {
      _bounceControllers[index] = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 400),
      );
    }
  }

  Future<void> _loadRole() async {
    final profile = await EngineerAuthService.instance.getCurrentProfile();
    final canWrite = await EngineerAuthService.instance.canWrite();
    if (mounted) {
      setState(() {
        _isManager = profile?.userRole == 'manager';
        _canWrite = canWrite;
      });
      if (canWrite) _startPendingPoll();
    }
  }

  /// Re-reads the Approvals badge every few minutes (writers only).
  Timer? _pendingPoll;

  /// A missing table (migration not applied) leaves the count at 0: no
  /// badge, no error.
  void _startPendingPoll() {
    // Phone notification in TrackLog Admin. A phone (under 900 px) is built
    // with this navigation, not AppScaffold's wide one, so it must start here
    // too. Android only; a no-op on the website; safe to call twice.
    unawaited(ApprovalsWatch.start());
    FieldSubmissionService.instance.refreshPendingCount();
    _pendingPoll?.cancel();
    _pendingPoll = Timer.periodic(const Duration(minutes: 3),
        (_) => FieldSubmissionService.instance.refreshPendingCount());
  }

  @override
  void dispose() {
    _pendingPoll?.cancel();
    _pillController.dispose();
    for (final c in _bounceControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onTap(int visualIndex) {
    final spec = _tabs[visualIndex];
    if (spec.branchIndex == null) return;

    // Trigger bounce
    _ensureBounceController(visualIndex);
    _bounceControllers[visualIndex]!.forward(from: 0);

    if (visualIndex != _lastIndex) {
      _lastIndex = visualIndex;
      _pillController.forward(from: 0);
    }
    setState(() {});
    if (spec.branchIndex == -1) {
      context.go('/project-selection');
    } else {
      widget.navigationShell.goBranch(
        spec.branchIndex!,
        initialLocation: spec.branchIndex == widget.navigationShell.currentIndex,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentBranch = widget.navigationShell.currentIndex;
    final tabs = _tabs;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Stack(
          children: [
            // Ambient glow under active tab
            _buildAmbientGlow(tabs, currentBranch, context),
            // Main nav container
            ClipRRect(
              borderRadius: BorderRadius.circular(36),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
                child: Container(
                  height: 68,
                  decoration: BoxDecoration(
                    color: const Color(0xFF080E1E).withAlpha(210),
                    borderRadius: BorderRadius.circular(36),
                    border: Border.all(
                      color: const Color(0xFF00F3FF).withAlpha(28),
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(140),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                      BoxShadow(
                        color: const Color(0xFF7000FF).withAlpha(18),
                        blurRadius: 24,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Stack(
                    children: [
                      // Teal top-accent gradient line
                      Positioned(
                        top: 0,
                        left: 24,
                        right: 24,
                        child: Container(
                          height: 1,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.transparent,
                                const Color(0xFF00F3FF).withAlpha(180),
                                const Color(0xFF7000FF).withAlpha(120),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.35, 0.65, 1.0],
                            ),
                          ),
                        ),
                      ),
                      // Tab items
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: List.generate(tabs.length, (i) {
                          _ensureBounceController(i);
                          final spec = tabs[i];
                          final state = GoRouterState.of(context);
                          final isProjectSelection =
                              state.matchedLocation == '/project-selection';
                          final isActive = spec.branchIndex == -1
                              ? isProjectSelection
                              : (spec.branchIndex != null &&
                                  spec.branchIndex == currentBranch &&
                                  !isProjectSelection);
                          final isStub = spec.branchIndex == null;

                          return Expanded(
                            child: GestureDetector(
                              onTap: () => _onTap(i),
                              behavior: HitTestBehavior.opaque,
                              child: AnimatedOpacity(
                                opacity: isStub ? 0.35 : 1.0,
                                duration: const Duration(milliseconds: 200),
                                child: _buildTabItem(
                                  spec: spec,
                                  isActive: isActive,
                                  bounceController: _bounceControllers[i]!,
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAmbientGlow(
      List<_TabSpec> tabs, int currentBranch, BuildContext context) {
    // Find active tab position for glow
    final state = GoRouterState.of(context);
    final isProjectSelection = state.matchedLocation == '/project-selection';
    int activeIdx = 0;
    for (int i = 0; i < tabs.length; i++) {
      final spec = tabs[i];
      final active = spec.branchIndex == -1
          ? isProjectSelection
          : (spec.branchIndex != null &&
              spec.branchIndex == currentBranch &&
              !isProjectSelection);
      if (active) {
        activeIdx = i;
        break;
      }
    }
    final fraction = tabs.isEmpty ? 0.5 : (activeIdx + 0.5) / tabs.length;

    return Positioned(
      bottom: 4,
      left: 0,
      right: 0,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOutCubic,
        height: 40,
        child: Align(
          alignment: Alignment(fraction * 2 - 1, 0),
          child: Container(
            width: 60,
            height: 40,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  const Color(0xFF00F3FF).withAlpha(55),
                  const Color(0xFF7000FF).withAlpha(20),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.5, 1.0],
              ),
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabItem({
    required _TabSpec spec,
    required bool isActive,
    required AnimationController bounceController,
  }) {
    return AnimatedBuilder(
      animation: bounceController,
      builder: (context, child) {
        // Elastic bounce: scale 1 → 1.2 → 0.95 → 1.0
        final t = bounceController.value;
        double scale = 1.0;
        if (t < 0.3) {
          scale = 1.0 + (t / 0.3) * 0.2;
        } else if (t < 0.6) {
          scale = 1.2 - ((t - 0.3) / 0.3) * 0.25;
        } else {
          scale = 0.95 + ((t - 0.6) / 0.4) * 0.05;
        }
        return Transform.scale(
          scale: scale,
          child: child,
        );
      },
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Icon with glow pill (and, for Approvals, the count waiting over
          // its corner - drawn on top, so the bar's height never changes).
          Stack(clipBehavior: Clip.none, children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              gradient: isActive
                  ? LinearGradient(
                      colors: [
                        const Color(0xFF00F3FF).withAlpha(40),
                        const Color(0xFF7000FF).withAlpha(25),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
              color: isActive ? null : Colors.transparent,
              borderRadius: BorderRadius.circular(22),
              border: isActive
                  ? Border.all(
                      color: const Color(0xFF00F3FF).withAlpha(70),
                      width: 1,
                    )
                  : null,
              boxShadow: isActive
                  ? [
                      BoxShadow(
                        color: const Color(0xFF00F3FF).withAlpha(45),
                        blurRadius: 12,
                        spreadRadius: 0,
                      ),
                    ]
                  : null,
            ),
            child: isActive
                ? ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      colors: [Color(0xFF00F3FF), Color(0xFF7000FF)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ).createShader(bounds),
                    blendMode: BlendMode.srcIn,
                    child: CustomIconWidget(
                      iconName: spec.selectedIcon,
                      color: Colors.white,
                      size: 23,
                    ),
                  )
                : CustomIconWidget(
                    iconName: spec.icon,
                    color: const Color(0xFF8892B0),
                    size: 22,
                  ),
          ),
          if (spec.badge != null)
            Positioned(
              top: -4,
              right: 0,
              child: ValueListenableBuilder<int>(
                valueListenable: spec.badge!,
                builder: (context, n, _) => n <= 0
                    ? const SizedBox.shrink()
                    : Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFB547),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$n',
                          style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: Colors.black,
                          ),
                        ),
                      ),
              ),
            ),
          ]),
          const SizedBox(height: 3),
          // Label with animated style
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: isActive ? 9.5 : 9,
              fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
              color: isActive
                  ? const Color(0xFF00F3FF)
                  : const Color(0xFF5A6480),
              letterSpacing: isActive ? 0.2 : 0,
            ),
            child: Text(spec.label),
          ),
          // Teal dot underline for active tab
          AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
            margin: const EdgeInsets.only(top: 2),
            width: isActive ? 16 : 0,
            height: 2,
            decoration: BoxDecoration(
              gradient: isActive
                  ? const LinearGradient(
                      colors: [Color(0xFF00F3FF), Color(0xFF7000FF)],
                    )
                  : null,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabSpec {
  final String icon;
  final String selectedIcon;
  final String label;
  final int? branchIndex;

  /// A count shown on the tab when above zero (Approvals: entries waiting).
  final ValueListenable<int>? badge;
  const _TabSpec({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.branchIndex,
    this.badge,
  });
}
