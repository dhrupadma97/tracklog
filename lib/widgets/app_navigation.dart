import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../core/app_export.dart';
import '../services/approvals_watch.dart';
import '../services/engineer_auth_service.dart';
import '../services/field_submission_service.dart';
import '../services/project_registry.dart';
import '../theme/admin_tone.dart';

/// Who is signed in, as far as the menu is concerned.
typedef NavRole = ({bool isManager, bool canWrite});

/// The bottom bar under 900 px wide.
///
/// The Android Admin app: Projects, Approvals (writers only), Muster and
/// Settings - nothing else (the owner, 9 Dec 2026: "admin apk is very
/// cluttered ... I dont want all options"). Light, like the rest of the app.
///
/// The website in a narrow window: Projects, Approvals (writers only),
/// Muster, Analyser and More, with every other tab under More. Dark, as
/// before.
///
/// The bar used to put every tab in one row - about sixteen for a writer, far
/// too small to tap on a phone. Projects is the home page, so it comes first.
///
/// [_tabs] is still the one list of the tabs, in the wide rail's order
/// (app_scaffold.dart) - add a tab there AND in the rail. The bar picks its
/// tabs by branch ([_appBarBranches], [_webBarBranches]); on the website More
/// lists the rest, in [_tabs] order, with the same role rules and badges.
// V4 Premium — Glow Pill + Bounce + Gradient + Teal top-accent — LOCKED
class AppNavigation extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  /// Reads the signed-in account's role. The database by default; a widget
  /// test hands in its own, as a test has no database.
  @visibleForTesting
  final Future<NavRole> Function()? loadRole;

  /// Whether this is the website. [kIsWeb] by default; a widget test (where
  /// [kIsWeb] is always false) sets it to check the website's bar.
  @visibleForTesting
  final bool? web;

  const AppNavigation({
    required this.navigationShell,
    this.loadRole,
    this.web,
    super.key,
  });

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

  bool get _web => widget.web ?? kIsWeb;

  /// The Android app's bar, by branch: Projects, Approvals, Muster, Items,
  /// Settings (Items added 10 Dec 2026). Approvals and Items are only in
  /// [_tabs] for a writer, so anyone else gets three.
  /// No More: the app has these and nothing else.
  static const _appBarBranches = [10, 16, 13, 17, 5];

  /// The website's narrow bar, by branch: Projects, Approvals, Muster,
  /// Analyser, then More with the rest.
  static const _webBarBranches = [10, 16, 13, 4];

  List<int> get _barBranches => _web ? _webBarBranches : _appBarBranches;

  List<_TabSpec> get _tabs {
    final web = _web;
    final list = <_TabSpec>[];

    // 0. Projects - the home page (branch 10, as on the wide rail).
    list.add(const _TabSpec(
      icon: 'workspaces_outlined',
      selectedIcon: 'workspaces',
      label: 'Projects',
      branchIndex: 10,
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

    // 2. Sessions (mobile only) - the live session screen, which the phone
    // used to open on.
    if (!web) {
      list.add(const _TabSpec(
        icon: 'play_circle_outline',
        selectedIcon: 'play_circle',
        label: 'Sessions',
        branchIndex: 0,
      ));
    }

    // 3. Tracks (web only)
    if (web) {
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
        badges: [FieldSubmissionService.instance.pendingCount],
      ));
      // 4c. Items in / out - the tyre / vehicle / tool register, writers
      // only (10 Dec 2026).
      list.add(const _TabSpec(
        icon: 'inventory_2_outlined',
        selectedIcon: 'inventory_2',
        label: 'Items',
        branchIndex: 17,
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
    if (web) {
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

  /// The bar's own tabs, in [_barBranches] order.
  List<_TabSpec> _barTabs(List<_TabSpec> all) => [
        for (final b in _barBranches) ...all.where((t) => t.branchIndex == b),
      ];

  /// Everything not in the bar, in [_tabs] order: what More lists. Only the
  /// website has More.
  List<_TabSpec> _moreTabs(List<_TabSpec> all) => _web
      ? all.where((t) => !_barBranches.contains(t.branchIndex)).toList()
      : const [];

  /// The last item on the bar. Wears the badges of the tabs under it, so a
  /// count is never hidden behind it.
  static _TabSpec _moreSpec(List<_TabSpec> more) => _TabSpec(
        icon: 'menu',
        selectedIcon: 'menu_open',
        label: 'More',
        branchIndex: null,
        isMore: true,
        badges: [for (final t in more) ...t.badges],
      );

  bool _isActive(_TabSpec spec, int currentBranch, List<_TabSpec> more) {
    if (spec.isMore) return more.any((t) => t.branchIndex == currentBranch);
    return spec.branchIndex != null && spec.branchIndex == currentBranch;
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

  static Future<NavRole> _readRole() async {
    final profile = await EngineerAuthService.instance.getCurrentProfile();
    final canWrite = await EngineerAuthService.instance.canWrite();
    return (isManager: profile?.userRole == 'manager', canWrite: canWrite);
  }

  Future<void> _loadRole() async {
    final role = await (widget.loadRole ?? _readRole)();
    if (mounted) {
      setState(() {
        _isManager = role.isManager;
        _canWrite = role.canWrite;
      });
      if (role.canWrite) _startPendingPoll();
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

  void _onTap(int visualIndex, _TabSpec spec, List<_TabSpec> more) {
    // Trigger bounce
    _ensureBounceController(visualIndex);
    _bounceControllers[visualIndex]!.forward(from: 0);

    if (spec.isMore) {
      _openMore(more);
      return;
    }
    if (spec.branchIndex == null) return;

    if (visualIndex != _lastIndex) {
      _lastIndex = visualIndex;
      _pillController.forward(from: 0);
    }
    setState(() {});
    _go(spec);
  }

  void _go(_TabSpec spec) {
    widget.navigationShell.goBranch(
      spec.branchIndex!,
      initialLocation: spec.branchIndex == widget.navigationShell.currentIndex,
    );
  }

  /// Every tab not on the bar, in a sheet from the bottom. Picking one closes
  /// the sheet and opens it.
  Future<void> _openMore(List<_TabSpec> more) async {
    final picked = await showModalBottomSheet<_TabSpec>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withAlpha(150),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _MoreSheet(
        tabs: more,
        currentBranch: widget.navigationShell.currentIndex,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {});
    _go(picked);
  }

  @override
  Widget build(BuildContext context) {
    final currentBranch = widget.navigationShell.currentIndex;
    final all = _tabs;
    final more = _moreTabs(all);
    final bar = [..._barTabs(all), if (_web) _moreSpec(more)];
    final activeIdx =
        bar.indexWhere((t) => _isActive(t, currentBranch, more));
    if (context.isLight) return _buildLight(bar, more, activeIdx);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Stack(
          children: [
            // Ambient glow under active tab
            _buildAmbientGlow(activeIdx < 0 ? 0 : activeIdx, bar.length),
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
                        children: List.generate(bar.length, (i) {
                          _ensureBounceController(i);
                          final spec = bar[i];
                          final isStub = spec.branchIndex == null && !spec.isMore;

                          return Expanded(
                            child: GestureDetector(
                              key: ValueKey('nav-bar-${spec.label}'),
                              onTap: () => _onTap(i, spec, more),
                              behavior: HitTestBehavior.opaque,
                              child: AnimatedOpacity(
                                opacity: isStub ? 0.35 : 1.0,
                                duration: const Duration(milliseconds: 200),
                                child: _buildTabItem(
                                  spec: spec,
                                  isActive: i == activeIdx,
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

  /// The Android app's bar: white, a thin edge and a soft shadow, the open
  /// tab in teal on a pale teal pill. The web's cyan would be 1.4:1 on white.
  Widget _buildLight(List<_TabSpec> bar, List<_TabSpec> more, int activeIdx) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Container(
          height: 68,
          decoration: BoxDecoration(
            color: LightTone.card,
            borderRadius: BorderRadius.circular(36),
            border: Border.all(color: LightTone.line),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0A1025).withAlpha(36),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: List.generate(bar.length, (i) {
              _ensureBounceController(i);
              final spec = bar[i];
              return Expanded(
                child: GestureDetector(
                  key: ValueKey('nav-bar-${spec.label}'),
                  onTap: () => _onTap(i, spec, more),
                  behavior: HitTestBehavior.opaque,
                  child: _buildTabItem(
                    spec: spec,
                    isActive: i == activeIdx,
                    bounceController: _bounceControllers[i]!,
                    light: true,
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildAmbientGlow(int activeIdx, int count) {
    final fraction = count == 0 ? 0.5 : (activeIdx + 0.5) / count;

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
    bool light = false,
  }) {
    // On light: teal for the open tab, soft ink for the rest (both over
    // 4.5:1 on white); the dark bar keeps its cyan-to-violet glow.
    const lightOn = LightTone.teal;
    const lightOff = LightTone.inkSoft;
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
            decoration: light
                ? BoxDecoration(
                    color: isActive ? LightTone.tealSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(22),
                    border: isActive
                        ? Border.all(color: lightOn.withAlpha(90), width: 1)
                        : null,
                  )
                : BoxDecoration(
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
            child: light
                ? CustomIconWidget(
                    iconName: isActive ? spec.selectedIcon : spec.icon,
                    color: isActive ? lightOn : lightOff,
                    size: isActive ? 23 : 22,
                  )
                : isActive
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
          if (spec.badges.isNotEmpty)
            Positioned(
              top: -4,
              right: 0,
              child: _Badge(spec.badges),
            ),
          ]),
          const SizedBox(height: 3),
          // Label with animated style. Five to a bar leaves room for a size
          // that can be read (it was 9 px with sixteen); it shrinks rather
          // than wraps if the phone's text size is set very large.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 220),
              style: TextStyle(
                fontFamily: 'Space Grotesk',
                fontSize: isActive ? 11 : 10.5,
                fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                color: light
                    ? (isActive ? lightOn : lightOff)
                    : isActive
                    ? const Color(0xFF00F3FF)
                    : const Color(0xFF8892B0),
                letterSpacing: isActive ? 0.2 : 0,
              ),
              child: Text(spec.label, maxLines: 1, softWrap: false),
            ),
          ),
          // Teal dot underline for active tab
          AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
            margin: const EdgeInsets.only(top: 2),
            width: isActive ? 16 : 0,
            height: 2,
            decoration: BoxDecoration(
              color: light && isActive ? lightOn : null,
              gradient: isActive && !light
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

/// The sheet More opens: every tab not on the bar, one per row, the open one
/// lit. Pops with the tab picked; the bar does the navigating.
class _MoreSheet extends StatelessWidget {
  final List<_TabSpec> tabs;
  final int currentBranch;

  const _MoreSheet({required this.tabs, required this.currentBranch});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF080E1E).withAlpha(248),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0xFF00F3FF).withAlpha(40)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(150),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(50),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 8, 4),
              child: Row(children: [
                const Text(
                  'More',
                  style: TextStyle(
                    fontFamily: 'Space Grotesk',
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFdfe2f0),
                  ),
                ),
                const SizedBox(width: 12),
                // Goodyear SightLine on the phone's menu too (the owner,
                // 9 Dec 2026: "I should be able to see goodyear sightline").
                const Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _PoweredBy(),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded,
                      color: Color(0xFF8892B0), size: 22),
                ),
              ]),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                children: [
                  for (final t in tabs)
                    _MoreRow(
                      spec: t,
                      isActive: t.branchIndex == currentBranch,
                      onTap: () => Navigator.of(context).pop(t),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreRow extends StatelessWidget {
  final _TabSpec spec;
  final bool isActive;
  final VoidCallback onTap;

  const _MoreRow({
    required this.spec,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isActive ? const Color(0xFF00F3FF) : const Color(0xFFC5CBE0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('nav-more-${spec.label}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              color: isActive
                  ? const Color(0xFF00F3FF).withAlpha(30)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: isActive
                  ? Border.all(color: const Color(0xFF00F3FF).withAlpha(80))
                  : null,
            ),
            child: Row(children: [
              CustomIconWidget(
                iconName: isActive ? spec.selectedIcon : spec.icon,
                color: isActive ? ink : const Color(0xFF8892B0),
                size: 22,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  spec.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Space Grotesk',
                    fontSize: 15,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              if (spec.badges.isNotEmpty) ...[
                _Badge(spec.badges, fontSize: 11),
                const SizedBox(width: 8),
              ],
              Icon(Icons.chevron_right_rounded,
                  color: ink.withAlpha(isActive ? 255 : 110), size: 20),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "POWERED BY" over the Goodyear SightLine logo, white on the dark sheet, as
/// the Projects page header draws it. Shrinks rather than overflows.
class _PoweredBy extends StatelessWidget {
  const _PoweredBy();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'POWERED BY',
          maxLines: 1,
          overflow: TextOverflow.fade,
          softWrap: false,
          style: TextStyle(
            fontFamily: 'Space Grotesk',
            fontSize: 7.5,
            color: Color(0xFF94A3B8),
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: 4),
        ColorFiltered(
          colorFilter: const ColorFilter.matrix(<double>[
            -1, 0, 0, 0, 255,
             0, -1, 0, 0, 255,
             0, 0, -1, 0, 255,
             0, 0, 0, 1, 0,
          ]),
          child: Image.asset(
            'assets/images/goodyear_sightline_logo.png',
            height: 18,
            fit: BoxFit.contain,
            semanticLabel: 'Goodyear SightLine logo',
          ),
        ),
      ],
    );
  }
}

/// The amber count, when above zero (Approvals: entries waiting). More shows
/// the total of the tabs under it.
class _Badge extends StatelessWidget {
  final List<ValueListenable<int>> counts;
  final double fontSize;

  const _Badge(this.counts, {this.fontSize = 9});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(counts),
      builder: (context, _) {
        final n = counts.fold<int>(0, (s, c) => s + c.value);
        if (n <= 0) return const SizedBox.shrink();
        return Container(
          padding: EdgeInsets.symmetric(
              horizontal: fontSize > 9 ? 7 : 5, vertical: fontSize > 9 ? 2 : 1),
          decoration: BoxDecoration(
            color: const Color(0xFFFFB547),
            borderRadius: BorderRadius.circular(fontSize > 9 ? 10 : 8),
          ),
          child: Text(
            '$n',
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              color: Colors.black,
            ),
          ),
        );
      },
    );
  }
}

class _TabSpec {
  final String icon;
  final String selectedIcon;
  final String label;
  final int? branchIndex;

  /// The More item, which opens the sheet rather than a page.
  final bool isMore;

  /// Counts shown on the tab when above zero (Approvals: entries waiting).
  final List<ValueListenable<int>> badges;
  const _TabSpec({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.branchIndex,
    this.isMore = false,
    this.badges = const [],
  });
}
