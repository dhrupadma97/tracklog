/// TrackLog — Instrumentation Intelligence Screen
/// 2-tab screen: Compatibility · Schematic. The owned-gear list lives in an
/// info bottom sheet (header inventory button) instead of a Catalog tab.
/// The schematic has two independently lockable sections: Calibration and
/// Validation; the base wiring (OBD → buses → logger/sensors) sits around them.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/app_export.dart';
import '../../widgets/app_background_wrapper.dart';
import '../../data/instrumentation_data.dart';
import '../../data/compatibility_engine.dart';
import '../../data/schematic_repository.dart';
import '../../data/dbc_parser.dart';
import '../../services/engineer_auth_service.dart';
import 'schematic_router.dart';

// ─── Icon Mapper ────────────────────────────────────────────────────────────
IconData _mapIcon(String name) {
  switch (name) {
    case 'sd_storage':
      return Icons.sd_storage;
    case 'usb':
      return Icons.usb;
    case 'computer':
      return Icons.computer;
    case 'sensors':
      return Icons.sensors;
    case 'memory':
      return Icons.memory;
    case 'settings_input_antenna':
      return Icons.settings_input_antenna;
    case 'tablet_android':
      return Icons.tablet_android;
    case 'power':
      return Icons.power;
    case 'cable':
      return Icons.cable;
    case 'precision_manufacturing':
      return Icons.precision_manufacturing;
    default:
      return Icons.device_unknown;
  }
}

IconData _severityIcon(WarningSeverity s) {
  switch (s) {
    case WarningSeverity.error:
      return Icons.error;
    case WarningSeverity.warning:
      return Icons.warning;
    case WarningSeverity.info:
      return Icons.info;
    case WarningSeverity.success:
      return Icons.check_circle;
  }
}

// ─── Gradient helpers ───────────────────────────────────────────────────────
const _kTeal = Color(0xFF00F3FF);
const _kPurple = Color(0xFF7000FF);

Gradient get _tealPurpleGradient => const LinearGradient(
      colors: [_kTeal, _kPurple],
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
    );

// ═════════════════════════════════════════════════════════════════════════════
//  INSTRUMENTATION SCREEN
// ═════════════════════════════════════════════════════════════════════════════
class InstrumentationScreen extends StatefulWidget {
  const InstrumentationScreen({super.key, this.initialTab = 0});

  /// 0 = Compatibility, 1 = Schematic.
  final int initialTab;

  @override
  State<InstrumentationScreen> createState() => _InstrumentationScreenState();
}

class _InstrumentationScreenState extends State<InstrumentationScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
        length: 2, vsync: this, initialIndex: widget.initialTab.clamp(0, 1));
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050811),
      body: AppBackgroundWrapper(
        child: Column(
          children: [
            const SizedBox(height: 30),
            // ── Title ──
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  ShaderMask(
                    shaderCallback: (b) => _tealPurpleGradient.createShader(b),
                    child: Text(
                      'Instrumentation Intelligence',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  // Right side is deliberately empty — the persistent SightLine
                  // brand mark is overlaid at top-right by AppBackgroundWrapper.
                ],
              ),
            ),
            const SizedBox(height: 10),
            // ── Tab Bar ──
            // Deliberately compact and left-aligned: the schematic is the point
            // of this screen, so the tabs read as a small switch rather than a
            // full-width banner competing with the canvas.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  Container(
                  width: 260,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A1025).withAlpha(180),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                        color: const Color(0xFF00F3FF).withAlpha(25)),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    padding: const EdgeInsets.all(3),
                    indicator: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      gradient: _tealPurpleGradient,
                    ),
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    labelColor: Colors.white,
                    unselectedLabelColor: Colors.white54,
                    labelPadding: EdgeInsets.zero,
                    labelStyle: GoogleFonts.spaceGrotesk(
                        fontSize: 11, fontWeight: FontWeight.w700),
                    unselectedLabelStyle: GoogleFonts.spaceGrotesk(
                        fontSize: 11, fontWeight: FontWeight.w500),
                    tabs: const [
                      Tab(text: 'Compatibility'),
                      Tab(text: 'Schematic'),
                    ],
                  ),
                ),
                  const SizedBox(width: 10),
                  // Owned-gear list (replaces the old Catalog tab). Lives here
                  // rather than top-right, which the brand mark occupies.
                  GestureDetector(
                    onTap: () => _showInstrumentsSheet(context),
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        color: _kTeal.withAlpha(15),
                        border: Border.all(color: _kTeal.withAlpha(60)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.inventory_2_outlined,
                              size: 13, color: _kTeal),
                          const SizedBox(width: 6),
                          Text(
                            'Instruments',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _kTeal,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            // ── Tab Views ──
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: const [
                  _CompatibilityTab(),
                  _SchematicTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  INSTRUMENTS INFO SHEET (owned gear — replaces the old Catalog tab)
// ═════════════════════════════════════════════════════════════════════════════
/// Master instruments list. [site] == null shows every site ("All").
void _showInstrumentsSheet(BuildContext context) {
  InstrumentSite? site; // null = All sites
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        // Verticals that still have gear once the site filter is applied.
        final visible = InstrumentVertical.values
            .where((v) => instrumentsForVertical(v, site: site).isNotEmpty)
            .toList();
        return Container(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1025).withAlpha(245),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: _kTeal.withAlpha(40)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Master Instruments List',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
              ),
              const SizedBox(height: 2),
              Text(
                'The real gear, grouped by activity — a tool can serve more than one.',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10.5, color: Colors.white54),
              ),
              const SizedBox(height: 12),
              // ── Site filter ──
              Row(
                children: [
                  _siteChip(
                    label: 'All sites',
                    count: instrumentCatalog.length,
                    color: Colors.white,
                    selected: site == null,
                    onTap: () => setSheetState(() => site = null),
                  ),
                  const SizedBox(width: 8),
                  for (final s in InstrumentSite.values) ...[
                    _siteChip(
                      label: s.label,
                      count: instrumentsAtSite(s).length,
                      color: Color(s.colorValue),
                      selected: site == s,
                      onTap: () => setSheetState(() => site = s),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
              if (site != null) ...[
                const SizedBox(height: 8),
                Text(
                  site!.subtitle,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 10, color: Colors.white38),
                ),
              ],
              const SizedBox(height: 12),
              Flexible(
                child: visible.isEmpty
                    ? _emptySiteMessage(site)
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          for (final v in visible) ...[
                            Row(
                              children: [
                                Icon(_verticalIcon(v), size: 14, color: _kTeal),
                                const SizedBox(width: 8),
                                Text(
                                  v.label,
                                  style: GoogleFonts.spaceGrotesk(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${instrumentsForVertical(v, site: site).length}',
                                  style: GoogleFonts.spaceGrotesk(
                                      fontSize: 11, color: Colors.white38),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (v == InstrumentVertical.validation)
                              _modelsStrip(),
                            ...instrumentsForVertical(v, site: site)
                                .map(_instrumentTile),
                            const SizedBox(height: 14),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Site filter pill in the master instruments list.
Widget _siteChip({
  required String label,
  required int count,
  required Color color,
  required bool selected,
  required VoidCallback onTap,
}) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        color: selected ? color.withAlpha(38) : Colors.white.withAlpha(10),
        border: Border.all(
          color: selected ? color.withAlpha(150) : Colors.white24,
          width: selected ? 1.2 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? color : Colors.white60,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: selected ? color.withAlpha(180) : Colors.white30,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Shown when a site has no gear tagged to it yet.
Widget _emptySiteMessage(InstrumentSite? site) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.inventory_2_outlined, size: 30, color: Colors.white24),
        const SizedBox(height: 10),
        Text(
          'No instruments recorded at ${site?.label ?? 'this site'} yet',
          style: GoogleFonts.spaceGrotesk(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.white54),
        ),
        const SizedBox(height: 4),
        Text(
          'Send the equipment list and it will be added here.',
          style:
              GoogleFonts.spaceGrotesk(fontSize: 10.5, color: Colors.white30),
        ),
      ],
    ),
  );
}

IconData _verticalIcon(InstrumentVertical v) {
  switch (v) {
    case InstrumentVertical.calibration:
      return Icons.tune;
    case InstrumentVertical.validation:
      return Icons.verified_outlined;
    case InstrumentVertical.dataCollection:
      return Icons.storage;
  }
}

/// SightLine models strip — shown under Validation (run on Raptor → Display).
Widget _modelsStrip() {
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      color: _kPurple.withAlpha(20),
      border: Border.all(color: _kPurple.withAlpha(70)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Tire Intelligence Models — run on Raptor CAL → Display',
          style: GoogleFonts.spaceGrotesk(
              fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.white),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: tireIntelligenceModels.map((m) {
            return Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: const Color(0xFF0A1025).withAlpha(200),
                border: Border.all(color: _kTeal.withAlpha(50)),
              ),
              child: Text(
                m.sensor == null ? m.name : '${m.name} · ${m.sensor}',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white),
              ),
            );
          }).toList(),
        ),
      ],
    ),
  );
}

Widget _instrumentTile(Instrument i) {
  final statusCol = Color(i.status.colorValue);
  return Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      color: const Color(0xFF0A1025).withAlpha(200),
      border: Border.all(color: _kTeal.withAlpha(30)),
    ),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: _kTeal.withAlpha(15),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(_mapIcon(i.category.icon), size: 16, color: _kTeal),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      i.name,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '×${i.quantity}',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 10, color: Colors.white38),
                  ),
                  const SizedBox(width: 6),
                  // Site badge(s) — where this unit physically lives.
                  ...i.sites.map((s) => Padding(
                        padding: const EdgeInsets.only(left: 3),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            color: Color(s.colorValue).withAlpha(28),
                            border: Border.all(
                                color: Color(s.colorValue).withAlpha(90)),
                          ),
                          child: Text(
                            s.label,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 8,
                              fontWeight: FontWeight.w700,
                              color: Color(s.colorValue).withAlpha(220),
                            ),
                          ),
                        ),
                      )),
                ],
              ),
              Text(
                '${i.brand} · ${i.category.label}'
                '${i.canChannels > 0 ? ' · ${i.canChannels} CAN ch' : ''}',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 9.5, color: Colors.white54),
              ),
              if (i.supportedProtocols.isNotEmpty) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 4,
                  runSpacing: 3,
                  children: [
                    ...i.supportedProtocols.map((p) => Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            color: Color(p.colorValue).withAlpha(20),
                            border: Border.all(
                                color: Color(p.colorValue).withAlpha(50)),
                          ),
                          child: Text(
                            p.shortLabel,
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 8,
                                fontWeight: FontWeight.w700,
                                color: Color(p.colorValue)),
                          ),
                        )),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            color: statusCol.withAlpha(20),
            border: Border.all(color: statusCol.withAlpha(70)),
          ),
          child: Text(
            i.status.label,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 8.5,
                fontWeight: FontWeight.w600,
                color: statusCol),
          ),
        ),
      ],
    ),
  );
}

// ═════════════════════════════════════════════════════════════════════════════
//  TAB 2 — COMPATIBILITY CHECKER
// ═════════════════════════════════════════════════════════════════════════════
class _CompatibilityTab extends StatefulWidget {
  const _CompatibilityTab();

  @override
  State<_CompatibilityTab> createState() => _CompatibilityTabState();
}

class _CompatibilityTabState extends State<_CompatibilityTab> {
  final Set<BusProtocol> _selectedProtocols = {
    BusProtocol.can2A,
    BusProtocol.can2B,
    BusProtocol.canFD,
  };
  int _requiredChannels = 3;
  final Set<String> _selectedInstrumentIds = {};
  ValidationReport? _report;

  void _runValidation() {
    final instruments = instrumentCatalog
        .where((i) => _selectedInstrumentIds.contains(i.id))
        .toList();
    setState(() {
      _report = CompatibilityEngine.validateSetup(
        vehicleProtocols: _selectedProtocols,
        selectedInstruments: instruments,
        requiredCANChannels: _requiredChannels,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Section 1: Protocol Selection ──
          _sectionTitle('Vehicle Protocol Requirements'),
          const SizedBox(height: 8),
          _frostedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: BusProtocol.values.map((p) {
                    final sel = _selectedProtocols.contains(p);
                    return GestureDetector(
                      onTap: () => setState(() {
                        sel
                            ? _selectedProtocols.remove(p)
                            : _selectedProtocols.add(p);
                        _report = null;
                      }),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: sel
                              ? Color(p.colorValue).withAlpha(30)
                              : const Color(0xFF0A1025),
                          border: Border.all(
                            color: sel
                                ? Color(p.colorValue)
                                : Colors.white.withAlpha(20),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              sel
                                  ? Icons.check_box
                                  : Icons.check_box_outline_blank,
                              size: 14,
                              color: sel
                                  ? Color(p.colorValue)
                                  : Colors.white38,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              p.label,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: sel
                                    ? Color(p.colorValue)
                                    : Colors.white54,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                // Required CAN channels
                Row(
                  children: [
                    Text(
                      'Required CAN Channels:',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        color: Colors.white70,
                      ),
                    ),
                    const SizedBox(width: 12),
                    _channelButton(Icons.remove, () {
                      if (_requiredChannels > 1) {
                        setState(() {
                          _requiredChannels--;
                          _report = null;
                        });
                      }
                    }),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        '$_requiredChannels',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: _kTeal,
                        ),
                      ),
                    ),
                    _channelButton(Icons.add, () {
                      setState(() {
                        _requiredChannels++;
                        _report = null;
                      });
                    }),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // ── Section 2: Instrument Selection ──
          _sectionTitle('Select Instruments'),
          const SizedBox(height: 8),
          _frostedCard(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: instrumentCatalog.map((inst) {
                final sel = _selectedInstrumentIds.contains(inst.id);
                final catColor = Color(inst.category == InstrumentCategory.logger
                    ? 0xFF00F3FF
                    : inst.category == InstrumentCategory.interfaceDevice
                        ? 0xFF7000FF
                        : inst.category == InstrumentCategory.ecu
                            ? 0xFFFFB547
                            : inst.category == InstrumentCategory.sensor
                                ? 0xFF4CAF50
                                : 0xFF42A5F5);
                return GestureDetector(
                  onTap: () => setState(() {
                    sel
                        ? _selectedInstrumentIds.remove(inst.id)
                        : _selectedInstrumentIds.add(inst.id);
                    _report = null;
                  }),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: sel
                          ? catColor.withAlpha(25)
                          : const Color(0xFF0A1025),
                      border: Border.all(
                        color: sel ? catColor : Colors.white.withAlpha(15),
                        width: sel ? 1.2 : 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _mapIcon(inst.category.icon),
                          size: 14,
                          color: sel ? catColor : Colors.white38,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${inst.brand} ${inst.name}',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 11,
                            fontWeight: sel
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: sel ? catColor : Colors.white54,
                          ),
                        ),
                        if (sel) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.check, size: 12, color: catColor),
                        ],
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 20),

          // ── Validate Button ──
          Center(
            child: GestureDetector(
              onTap: _selectedInstrumentIds.isEmpty ? null : _runValidation,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 36, vertical: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: _selectedInstrumentIds.isEmpty
                      ? null
                      : _tealPurpleGradient,
                  color: _selectedInstrumentIds.isEmpty
                      ? Colors.white.withAlpha(10)
                      : null,
                  boxShadow: _selectedInstrumentIds.isEmpty
                      ? null
                      : [
                          BoxShadow(
                            color: _kTeal.withAlpha(40),
                            blurRadius: 20,
                            offset: const Offset(0, 4),
                          ),
                        ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_user,
                        size: 18,
                        color: _selectedInstrumentIds.isEmpty
                            ? Colors.white30
                            : Colors.white),
                    const SizedBox(width: 8),
                    Text(
                      'Validate Setup',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: _selectedInstrumentIds.isEmpty
                            ? Colors.white30
                            : Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // ── Section 3: Results ──
          if (_report != null) ...[
            // Summary banner
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: Color(_report!.overallSeverity.colorValue).withAlpha(20),
                border: Border.all(
                  color:
                      Color(_report!.overallSeverity.colorValue).withAlpha(80),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _severityIcon(_report!.overallSeverity),
                    color: Color(_report!.overallSeverity.colorValue),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _report!.isFullyCompatible
                          ? 'Fully Compatible ✓'
                          : '${_report!.errorCount} errors, ${_report!.warningCount} warnings',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(_report!.overallSeverity.colorValue),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Result cards
            ...(_report!.results.map((r) => _resultCard(r))),
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return ShaderMask(
      shaderCallback: (b) => _tealPurpleGradient.createShader(b),
      child: Text(
        text,
        style: GoogleFonts.spaceGrotesk(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _frostedCard({required Widget child}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1025).withAlpha(230),
            borderRadius: BorderRadius.circular(16),
            border:
                Border.all(color: const Color(0xFF00F3FF).withAlpha(35)),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _channelButton(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kTeal.withAlpha(60)),
          color: _kTeal.withAlpha(15),
        ),
        child: Icon(icon, size: 16, color: _kTeal),
      ),
    );
  }

  Widget _resultCard(CompatibilityResult r) {
    final col = Color(r.severity.colorValue);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: col.withAlpha(12),
          border: Border.all(color: col.withAlpha(50)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_severityIcon(r.severity), size: 18, color: col),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: col,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    r.message,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      color: Colors.white70,
                      height: 1.35,
                    ),
                  ),
                  if (r.recommendation != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.lightbulb_outline,
                            size: 12, color: _kTeal.withAlpha(180)),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            r.recommendation!,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 10,
                              fontStyle: FontStyle.italic,
                              color: _kTeal.withAlpha(200),
                              height: 1.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  TAB 3 — INTERACTIVE SCHEMATIC
// ═════════════════════════════════════════════════════════════════════════════
class _SchematicTab extends StatefulWidget {
  const _SchematicTab();

  @override
  State<_SchematicTab> createState() => _SchematicTabState();
}

class _SchematicTabState extends State<_SchematicTab>
    with SingleTickerProviderStateMixin {
  final SchematicRepository _repo = SchematicRepository();

  List<InstrConfig> _configs = [];
  InstrConfig? _config; // selected cloud config (null → built-in template)
  bool _loading = true;
  String? _cloudError;

  String? _selectedNodeId;
  bool _showPinout = false; // Schematic ⇄ OBD Pinout toggle
  bool _editMode = false;
  bool _linking = false; // link-mode: tap two nodes to connect them
  String? _linkFromId;
  bool _dirty = false;
  bool _saving = false;
  late final AnimationController _glowCtrl;

  /// The profile currently displayed — cloud config if available, else the
  /// built-in template (read-only).
  VehicleProfile get _profile =>
      _config?.toProfile() ?? allVehicleProfiles.first;

  bool get _canEdit => _config != null && !_config!.isLocked;

  /// True when the node belongs to a locked section (Calibration/Validation).
  bool _nodeLocked(SchematicNode n) =>
      _config?.isSectionLocked(n.section) ?? false;

  /// Keep a node inside its section's band while dragging — a node card is
  /// 60px tall, so leave half a card of padding at each band edge.
  double _clampToBand(SchematicNode n, double y, double h) {
    final band = bandFor(n.section);
    final pad = h <= 0 ? 0.06 : 36.0 / h;
    final lo = band.top + pad;
    final hi = band.bottom - pad;
    if (hi <= lo) return (band.top + band.bottom) / 2;
    return y.clamp(lo, hi);
  }

  /// Snap stray nodes back into their section's band. Configs saved before
  /// bands existed can have nodes anywhere on the canvas, which would render
  /// them inside another section's zone. Known ids get their template spot;
  /// anything else is centred in its band. Display-only — persists on next Save.
  void _normalizeLayout(InstrConfig c) {
    final template = {
      for (final n in allVehicleProfiles.first.schematicNodes) n.id: n
    };
    for (final n in c.nodes) {
      final band = bandFor(n.section);
      if (n.y > band.top + 0.02 && n.y < band.bottom - 0.02) continue;
      final t = template[n.id];
      if (t != null && t.section == n.section) {
        n.x = t.x;
        n.y = t.y;
      } else {
        n.y = (band.top + band.bottom) / 2;
      }
    }
  }

  /// Restore an orderly layout: known nodes snap back to their template spot,
  /// anything else is grid-placed inside its own band. Positions only — the
  /// wiring is untouched. Needs a Save to persist.
  void _tidyLayout() {
    final c = _config;
    if (c == null || c.isLocked) return;
    final template = {
      for (final n in allVehicleProfiles.first.schematicNodes) n.id: n
    };
    final extrasPerSection = <SchematicSection, int>{};
    for (final n in c.nodes) {
      if (_nodeLocked(n)) continue;
      final t = template[n.id];
      if (t != null && t.section == n.section) {
        n.x = t.x;
        n.y = t.y;
        continue;
      }
      // Unknown node: drop it into the next free grid slot of its band.
      final band = bandFor(n.section);
      final i = extrasPerSection.update(n.section, (v) => v + 1,
          ifAbsent: () => 0);
      const perRow = 5;
      final rows = (band.height / 0.13).floor().clamp(1, 4);
      n.x = 0.10 + (i % perRow) * 0.19;
      n.y = band.top + band.height * (((i ~/ perRow) % rows) + 0.5) / rows;
    }
    setState(() => _dirty = true);
    _toast('Layout tidied — Save to keep it');
  }

  // ── Section zones on the canvas ───────────────────────────────────────────
  static const Color _kCalColor = Color(0xFFFFB547);

  Color _sectionColor(SchematicSection s) =>
      s == SchematicSection.calibration ? _kCalColor : _kPurple;

  /// Accent colour for a node, by its lockable section (base = teal,
  /// calibration = amber, validation = purple) — replaces the old full-width
  /// section bands with a per-node cue.
  Color _sectionAccent(SchematicNode n) {
    switch (n.section) {
      case SchematicSection.calibration:
        return _kCalColor;
      case SchematicSection.validation:
        return _kPurple;
      case SchematicSection.base:
        return _kTeal;
    }
  }

  /// Fixed left→right column positions for the clean schematic. Nodes are
  /// grouped by [schematicColumn] and spaced evenly down their column (ordered
  /// by [schematicRow] to reduce wire crossings). Computed each build, so the
  /// layout is always tidy regardless of any stored x/y.
  /// Card heights the built-in template was designed with, by node id. Used
  /// for every config, so a config saved under an older layout still draws
  /// the current one; a stored y only places a card the engineer added.
  static final Map<String, double> _templateRows = {
    for (final n in allVehicleProfiles.first.schematicNodes) n.id: n.y,
  };

  /// Below this the cards would crowd each other and the wire lanes, so the
  /// canvas keeps this size and scrolls instead (phones, narrow windows).
  static const double _kMinCanvasW = 1000;
  static const double _kMinCanvasH = 520;

  Map<String, Offset> _layeredCenters(double w, double h) {
    return layoutSchematic(_profile.schematicNodes, w, h,
        rows: _templateRows, connections: _profile.schematicConnections);
  }

  /// Column heading chips across the top of the canvas.
  List<Widget> _columnHeaders(double w) {
    final colW = w / schematicColumnCount;
    return [
      for (var col = 0; col < schematicColumnCount; col++)
        Positioned(
          left: colW * col,
          top: 8,
          width: colW,
          child: Center(
            child: Text(
              schematicColumnLabels[col].toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: Colors.white38,
              ),
            ),
          ),
        ),
    ];
  }

  /// Fixed, full-width bands — one per lockable section. Because the bands come
  /// from [sectionBands] rather than the nodes' bounding box, they can never
  /// overlap each other or swallow a node from another section.
  List<Widget> _sectionZones(double w, double h) {
    final out = <Widget>[];
    for (final s in const [
      SchematicSection.calibration,
      SchematicSection.validation,
    ]) {
      final band = bandFor(s);
      final top = band.top * h;
      final height = band.height * h;
      final locked = _config?.isSectionLocked(s) ?? false;
      final col = _sectionColor(s);
      out.add(Positioned(
        left: 6,
        top: top,
        width: w - 12,
        height: height,
        child: IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: col.withAlpha(locked ? 16 : 8),
              border: Border.all(
                color: col.withAlpha(locked ? 130 : 55),
                width: locked ? 1.4 : 1,
              ),
            ),
          ),
        ),
      ));
      out.add(Positioned(
        left: 18,
        top: top - 10,
        child: GestureDetector(
          onTap: () => _sectionLockSheet(s),
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              color: const Color(0xFF0A1025),
              border: Border.all(color: col.withAlpha(locked ? 160 : 90)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  locked ? Icons.lock : Icons.lock_open_outlined,
                  size: 10,
                  color: col,
                ),
                const SizedBox(width: 4),
                Text(
                  locked
                      ? '${s.label.toUpperCase()} · LOCKED'
                      : s.label.toUpperCase(),
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: col,
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ),
          ),
        ),
      ));
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _glowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
    _loadConfigs();
  }

  Future<void> _loadConfigs() async {
    setState(() {
      _loading = true;
      _cloudError = null;
    });
    try {
      var configs = await _repo.fetchConfigs();
      if (configs.isEmpty) {
        // First run: seed a draft from the built-in template.
        final seeded = await _repo.createFromProfile(allVehicleProfiles.first);
        configs = [seeded];
      }
      if (!mounted) return;
      // A config saved before the template changed keeps its old wiring, so
      // repair it here rather than making the engineer rebuild it by hand.
      for (final c in configs) {
        final anyLocked = c.isSectionLocked(SchematicSection.calibration) ||
            c.isSectionLocked(SchematicSection.validation);
        if (_isStale(c) && !anyLocked) {
          _applyTemplate(c);
          try {
            await _repo.saveConfig(c);
          } catch (_) {
            // Display-only if the save fails; the next Save persists it.
          }
        }
        _normalizeLayout(c);
      }
      if (!mounted) return;
      setState(() {
        _configs = configs;
        final keepId = _config?.id;
        _config = configs.firstWhere(
          (c) => c.id == keepId,
          orElse: () => configs.first,
        );
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _config = null;
        _cloudError =
            'Cloud sync unavailable — showing built-in template (read-only). '
            'Apply the instrumentation_configs migration in Supabase to enable editing.';
        _loading = false;
      });
    }
  }

  /// Identity of one wire — direction, label, protocol and bus index — so two
  /// wiring sets can be compared without depending on ordering.
  static String _wireKey(SchematicConnection c) =>
      '${c.fromNodeId}>${c.toNodeId}|${c.label}|${c.protocol.name}|${c.busIndex}'
      '|${c.fromPort}|${c.toPort}';

  /// True when a stored config no longer matches the built-in template: it
  /// references an instrument that no longer exists, is missing a node the
  /// template defines, or its wiring differs. Comparing the wiring matters —
  /// a template fix that only rewires (same node ids) would otherwise go
  /// undetected and leave the stored circuits stale forever.
  bool _isStale(InstrConfig c) {
    final template = allVehicleProfiles.first;
    if (c.buses.any(_retiredBus)) return true;
    final catalogIds = instrumentCatalog.map((i) => i.id).toSet();
    if (c.nodes.any(
        (n) => n.instrumentId != null && !catalogIds.contains(n.instrumentId))) {
      return true;
    }
    final templateIds = template.schematicNodes.map((n) => n.id).toSet();
    final configIds = c.nodes.map((n) => n.id).toSet();
    if (templateIds.difference(configIds).isNotEmpty) return true;

    final templateWires =
        template.schematicConnections.map(_wireKey).toSet();
    final configWires = c.connections.map(_wireKey).toSet();
    return templateWires.length != configWires.length ||
        templateWires.difference(configWires).isNotEmpty;
  }

  /// Overwrite a config's nodes + wiring with the built-in template. Nodes are
  /// cloned because x/y are mutable — sharing template instances would let a
  /// drag mutate the global template for every config.
  void _applyTemplate(InstrConfig c) {
    final template = allVehicleProfiles.first;
    c.nodes = [
      for (final n in template.schematicNodes)
        SchematicNode(
          id: n.id,
          label: n.label,
          sublabel: n.sublabel,
          nodeType: n.nodeType,
          instrumentId: n.instrumentId,
          section: n.section,
          x: n.x,
          y: n.y,
        )
    ];
    c.connections = [...template.schematicConnections];
    c.buses.removeWhere(_retiredBus);
    // Bus names follow the template ("PT CAN", 9 Dec 2026); a DBC attached
    // to a bus stays with it.
    final names = {for (final b in template.buses) b.id: b.name};
    c.buses = [
      for (final b in c.buses)
        names[b.id] == null || names[b.id] == b.name ? b : b.copyWith(name: names[b.id]),
    ];
  }

  /// Buses taken out of the standard setup. A saved config still listing one
  /// is repaired with the wiring above, so the Compatibility tab stops
  /// counting a bus the schematic no longer wires. Only while no DBC is
  /// attached: a bus someone has given a DBC is theirs and stays. ADAS
  /// (CAN 3) was dropped on request, 8 Dec 2026; its pins stay in the pinout.
  static const _retiredBusIds = {'adas_can'};
  static bool _retiredBus(VehicleBus b) =>
      _retiredBusIds.contains(b.id) && b.dbcFile == null;

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg,
          style: GoogleFonts.spaceGrotesk(fontSize: 12, color: Colors.white)),
      backgroundColor: const Color(0xFF0A1025),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ));
  }

  Future<void> _saveNow() async {
    final c = _config;
    if (c == null || _saving) return;
    setState(() => _saving = true);
    try {
      await _repo.saveConfig(c);
      _dirty = false;
      _toast('Schematic saved');
    } catch (e) {
      _toast('Save failed — $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _startNewVersion() async {
    final c = _config;
    if (c == null) return;
    try {
      final draft = await _repo.newVersionFrom(c);
      setState(() {
        _configs.insert(0, draft);
        _config = draft;
        _editMode = true;
        _linking = false;
        _linkFromId = null;
      });
      _toast('Draft v${draft.version} created — now editable');
    } catch (e) {
      _toast('Could not create new version — $e');
    }
  }

  @override
  void dispose() {
    _glowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: _kTeal, strokeWidth: 2),
      );
    }
    return Column(
      children: [
        // ── Top Bar: Profile Selector + Legend ──
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
          child: Row(
            children: [
              _vehicleSelector(),
              const SizedBox(width: 12),
              // Legend
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _legendItems(),
                  ),
                ),
              ),
            ],
          ),
        ),
        // ── View toggle + edit toolbar ──
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _viewToggle('Schematic', Icons.account_tree, !_showPinout,
                    () => setState(() => _showPinout = false)),
                const SizedBox(width: 8),
                _viewToggle('OBD Pinout', Icons.settings_input_hdmi,
                    _showPinout, () => setState(() => _showPinout = true)),
                if (_config != null && !_showPinout) ...[
                  const SizedBox(width: 14),
                  Container(width: 1, height: 22, color: Colors.white12),
                  const SizedBox(width: 14),
                  ..._toolbarItems(),
                ],
              ],
            ),
          ),
        ),
        if (!_showPinout)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'How to read: signals flow left → right. Each colour is one '
              'wire; a ● is where it splits to two devices, and a break in a '
              'line means it only crosses. The Raptor and the GL2000 list '
              'their channels inside the box; each wire ends at its channel. '
              'Red = 12 V power: the car feeds one distribution box, which '
              'powers everything but the VBOX (own battery). 120 Ω = the '
              'one terminating resistor on that CAN line, at the end it '
              'starts from. Tap a box to light up its wires.',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                height: 1.35,
                color: Colors.white54,
              ),
            ),
          ),
        if (_cloudError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Row(
              children: [
                const Icon(Icons.cloud_off,
                    size: 12, color: Color(0xFFFFB547)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _cloudError!,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 9.5,
                      color: const Color(0xFFFFB547),
                    ),
                  ),
                ),
              ],
            ),
          ),
        // ── Schematic Canvas / OBD Pinout ──
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A1025).withAlpha(200),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                        color: const Color(0xFF00F3FF).withAlpha(25)),
                  ),
                  child: _showPinout
                      ? _ObdPinoutView(
                          pins: _profile.obdPinout, glow: _glowCtrl)
                      : _schematicCanvas(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The wiring canvas. Cards sit in fixed left → right columns
  /// ([_layeredCenters]); wires are routed once per layout by
  /// [routeSchematic] and only the flow dots animate. Below
  /// [_kMinCanvasW] × [_kMinCanvasH] the canvas scrolls rather than squashing.
  Widget _schematicCanvas() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = math.max(constraints.maxWidth, _kMinCanvasW);
        final h = math.max(constraints.maxHeight, _kMinCanvasH);
        final nodes = _profile.schematicNodes;
        final centers = _layeredCenters(w, h);
        final routes = routeSchematic(
          nodes: nodes,
          connections: _profile.schematicConnections,
          centers: centers,
          columnOf: {for (final n in nodes) n.id: schematicColumn(n)},
          colW: w / schematicColumnCount,
        );
        // The flashing notes, wherever there is a Raptor to flash.
        final notes = nodes.any((n) => n.id == 'raptor' || n.instrumentId == 'raptor_cal')
            ? schematicNotesRect(w, h)
            : null;
        final cards = [
          for (final n in nodes)
            if (centers[n.id] != null) schematicCardRect(centers[n.id]!, routes.blocks[n.id]),
          if (notes != null) notes,
        ];
        final canvas = SizedBox(
          width: w,
          height: h,
          child: AnimatedBuilder(
            animation: _glowCtrl,
            builder: (context, _) {
              return Stack(
                children: [
                  // Wires. A tap on empty canvas clears the highlight.
                  GestureDetector(
                    onTap: () {
                      if (_selectedNodeId != null) {
                        setState(() => _selectedNodeId = null);
                      }
                    },
                    child: CustomPaint(
                      size: Size(w, h),
                      painter: _SchematicPainter(
                        routes: routes,
                        cards: cards,
                        canvasWidth: w,
                        canvasHeight: h,
                        animValue: _glowCtrl.value,
                        selectedNodeId: _selectedNodeId,
                      ),
                    ),
                  ),
                  ..._columnHeaders(w),
                  if (notes != null)
                    Positioned(
                      left: notes.left,
                      top: notes.top,
                      width: notes.width,
                      // As tall as its text, within the space kept for it.
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: notes.height),
                        child: const _FlashingNotes(),
                      ),
                    ),
                  for (final node in nodes)
                    if (centers[node.id] != null)
                      _schematicCard(node, centers[node.id]!, routes),
                ],
              );
            },
          ),
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(child: canvas),
        );
      },
    );
  }

  /// One card on the canvas. A bus card takes its bus colour, so the card and
  /// its wires read as one thing; the Raptor and the GL2000 list their
  /// channels inside ([PortBlock]); a "120 Ω" chip marks the one end of a CAN
  /// line that carries its terminator; while a card is selected, cards it is
  /// not wired to fade back.
  Widget _schematicCard(SchematicNode node, Offset c, SchematicRoutes routes) {
    final block = routes.blocks[node.id];
    final size = schematicCardSize(block);
    final nw = size.width, nh = size.height;
    final sel = _selectedNodeId;
    final isSel = sel == node.id || _linkFromId == node.id;
    final outColors = {
      for (final t in routes.trunks)
        if (t.sourceId == node.id) t.color.toARGB32(),
    };
    final accent = node.nodeType == InstrumentCategory.connector &&
            outColors.length == 1
        ? Color(outColors.first)
        : _sectionAccent(node);
    final related = sel == null ||
        sel == node.id ||
        routes.trunks.any((t) => t.touches(sel) && t.touches(node.id));
    final term = routes.terminationAt(node.id);

    final title = Text(
      node.label,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: GoogleFonts.spaceGrotesk(
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
    );
    final sub = node.sublabel == null
        ? null
        : Text(
            node.sublabel!,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(fontSize: 7.5, color: Colors.white54),
          );

    final List<Widget> body;
    if (block == null) {
      body = [
        Positioned.fill(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(_mapIcon(node.nodeType.icon), size: 14, color: accent),
              const SizedBox(height: 2),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: title),
              if (sub != null)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: sub),
            ],
          ),
        ),
        if (term != null)
          Positioned(top: 4, right: 4, child: _TerminatorChip(term.network)),
      ];
    } else {
      // Title band, then a row per channel at exactly the height the router
      // ends its wire on the border.
      body = [
        Positioned(
          left: 6,
          right: 6,
          top: 0,
          height: kPortHeadH,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(_mapIcon(node.nodeType.icon), size: 11, color: accent),
                const SizedBox(width: 4),
                Flexible(child: title),
              ]),
              if (sub != null) sub,
            ],
          ),
        ),
        Positioned(
          left: 6,
          right: 6,
          top: kPortHeadH - 1,
          height: 1,
          child: ColoredBox(color: accent.withAlpha(50)),
        ),
        for (final r in block.rows)
          Positioned(
            left: 0,
            right: 0,
            top: nh / 2 + r.dy - kPortRowH / 2,
            height: kPortRowH,
            child: _PortRowView(
              row: r,
              accent: accent,
              terminator: routes.terminationAt(node.id, r.channel)?.network,
            ),
          ),
      ];
    }

    return Positioned(
      left: c.dx - nw / 2,
      top: c.dy - nh / 2,
      width: nw,
      height: nh,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: related ? 1 : 0.35,
        child: GestureDetector(
          onTap: () => _onNodeTap(context, node),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(block == null ? 12 : 9),
              color: isSel ? accent.withAlpha(24) : const Color(0xFF0A1025),
              border: Border.all(
                color: isSel ? accent : accent.withAlpha(110),
                width: isSel ? 1.6 : 1.0,
              ),
              boxShadow: isSel
                  ? [BoxShadow(color: accent.withAlpha(50), blurRadius: 16)]
                  : null,
            ),
            child: Stack(children: body),
          ),
        ),
      ),
    );
  }

  // ── Vehicle / config selector ─────────────────────────────────────────────
  Widget _vehicleSelector() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1025).withAlpha(230),
            borderRadius: BorderRadius.circular(10),
            border:
                Border.all(color: const Color(0xFF00F3FF).withAlpha(35)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _config?.id ?? _profile.id,
              dropdownColor: const Color(0xFF0A1025),
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _kTeal,
              ),
              icon: const Icon(Icons.arrow_drop_down,
                  color: _kTeal, size: 18),
              items: _config == null
                  ? allVehicleProfiles
                      .map((p) => DropdownMenuItem<String>(
                          value: p.id, child: Text(p.name)))
                      .toList()
                  : _configs
                      .map((c) => DropdownMenuItem<String>(
                          value: c.id, child: Text(c.displayName)))
                      .toList(),
              onChanged: (v) {
                if (v == null || _config == null) return;
                setState(() {
                  _config = _configs.firstWhere((c) => c.id == v);
                  _selectedNodeId = null;
                  _editMode = false;
                  _linking = false;
                  _linkFromId = null;
                  _dirty = false;
                });
              },
            ),
          ),
        ),
        if (_config != null) ...[
          const SizedBox(width: 6),
          GestureDetector(
            onTap: _createNewVehicle,
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: _kTeal.withAlpha(15),
                border: Border.all(color: _kTeal.withAlpha(60)),
              ),
              child: const Icon(Icons.add, size: 16, color: _kTeal),
            ),
          ),
          if (!_config!.isLocked) ...[
            const SizedBox(width: 6),
            GestureDetector(
              onTap: _renameConfig,
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: _kTeal.withAlpha(15),
                  border: Border.all(color: _kTeal.withAlpha(60)),
                ),
                child: const Icon(Icons.drive_file_rename_outline,
                    size: 15, color: _kTeal),
              ),
            ),
          ],
        ],
      ],
    );
  }

  /// Create a new vehicle config (seeded from the template, then renamed).
  Future<void> _createNewVehicle() async {
    final nameCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        // Scrolls rather than overflowing: a long list or a small laptop
        // screen otherwise pushes the buttons off the bottom, out of reach.
        scrollable: true,
        backgroundColor: const Color(0xFF0A1025),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('New Vehicle Setup',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white)),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          style: GoogleFonts.spaceGrotesk(fontSize: 13, color: Colors.white),
          decoration: const InputDecoration(
              labelText: 'Vehicle name (e.g. XEV 9e PoC)'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Create')),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameCtrl.text.trim();
    if (name.isEmpty) {
      _toast('Name required — vehicle not created');
      return;
    }
    try {
      final created = await _repo
          .createFromProfile(allVehicleProfiles.first, name: name);
      setState(() {
        _configs.insert(0, created);
        _config = created;
        _editMode = true;
      });
      _toast('Created "${created.name}" — starts from the standard backbone');
    } catch (e) {
      _toast('Could not create vehicle — $e');
    }
  }

  /// Rename the selected draft config.
  Future<void> _renameConfig() async {
    final c = _config;
    if (c == null || c.isLocked) return;
    final ctrl = TextEditingController(text: c.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        // Scrolls rather than overflowing: a long list or a small laptop
        // screen otherwise pushes the buttons off the bottom, out of reach.
        scrollable: true,
        backgroundColor: const Color(0xFF0A1025),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Rename Vehicle',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: GoogleFonts.spaceGrotesk(fontSize: 13, color: Colors.white),
          decoration: const InputDecoration(labelText: 'Vehicle name'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Rename')),
        ],
      ),
    );
    if (ok != true) return;
    final name = ctrl.text.trim();
    if (name.isEmpty || name == c.name) return;
    final oldName = c.name;
    setState(() => c.name = name);
    try {
      await _repo.saveConfig(c);
      _toast('Renamed to "$name"');
    } catch (e) {
      setState(() => c.name = oldName);
      _toast('Rename failed — $e');
    }
  }

  // ── Edit toolbar ──────────────────────────────────────────────────────────
  List<Widget> _toolbarItems() {
    final c = _config!;
    if (c.isLocked) {
      return [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: const Color(0xFF4CAF50).withAlpha(20),
            border: Border.all(color: const Color(0xFF4CAF50).withAlpha(90)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock, size: 13, color: Color(0xFF4CAF50)),
              const SizedBox(width: 6),
              Text(
                'LOCKED v${c.version}'
                '${c.lockedBy != null ? ' · ${c.lockedBy!.split('@').first}' : ''}',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF4CAF50),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _tbBtn(Icons.settings_ethernet, 'Buses', false, _busesSheet),
        const SizedBox(width: 8),
        _tbBtn(Icons.copy_all, 'New Version', false, _startNewVersion),
      ];
    }
    return [
      _tbBtn(Icons.edit, 'Edit', _editMode, () {
        setState(() {
          _editMode = !_editMode;
          if (!_editMode) {
            _linking = false;
            _linkFromId = null;
          }
        });
      }),
      if (_editMode) ...[
        const SizedBox(width: 8),
        _tbBtn(Icons.add_box_outlined, 'Add', false, _addNodeDialog),
        const SizedBox(width: 8),
        _tbBtn(Icons.timeline, _linking ? 'Linking…' : 'Link', _linking, () {
          setState(() {
            _linking = !_linking;
            _linkFromId = null;
          });
        }),
        const SizedBox(width: 8),
        _tbBtn(Icons.cable, 'Wires', false, _connectionsSheet),
        const SizedBox(width: 8),
        _tbBtn(Icons.auto_fix_high, 'Tidy', false, _tidyLayout),
        const SizedBox(width: 8),
        _tbBtn(Icons.restart_alt, 'Reset', false, _resetFromTemplate),
        const SizedBox(width: 8),
        _tbBtn(Icons.settings_ethernet, 'Buses', false, _busesSheet),
        const SizedBox(width: 8),
        _tbBtn(
          _saving ? Icons.hourglass_top : Icons.save_outlined,
          _saving ? 'Saving…' : (_dirty ? 'Save*' : 'Save'),
          _dirty,
          _saveNow,
        ),
        const SizedBox(width: 8),
        _sectionBtn(SchematicSection.calibration),
        const SizedBox(width: 8),
        _sectionBtn(SchematicSection.validation),
      ],
    ];
  }

  /// Replace this config's nodes + wiring with the current built-in template.
  /// Use after the template changes (e.g. instruments added/removed) — a config
  /// saved earlier keeps its old wiring, since the template only seeds new ones.
  /// Buses, OBD pinout and attached DBCs are left untouched.
  Future<void> _resetFromTemplate() async {
    final c = _config;
    if (c == null) return;
    if (c.isSectionLocked(SchematicSection.calibration) ||
        c.isSectionLocked(SchematicSection.validation)) {
      _toast('Unlock the locked section(s) first');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        // Scrolls rather than overflowing: a long list or a small laptop
        // screen otherwise pushes the buttons off the bottom, out of reach.
        scrollable: true,
        backgroundColor: const Color(0xFF0A1025),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Reset wiring from template?',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white)),
        content: Text(
          'Replaces every node and connection in "${c.name}" with the current '
          'standard setup. Your buses, OBD pinout and attached DBCs are kept.\n\n'
          'Any nodes you added or moved on this schematic will be lost.',
          style: GoogleFonts.spaceGrotesk(
              fontSize: 12, color: Colors.white70, height: 1.4),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Reset')),
        ],
      ),
    );
    if (ok != true) return;

    setState(() {
      _applyTemplate(c);
      _selectedNodeId = null;
      _linkFromId = null;
      _dirty = true;
    });
    await _saveNow();
  }

  /// Toolbar button for one lockable section — shows its lock state and opens
  /// the section's Validate & Lock sheet.
  Widget _sectionBtn(SchematicSection s) {
    final locked = _config?.isSectionLocked(s) ?? false;
    return _tbBtn(
      locked ? Icons.lock : Icons.lock_open_outlined,
      s.label,
      locked,
      () => _sectionLockSheet(s),
    );
  }

  Widget _tbBtn(
      IconData icon, String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: active ? _tealPurpleGradient : null,
          color: active ? null : const Color(0xFF0A1025).withAlpha(180),
          border: active
              ? null
              : Border.all(color: const Color(0xFF00F3FF).withAlpha(35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 13, color: active ? Colors.white : Colors.white54),
            const SizedBox(width: 5),
            Text(
              label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: active ? Colors.white : Colors.white54,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Add node ──────────────────────────────────────────────────────────────
  Future<void> _addNodeDialog() async {
    String? instId = instrumentCatalog.first.id;
    final labelCtrl =
        TextEditingController(text: instrumentCatalog.first.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setD) => AlertDialog(
          // Scrolls rather than overflowing: a long list or a small laptop
          // screen otherwise pushes the buttons off the bottom, out of reach.
          scrollable: true,
          backgroundColor: const Color(0xFF0A1025),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16)),
          title: Text('Add Node',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String?>(
                initialValue: instId,
                dropdownColor: const Color(0xFF0A1025),
                decoration: const InputDecoration(labelText: 'Instrument'),
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: Colors.white),
                items: [
                  ...instrumentCatalog.map((i) => DropdownMenuItem<String?>(
                        value: i.id,
                        child: Text('${i.brand} ${i.name}'),
                      )),
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Custom / Bus node'),
                  ),
                ],
                onChanged: (v) => setD(() {
                  instId = v;
                  final inst = instrumentCatalog
                      .where((i) => i.id == v)
                      .firstOrNull;
                  if (inst != null) labelCtrl.text = inst.name;
                }),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: labelCtrl,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: Colors.white),
                decoration: const InputDecoration(labelText: 'Label'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok == true && _config != null) {
      final inst =
          instrumentCatalog.where((i) => i.id == instId).firstOrNull;
      final sec = sectionForInstrument(instId);
      if (_config!.isSectionLocked(sec)) {
        _toast('${sec.label} is locked — unlock it to add '
            '${inst?.name ?? 'this node'}');
        return;
      }
      setState(() {
        _config!.nodes.add(SchematicNode(
          id: 'n${DateTime.now().microsecondsSinceEpoch}',
          label: labelCtrl.text.trim().isEmpty
              ? (inst?.name ?? 'Node')
              : labelCtrl.text.trim(),
          sublabel: inst?.category.label,
          nodeType: inst?.category ?? InstrumentCategory.connector,
          instrumentId: instId,
          x: 0.5,
          y: 0.5,
        ));
        _dirty = true;
      });
      _toast('Node added — drag it into place');
    }
  }

  // ── Connections list (delete wires here) ──────────────────────────────────
  void _connectionsSheet() {
    String nodeLabel(String id) =>
        _profile.schematicNodes.where((n) => n.id == id).firstOrNull?.label ??
        id;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) => Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1025).withAlpha(245),
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: _kTeal.withAlpha(40)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Connections',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white)),
              const SizedBox(height: 10),
              Flexible(
                child: _profile.schematicConnections.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text('No connections yet.',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 12, color: Colors.white38)),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: _profile.schematicConnections.length,
                        itemBuilder: (_, i) {
                          final conn = _profile.schematicConnections[i];
                          final connLocked = _profile.schematicNodes.any(
                              (n) =>
                                  (n.id == conn.fromNodeId ||
                                      n.id == conn.toNodeId) &&
                                  _nodeLocked(n));
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Container(
                                  width: 14,
                                  height: 3,
                                  decoration: BoxDecoration(
                                    color: Color(conn.protocol.colorValue),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${conn.label} · '
                                    '${nodeLabel(conn.fromNodeId)} → '
                                    '${nodeLabel(conn.toNodeId)}',
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 11,
                                        color: Colors.white70),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                connLocked
                                    ? const Padding(
                                        padding: EdgeInsets.all(4),
                                        child: Icon(Icons.lock,
                                            size: 14,
                                            color: Colors.white24),
                                      )
                                    : GestureDetector(
                                        onTap: () {
                                          setSheet(() {});
                                          setState(() {
                                            _config?.connections
                                                .remove(conn);
                                            _dirty = true;
                                          });
                                        },
                                        child: const Padding(
                                          padding: EdgeInsets.all(4),
                                          child: Icon(
                                              Icons.delete_outline,
                                              size: 16,
                                              color: Color(0xFFFF4D6A)),
                                        ),
                                      ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  // ── Section Validate & Lock ───────────────────────────────────────────────
  void _sectionLockSheet(SchematicSection s) {
    final c = _config;
    if (c == null) {
      _toast('Cloud sync required to lock sections');
      return;
    }
    if (c.sectionLock(s).locked) {
      _sectionUnlockDialog(s);
      return;
    }
    final profile = _profile;
    final instruments = instrumentCatalog
        .where((i) => profile.schematicNodes.any((n) => n.instrumentId == i.id))
        .toList();
    final report = CompatibilityEngine.validateVehicle(
      vehicle: profile,
      selectedInstruments: instruments,
    );
    final canLock = report.errorCount == 0;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetCtx).size.height * 0.85),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF0A1025).withAlpha(245),
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: _kTeal.withAlpha(40)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Validate & Lock — ${s.label} · ${c.name} v${c.version}',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white)),
            const SizedBox(height: 4),
            Text(
              'Locking freezes the ${s.label} section — its nodes and wiring. '
              'When Calibration AND Validation are both locked, the whole '
              'config is locked for the test.',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10.5, color: Colors.white54, height: 1.4),
            ),
            const SizedBox(height: 12),
            // Summary banner
            Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color:
                    Color(report.overallSeverity.colorValue).withAlpha(20),
                border: Border.all(
                    color: Color(report.overallSeverity.colorValue)
                        .withAlpha(80)),
              ),
              child: Row(
                children: [
                  Icon(_severityIcon(report.overallSeverity),
                      size: 18,
                      color: Color(report.overallSeverity.colorValue)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      report.isFullyCompatible
                          ? 'Setup checks out — ready to lock'
                          : '${report.errorCount} error(s), '
                              '${report.warningCount} warning(s)',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(report.overallSeverity.colorValue),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: report.results.length,
                itemBuilder: (_, i) {
                  final r = report.results[i];
                  final col = Color(r.severity.colorValue);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(_severityIcon(r.severity),
                            size: 13, color: col),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${r.title} — ${r.message}',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 10.5,
                                color: Colors.white70,
                                height: 1.3),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.pop(sheetCtx),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Text('Cancel',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white70)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: canLock
                        ? () async {
                            Navigator.pop(sheetCtx);
                            try {
                              final by = EngineerAuthService
                                      .instance.currentUser?.email ??
                                  'engineer';
                              await _repo.lockSection(c, s,
                                  lockedBy: by);
                              final fullyLocked = c.bothSectionsLocked;
                              await _loadConfigs();
                              _toast(fullyLocked
                                  ? 'Both sections locked — '
                                      '${c.name} v${c.version} is locked ✓'
                                  : '${s.label} locked ✓');
                            } catch (e) {
                              _toast('Lock failed — $e');
                            }
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        gradient: canLock ? _tealPurpleGradient : null,
                        color:
                            canLock ? null : Colors.white.withAlpha(10),
                      ),
                      child: Text(
                        canLock
                            ? 'Lock ${s.label} 🔒'
                            : 'Fix errors to lock',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color:
                              canLock ? Colors.white : Colors.white30,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// Confirm + unlock a locked section (drops the config back to draft).
  Future<void> _sectionUnlockDialog(SchematicSection s) async {
    final c = _config;
    if (c == null) return;
    final ls = c.sectionLock(s);
    final by = ls.by?.split('@').first ?? 'unknown';
    final when = ls.at == null
        ? ''
        : ' on ${ls.at!.toLocal().toString().split('.').first}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        // Scrolls rather than overflowing: a long list or a small laptop
        // screen otherwise pushes the buttons off the bottom, out of reach.
        scrollable: true,
        backgroundColor: const Color(0xFF0A1025),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Unlock ${s.label}?',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white)),
        content: Text(
          'Locked by $by$when. Unlocking makes its nodes editable again '
          'and drops the config back to draft.',
          style: GoogleFonts.spaceGrotesk(
              fontSize: 12, color: Colors.white70, height: 1.4),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Unlock')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.unlockSection(c, s);
      await _loadConfigs();
      _toast('${s.label} unlocked — editable again');
    } catch (e) {
      _toast('Unlock failed — $e');
    }
  }

  // ── Buses & Pins editor (+ DBC per bus) ───────────────────────────────────
  /// Rebuild the OBD pinout from the bus list: bus pins glow with their
  /// protocol, pins losing their bus become "Unused", power/ground stay.
  void _syncPinoutFromBuses(InstrConfig c) {
    final byPin = {for (final p in c.obdPinout) p.pinNumber: p};
    final fromBuses = <int, OBDPin>{};
    for (final b in c.buses) {
      if (b.obdPinHigh != null) {
        fromBuses[b.obdPinHigh!] = OBDPin(
          pinNumber: b.obdPinHigh!,
          description: b.protocol.isCan ? '${b.name} CANH' : b.name,
          protocol: b.protocol,
          isHighLine: true,
        );
      }
      if (b.obdPinLow != null) {
        fromBuses[b.obdPinLow!] = OBDPin(
          pinNumber: b.obdPinLow!,
          description: b.protocol.isCan ? '${b.name} CANL' : b.name,
          protocol: b.protocol,
          isHighLine: false,
        );
      }
    }
    final result = <OBDPin>[];
    for (var pin = 1; pin <= 16; pin++) {
      if (fromBuses.containsKey(pin)) {
        result.add(fromBuses[pin]!);
      } else {
        final existing = byPin[pin];
        if (existing != null && existing.protocol == null) {
          result.add(existing); // power / ground / ignition — keep as-is
        } else {
          result.add(OBDPin(pinNumber: pin, description: 'Unused'));
        }
      }
    }
    c.obdPinout = result;
  }

  void _busesSheet() {
    final c = _config;
    if (c == null) return;
    final readOnly = c.isLocked;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) => Container(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetCtx).size.height * 0.85),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1025).withAlpha(245),
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: _kTeal.withAlpha(40)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('Vehicle Buses',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                  const Spacer(),
                  if (!readOnly)
                    GestureDetector(
                      onTap: () async {
                        final bus = await _busDialog(null);
                        if (bus != null) {
                          setState(() {
                            c.buses.add(bus);
                            _syncPinoutFromBuses(c);
                            _dirty = true;
                          });
                          setSheet(() {});
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          gradient: _tealPurpleGradient,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.add,
                                size: 13, color: Colors.white),
                            const SizedBox(width: 4),
                            Text('Add Bus',
                                style: GoogleFonts.spaceGrotesk(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'These are this vehicle\'s CAN/LIN buses — edit them when the '
                'PoC vehicle arrives. Pins update the OBD pinout automatically. '
                'Attach the OEM DBC to each bus.',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10, color: Colors.white38, height: 1.4),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: c.buses.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text('No buses defined yet.',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 12, color: Colors.white38)),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: c.buses.length,
                        itemBuilder: (_, i) {
                          final bus = c.buses[i];
                          final col = Color(bus.protocol.colorValue);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              color: const Color(0xFF060B1A),
                              border:
                                  Border.all(color: col.withAlpha(60)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 4,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: col,
                                    borderRadius:
                                        BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(bus.name,
                                          style: GoogleFonts.spaceGrotesk(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white),
                                          overflow:
                                              TextOverflow.ellipsis),
                                      Text(
                                        '${bus.protocol.label}'
                                        '${bus.obdPinHigh != null ? ' · pins ${bus.obdPinHigh}/${bus.obdPinLow ?? '—'}' : ''}',
                                        style: GoogleFonts.spaceGrotesk(
                                            fontSize: 10, color: col),
                                      ),
                                    ],
                                  ),
                                ),
                                // DBC chip
                                GestureDetector(
                                  onTap: () => bus.dbcFile == null
                                      ? (readOnly
                                          ? null
                                          : _attachDbc(c, i, setSheet))
                                      : _dbcViewerSheet(
                                          c, i, setSheet, readOnly),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 5),
                                    decoration: BoxDecoration(
                                      borderRadius:
                                          BorderRadius.circular(8),
                                      color: bus.dbcFile != null
                                          ? _kTeal.withAlpha(18)
                                          : Colors.white.withAlpha(8),
                                      border: Border.all(
                                          color: bus.dbcFile != null
                                              ? _kTeal.withAlpha(80)
                                              : Colors.white24),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          bus.dbcFile != null
                                              ? Icons.description
                                              : Icons.upload_file,
                                          size: 12,
                                          color: bus.dbcFile != null
                                              ? _kTeal
                                              : Colors.white38,
                                        ),
                                        const SizedBox(width: 4),
                                        ConstrainedBox(
                                          constraints:
                                              const BoxConstraints(
                                                  maxWidth: 90),
                                          child: Text(
                                            bus.dbcFile ?? 'DBC',
                                            overflow:
                                                TextOverflow.ellipsis,
                                            style:
                                                GoogleFonts.spaceGrotesk(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w600,
                                              color: bus.dbcFile != null
                                                  ? _kTeal
                                                  : Colors.white38,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (!readOnly) ...[
                                  const SizedBox(width: 6),
                                  GestureDetector(
                                    onTap: () async {
                                      final edited =
                                          await _busDialog(bus);
                                      if (edited != null) {
                                        setState(() {
                                          c.buses[i] = edited;
                                          _syncPinoutFromBuses(c);
                                          _dirty = true;
                                        });
                                        setSheet(() {});
                                      }
                                    },
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(Icons.edit,
                                          size: 15,
                                          color: Colors.white38),
                                    ),
                                  ),
                                  GestureDetector(
                                    onTap: () {
                                      final removed = c.buses[i];
                                      setState(() {
                                        c.buses.removeAt(i);
                                        _syncPinoutFromBuses(c);
                                        _dirty = true;
                                      });
                                      // best-effort DBC cleanup
                                      _repo
                                          .removeDbc(c.id, removed.id)
                                          .catchError((_) {});
                                      setSheet(() {});
                                    },
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(Icons.delete_outline,
                                          size: 15,
                                          color: Color(0xFFFF4D6A)),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  /// Add/edit one bus. Returns the new [VehicleBus], or null on cancel.
  Future<VehicleBus?> _busDialog(VehicleBus? existing) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final pinHCtrl = TextEditingController(
        text: existing?.obdPinHigh?.toString() ?? '');
    final pinLCtrl =
        TextEditingController(text: existing?.obdPinLow?.toString() ?? '');
    BusProtocol proto = existing?.protocol ?? BusProtocol.can2A;
    const vehicleProtocols = [
      BusProtocol.can2A,
      BusProtocol.can2B,
      BusProtocol.canFD,
      BusProtocol.lin,
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setD) => AlertDialog(
          // Scrolls rather than overflowing: a long list or a small laptop
          // screen otherwise pushes the buttons off the bottom, out of reach.
          scrollable: true,
          backgroundColor: const Color(0xFF0A1025),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16)),
          title: Text(existing == null ? 'Add Bus' : 'Edit Bus',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: existing == null,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: Colors.white),
                decoration: const InputDecoration(
                    labelText: 'Bus name (e.g. PT_CAN)'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<BusProtocol>(
                initialValue: proto,
                dropdownColor: const Color(0xFF0A1025),
                decoration: const InputDecoration(labelText: 'Protocol'),
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: Colors.white),
                items: vehicleProtocols
                    .map((p) => DropdownMenuItem(
                        value: p,
                        child: Text(p.label,
                            style:
                                TextStyle(color: Color(p.colorValue)))))
                    .toList(),
                onChanged: (v) => setD(() => proto = v ?? proto),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: pinHCtrl,
                      keyboardType: TextInputType.number,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 12, color: Colors.white),
                      decoration: const InputDecoration(
                          labelText: 'OBD pin H (1–16)'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: pinLCtrl,
                      keyboardType: TextInputType.number,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 12, color: Colors.white),
                      decoration: const InputDecoration(
                          labelText: 'OBD pin L (1–16)'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: Text(existing == null ? 'Add' : 'Save')),
          ],
        ),
      ),
    );
    if (ok != true) return null;
    int? parsePin(String s) {
      final v = int.tryParse(s.trim());
      return (v != null && v >= 1 && v <= 16) ? v : null;
    }

    final name = nameCtrl.text.trim();
    return VehicleBus(
      id: existing?.id ??
          'bus${DateTime.now().microsecondsSinceEpoch}',
      name: name.isEmpty ? proto.label : name,
      protocol: proto,
      obdPinHigh: parsePin(pinHCtrl.text),
      obdPinLow: parsePin(pinLCtrl.text),
      description: existing?.description,
      dbcFile: existing?.dbcFile,
    );
  }

  // ── DBC attach / view ─────────────────────────────────────────────────────
  Future<void> _attachDbc(InstrConfig c, int busIndex,
      void Function(void Function()) setSheet) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['dbc'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;
    final bytes = f.bytes;
    if (bytes == null) {
      _toast('Could not read the file');
      return;
    }
    final content = utf8.decode(bytes, allowMalformed: true);
    final msgs = parseDbc(content);
    final sigCount = dbcSignalCount(msgs);
    try {
      await _repo.upsertDbc(
        configId: c.id,
        busId: c.buses[busIndex].id,
        fileName: f.name,
        content: content,
        messageCount: msgs.length,
        signalCount: sigCount,
        uploadedBy: EngineerAuthService.instance.currentUser?.email,
      );
      setState(() {
        c.buses[busIndex] = c.buses[busIndex].copyWith(dbcFile: f.name);
      });
      await _repo.saveConfig(c);
      setSheet(() {});
      _toast('${f.name} attached — ${msgs.length} messages, '
          '$sigCount signals');
    } catch (e) {
      _toast('DBC upload failed — $e');
    }
  }

  void _dbcViewerSheet(InstrConfig c, int busIndex,
      void Function(void Function()) setBusSheet, bool readOnly) {
    final bus = c.buses[busIndex];
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetCtx).size.height * 0.85),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF0A1025).withAlpha(245),
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: _kTeal.withAlpha(40)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.description, size: 16, color: _kTeal),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${bus.dbcFile} — ${bus.name}',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Colors.white),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!readOnly) ...[
                  GestureDetector(
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _attachDbc(c, busIndex, setBusSheet);
                    },
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.upload_file,
                          size: 16, color: Colors.white54),
                    ),
                  ),
                  GestureDetector(
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      try {
                        await _repo.removeDbc(c.id, bus.id);
                        setState(() {
                          c.buses[busIndex] =
                              c.buses[busIndex].copyWith(clearDbc: true);
                        });
                        await _repo.saveConfig(c);
                        setBusSheet(() {});
                        _toast('DBC removed');
                      } catch (e) {
                        _toast('Remove failed — $e');
                      }
                    },
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.delete_outline,
                          size: 16, color: Color(0xFFFF4D6A)),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Flexible(
              child: FutureBuilder<String?>(
                future: _repo.getDbcContent(c.id, bus.id),
                builder: (ctx, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                          child: CircularProgressIndicator(
                              color: _kTeal, strokeWidth: 2)),
                    );
                  }
                  final content = snap.data;
                  if (content == null) {
                    return Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text('DBC content not found in cloud.',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 12, color: Colors.white38)),
                    );
                  }
                  final msgs = parseDbc(content);
                  if (msgs.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text('No messages parsed from this DBC.',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 12, color: Colors.white38)),
                    );
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    itemCount: msgs.length,
                    itemBuilder: (_, i) {
                      final m = msgs[i];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: const Color(0xFF060B1A),
                          border: Border.all(
                              color: _kTeal.withAlpha(25)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    m.name,
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  '${m.idHex} · ${m.dlc}B',
                                  style: GoogleFonts.spaceGrotesk(
                                      fontSize: 9.5, color: _kTeal),
                                ),
                              ],
                            ),
                            if (m.signals.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                m.signals.join(' · '),
                                style: GoogleFonts.spaceGrotesk(
                                    fontSize: 9.5,
                                    color: Colors.white38,
                                    height: 1.3),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _viewToggle(
      String label, IconData icon, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: active ? _tealPurpleGradient : null,
          color: active ? null : const Color(0xFF0A1025).withAlpha(180),
          border: active
              ? null
              : Border.all(color: const Color(0xFF00F3FF).withAlpha(35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? Colors.white : Colors.white54),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? Colors.white : Colors.white54,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Legend rows — one per wire GROUP (PT CAN, Body CAN, Power …), not per
  /// protocol. Protocol legends were useless here: every vehicle bus is classic
  /// CAN, so the old legend read "CAN 2.0A" for three different buses. A
  /// numbered group is named for its line ("PT CAN", not "CAN 1": a reviewer,
  /// 9 Dec 2026, found the vehicle-side numbers confusing beside the
  /// Raptor's and the GL2000's own channel numbers).
  List<Widget> _legendItems() {
    // Insertion-ordered so the legend follows the wiring order in the profile.
    final byId = {for (final n in _profile.schematicNodes) n.id: n};
    final groups = <String, Color>{};
    for (final c in _profile.schematicConnections) {
      groups.putIfAbsent(_legendName(c, byId), () => Color(wireColorValue(c)));
    }
    const amber = Color(0xFFFFD54F);
    final terminator = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _TerminatorChip('CAN'),
        const SizedBox(width: 4),
        Text(
          'terminator',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: amber.withAlpha(230),
          ),
        ),
      ],
    );
    return [..._wireLegend(groups), terminator];
  }

  /// A wire group's name: a numbered bus by the card it feeds from the
  /// vehicle ("PT CAN"), else by its own label ("VBOX CAN").
  String _legendName(SchematicConnection c, Map<String, SchematicNode> byId) {
    final key = wireLegendKey(c);
    final idx = c.busIndex;
    if (idx == null || key != 'CAN $idx') return key;
    final same = _profile.schematicConnections.where((d) => d.busIndex == idx);
    for (final d in same) {
      final to = byId[d.toNodeId];
      if (to?.nodeType == InstrumentCategory.connector) return to!.label;
    }
    final label = same.first.label.trim();
    return label.isEmpty ? key : label;
  }

  List<Widget> _wireLegend(Map<String, Color> groups) {
    return groups.entries.map((e) {
      final color = e.value;
      return Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 3.5,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
                boxShadow: [
                  BoxShadow(color: color.withAlpha(120), blurRadius: 4),
                ],
              ),
            ),
            const SizedBox(width: 5),
            Text(
              e.key,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: color.withAlpha(230),
              ),
            ),
          ],
        ),
      );
    }).toList();
  }

  void _onNodeTap(BuildContext context, SchematicNode node) {
    // Link mode: first tap picks the source, second tap creates a connection.
    if (_editMode && _linking) {
      if (_linkFromId == null) {
        setState(() => _linkFromId = node.id);
        return;
      }
      if (_linkFromId == node.id) {
        setState(() => _linkFromId = null); // tap again to deselect
        return;
      }
      _finishLink(node);
      return;
    }

    setState(() => _selectedNodeId = node.id);

    // Find linked instrument
    Instrument? inst;
    if (node.instrumentId != null) {
      inst = instrumentCatalog
          .where((i) => i.id == node.instrumentId)
          .firstOrNull;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _nodeDetailSheet(sheetCtx, node, inst),
    ).whenComplete(() {
      if (mounted) setState(() => _selectedNodeId = null);
    });
  }

  /// Complete a link started in link mode: pick protocol + label, then add.
  Future<void> _finishLink(SchematicNode toNode) async {
    final fromId = _linkFromId!;
    final fromNode =
        _profile.schematicNodes.where((n) => n.id == fromId).firstOrNull;
    if ((fromNode != null && _nodeLocked(fromNode)) || _nodeLocked(toNode)) {
      _toast('Locked section — unlock it to change its wiring');
      setState(() => _linkFromId = null);
      return;
    }
    BusProtocol proto = BusProtocol.can2A;
    final labelCtrl = TextEditingController(text: 'CAN');
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setD) => AlertDialog(
          // Scrolls rather than overflowing: a long list or a small laptop
          // screen otherwise pushes the buttons off the bottom, out of reach.
          scrollable: true,
          backgroundColor: const Color(0xFF0A1025),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16)),
          title: Text('New Connection',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<BusProtocol>(
                initialValue: proto,
                dropdownColor: const Color(0xFF0A1025),
                decoration: const InputDecoration(labelText: 'Protocol'),
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: Colors.white),
                items: BusProtocol.values
                    .map((p) => DropdownMenuItem(
                        value: p,
                        child: Text(p.label,
                            style: TextStyle(
                                color: Color(p.colorValue)))))
                    .toList(),
                onChanged: (v) => setD(() {
                  if (v != null) {
                    proto = v;
                    labelCtrl.text = v.label;
                  }
                }),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: labelCtrl,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: Colors.white),
                decoration: const InputDecoration(labelText: 'Label'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok == true && _config != null) {
      setState(() {
        _config!.connections.add(SchematicConnection(
          fromNodeId: fromId,
          toNodeId: toNode.id,
          label: labelCtrl.text.trim().isEmpty
              ? proto.label
              : labelCtrl.text.trim(),
          protocol: proto,
        ));
        _dirty = true;
        _linkFromId = null;
      });
    } else {
      setState(() => _linkFromId = null);
    }
  }

  Widget _nodeDetailSheet(
      BuildContext sheetCtx, SchematicNode node, Instrument? inst) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1025).withAlpha(245),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: _kTeal.withAlpha(40)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Title
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _kTeal.withAlpha(18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(_mapIcon(node.nodeType.icon),
                      color: _kTeal, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShaderMask(
                        shaderCallback: (b) =>
                            _tealPurpleGradient.createShader(b),
                        child: Text(
                          node.label,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (node.sublabel != null)
                        Text(
                          node.sublabel!,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 12,
                            color: Colors.white54,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (inst != null) ...[
              const SizedBox(height: 16),
              Divider(color: _kTeal.withAlpha(25), height: 1),
              const SizedBox(height: 14),
              _detailRow('Brand', inst.brand),
              _detailRow('Category', inst.category.label),
              _detailRow('Status', inst.status.label),
              _detailRow('CAN FD', inst.supportsCAnFD ? 'Yes' : 'No'),
              _detailRow('Quantity', '${inst.quantity}'),
              _detailRow('Total Channels', '${inst.totalChannels}'),
              const SizedBox(height: 10),
              Text(
                inst.description,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  color: Colors.white70,
                  height: 1.4,
                ),
              ),
              if (inst.notes != null) ...[
                const SizedBox(height: 8),
                Text(
                  inst.notes!,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontStyle: FontStyle.italic,
                    color: _kTeal.withAlpha(180),
                    height: 1.3,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              // Protocol badges
              Text(
                'Supported Protocols',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.white54,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: inst.supportedProtocols.map((p) {
                  return Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Color(p.colorValue).withAlpha(20),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: Color(p.colorValue).withAlpha(50)),
                    ),
                    child: Text(
                      p.label,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(p.colorValue),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
            if (inst == null) ...[
              const SizedBox(height: 14),
              Text(
                'Node type: ${node.nodeType.label}',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  color: Colors.white54,
                ),
              ),
            ],
            if (_nodeLocked(node)) ...[
              const SizedBox(height: 16),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: const Color(0xFF4CAF50).withAlpha(15),
                    border: Border.all(
                        color: const Color(0xFF4CAF50).withAlpha(80)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock,
                          size: 13, color: Color(0xFF4CAF50)),
                      const SizedBox(width: 6),
                      Text(
                        '${node.section.label} is locked — unlock to edit',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF4CAF50),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_editMode && _canEdit && !_nodeLocked(node)) ...[
              const SizedBox(height: 16),
              Center(
                child: GestureDetector(
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    setState(() {
                      _config!.nodes.removeWhere((n) => n.id == node.id);
                      _config!.connections.removeWhere((con) =>
                          con.fromNodeId == node.id ||
                          con.toNodeId == node.id);
                      _dirty = true;
                    });
                    _toast('Node removed');
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: const Color(0xFFFF4D6A).withAlpha(20),
                      border: Border.all(
                          color: const Color(0xFFFF4D6A).withAlpha(90)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.delete_outline,
                            size: 15, color: Color(0xFFFF4D6A)),
                        const SizedBox(width: 6),
                        Text(
                          'Remove from Schematic',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFFFF4D6A),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                color: Colors.white38,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  SCHEMATIC PAINTER
// ═════════════════════════════════════════════════════════════════════════════
/// A wire label waiting to be placed once every wire has been drawn.
class _WireLabel {
  final String text;
  final Offset anchor;
  final Color color;
  const _WireLabel(this.text, this.anchor, this.color);
}

/// Draws the routes from [routeSchematic]: solid wires with an arrowhead at
/// each target, a junction dot where a wire splits, a short break where one
/// wire only crosses another, and a small dot travelling each wire in the
/// direction of flow. With a card selected, its wires are lit and the rest
/// fade back.
/// One channel inside a [PortBlock] card ('CAN 3 · Display'), against the
/// edge its wire meets, with a "120 Ω" chip if that line ends here.
class _PortRowView extends StatelessWidget {
  final PortRow row;
  final Color accent;
  final String? terminator;
  const _PortRowView({required this.row, required this.accent, this.terminator});

  @override
  Widget build(BuildContext context) {
    final onRight = row.right && !row.left;
    final rest = row.caption.startsWith(row.channel)
        ? row.caption.substring(row.channel.length)
        : ' · ${row.caption}';
    final text = Text.rich(
      TextSpan(children: [
        TextSpan(
          text: row.channel,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 7.5,
            fontWeight: FontWeight.w800,
            color: row.power ? const Color(kWirePowerColor) : Colors.white,
          ),
        ),
        TextSpan(
          text: rest,
          style: GoogleFonts.spaceGrotesk(fontSize: 7.5, color: Colors.white60),
        ),
      ]),
      key: ValueKey('port-row-${row.channel}'),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textAlign: onRight ? TextAlign.right : TextAlign.left,
    );
    final chip = terminator == null ? null : _TerminatorChip(terminator!);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Row(
        mainAxisAlignment: onRight ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: onRight
            ? [if (chip != null) ...[chip, const SizedBox(width: 3)], Flexible(child: text)]
            : [Flexible(child: text), if (chip != null) ...[const SizedBox(width: 3), chip]],
      ),
    );
  }
}

/// A 120 Ω terminating resistor at this end of a CAN line.
class _TerminatorChip extends StatelessWidget {
  final String network;
  const _TerminatorChip(this.network);

  static const Color _c = Color(0xFFFFD54F);

  @override
  Widget build(BuildContext context) => Tooltip(
        message: '120 Ω terminating resistor: the only one on the $network line',
        child: Container(
          key: const ValueKey('terminator-120'),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0.5),
          decoration: BoxDecoration(
            color: _c.withAlpha(28),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: _c.withAlpha(200), width: 0.8),
          ),
          child: Text('120 Ω',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 7, fontWeight: FontWeight.w800, color: _c, height: 1.1)),
        ),
      );
}

/// What to do before flashing the Raptor, on the canvas beside the wiring.
/// The flashing interface itself is not drawn: it is not always connected
/// (a reviewer, 9 Dec 2026).
class _FlashingNotes extends StatelessWidget {
  const _FlashingNotes();

  static const List<String> points = [
    'Remove all Raptor CAN connections (CAN 1–4) before flashing.',
    'Connect the flashing interface (Kvaser) to the Raptor alone, and check '
        'that line has 120 Ω termination: about 120 Ω across CAN H and CAN L, '
        'power off.',
    'Keep the Raptor on a steady 12 V from the PDB during the flash; then '
        'reconnect CAN 1–4 and check each channel.',
  ];

  static const Color _c = Color(0xFFFFB547);

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('flashing-notes'),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        decoration: BoxDecoration(
          color: const Color(0xFF0A1025).withAlpha(235),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _c.withAlpha(90)),
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const Icon(Icons.flash_on, size: 12, color: _c),
                const SizedBox(width: 4),
                Text('BEFORE FLASHING THE RAPTOR',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: _c)),
              ]),
              const SizedBox(height: 5),
              for (final p in points)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('•  ',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 9.5, color: _c, height: 1.35)),
                    Expanded(
                      child: Text(p,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 9.5, color: Colors.white70, height: 1.35)),
                    ),
                  ]),
                ),
            ],
          ),
        ),
      );
}

class _SchematicPainter extends CustomPainter {
  final SchematicRoutes routes;
  final List<Rect> cards;
  final double canvasWidth;
  final double canvasHeight;
  final double animValue;
  final String? selectedNodeId;

  _SchematicPainter({
    required this.routes,
    required this.cards,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.animValue,
    this.selectedNodeId,
  });

  static const double _breakGap = 9;
  static const Color _ink = Color(0xFF0A1025);

  bool _lit(SchematicTrunk t) =>
      selectedNodeId == null || t.touches(selectedNodeId!);

  @override
  void paint(Canvas canvas, Size size) {
    final focus = selectedNodeId != null;
    // Faded wires first, so the lit ones are drawn over them.
    for (final pass in const [false, true]) {
      for (final t in routes.trunks) {
        if (_lit(t) == pass) _drawTrunk(canvas, t, lit: pass, strong: focus && pass);
      }
    }

    // Wire labels, nudged clear of the cards (and the notes), of every other
    // wire (a TMS_CAN label sat on the HUF's red power line, 9 Dec 2026),
    // and of each other. Channels are listed inside the cards themselves.
    final blocked = [for (final r in cards) r.inflate(6)];
    final placed = <Rect>[];
    for (final t in routes.trunks) {
      if (!_lit(t) || t.label == null || t.labelAnchor == null) continue;
      final l = _WireLabel(t.label!, t.labelAnchor!, t.color);
      final wires = [
        for (final u in routes.trunks)
          if (!identical(u, t))
            for (final s in u.segments) Rect.fromPoints(s.a, s.b).inflate(3),
      ];
      final spot = _labelSpot(l.text, l.anchor, [...blocked, ...wires], placed);
      if (spot == null) continue; // nowhere clear — the colour still reads
      _drawLabel(canvas, l.text, spot.center, l.color);
      placed.add(spot);
    }
  }

  void _drawTrunk(Canvas canvas, SchematicTrunk t,
      {required bool lit, required bool strong}) {
    final color = t.color.withAlpha(lit ? 235 : 38);
    final width = strong ? 2.6 : 2.0;

    if (strong) {
      final glow = Paint()
        ..color = t.color.withAlpha(70)
        ..strokeWidth = 7
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      for (final s in t.segments) {
        canvas.drawLine(s.a, s.b, glow);
      }
    }

    final line = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final s in t.segments) {
      if (!s.isVertical || s.breaks.isEmpty) {
        canvas.drawLine(s.a, s.b, line);
        continue;
      }
      // Break the vertical where another wire crosses: "no connection here".
      final x = s.a.dx;
      final y0 = math.min(s.a.dy, s.b.dy), y1 = math.max(s.a.dy, s.b.dy);
      var from = y0;
      for (final y in [...s.breaks]..sort()) {
        final to = y - _breakGap / 2;
        if (to > from) canvas.drawLine(Offset(x, from), Offset(x, to), line);
        from = y + _breakGap / 2;
      }
      if (y1 > from) canvas.drawLine(Offset(x, from), Offset(x, y1), line);
    }

    // Arrowheads into each target.
    final fill = Paint()..color = color;
    for (final (tip, dir) in t.arrows) {
      final base = tip - dir * 7;
      final n = Offset(-dir.dy, dir.dx) * 4;
      canvas.drawPath(
          Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo(base.dx + n.dx, base.dy + n.dy)
            ..lineTo(base.dx - n.dx, base.dy - n.dy)
            ..close(),
          fill);
    }

    // Junction dots where the wire splits.
    for (final j in t.junctions) {
      canvas.drawCircle(j, 4.4, Paint()..color = _ink);
      canvas.drawCircle(j, 3.4, fill);
    }

    // One dot travelling each branch, source → target.
    if (!lit) return;
    final dot = Paint()..color = Colors.white.withAlpha(225);
    final halo = Paint()
      ..color = t.color.withAlpha(150)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    for (var i = 0; i < t.branches.length; i++) {
      final p = _along(t.branches[i], (animValue + i * 0.23) % 1.0);
      if (p == null) continue;
      canvas.drawCircle(p, 4, halo);
      canvas.drawCircle(p, 2.1, dot);
    }
  }

  /// The point a fraction [f] of the way along a polyline.
  static Offset? _along(List<Offset> pts, double f) {
    var total = 0.0;
    for (var i = 1; i < pts.length; i++) {
      total += (pts[i] - pts[i - 1]).distance;
    }
    if (total <= 0) return null;
    var d = total * f;
    for (var i = 1; i < pts.length; i++) {
      final seg = (pts[i] - pts[i - 1]).distance;
      if (d <= seg && seg > 0) return Offset.lerp(pts[i - 1], pts[i], d / seg);
      d -= seg;
    }
    return pts.last;
  }

  static const List<Offset> _labelNudges = [
    Offset(0, -13),
    Offset(0, 14),
    Offset(0, -30),
    Offset(0, 31),
    Offset(40, -13),
    Offset(-40, -13),
    Offset(40, 14),
    Offset(-40, 14),
    Offset(0, -48),
    Offset(0, 49),
    // Last: on its own line, where a short run between two cards leaves no
    // room beside it (the Raptor → GL2000 output).
    Offset.zero,
  ];

  TextPainter _layoutLabel(String text, Color color) => TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: color,
            fontFamily: 'Space Grotesk',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  /// First candidate position that clears the cards, the labels already
  /// placed, and the canvas edges. Null when every candidate collides.
  Rect? _labelSpot(
      String text, Offset anchor, List<Rect> blocked, List<Rect> placed) {
    final tp = _layoutLabel(text, Colors.white);
    final w = tp.width + 12;
    final h = tp.height + 7;
    for (final nudge in _labelNudges) {
      final r = Rect.fromCenter(center: anchor + nudge, width: w, height: h);
      if (r.left < 2 ||
          r.top < 2 ||
          r.right > canvasWidth - 2 ||
          r.bottom > canvasHeight - 2) {
        continue;
      }
      if (blocked.any(r.overlaps) || placed.any(r.overlaps)) continue;
      return r;
    }
    return null;
  }

  void _drawLabel(Canvas canvas, String text, Offset pos, Color color) {
    final tp = _layoutLabel(text, color);
    // Near-opaque chip with a hairline in the wire's own colour, so a label
    // is always tied back to the line it belongs to.
    final bg = RRect.fromRectAndRadius(
      Rect.fromCenter(center: pos, width: tp.width + 12, height: tp.height + 7),
      const Radius.circular(5),
    );
    canvas.drawRRect(bg, Paint()..color = const Color(0xFF050811).withAlpha(240));
    canvas.drawRRect(
      bg,
      Paint()
        ..color = color.withAlpha(130)
        ..strokeWidth = 1
        ..style = PaintingStyle.stroke,
    );
    tp.paint(canvas, Offset(pos.dx - tp.width / 2, pos.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(_SchematicPainter old) =>
      old.animValue != animValue ||
      old.selectedNodeId != selectedNodeId ||
      !identical(old.routes, routes);
}


// ═════════════════════════════════════════════════════════════════════════════
//  OBD-II PINOUT VIEW — animated, per-vehicle
// ═════════════════════════════════════════════════════════════════════════════
class _ObdPinoutView extends StatelessWidget {
  final List<OBDPin> pins;
  final AnimationController glow;
  const _ObdPinoutView({required this.pins, required this.glow});

  @override
  Widget build(BuildContext context) {
    final sorted = [...pins]..sort((a, b) => a.pinNumber.compareTo(b.pinNumber));
    final top = sorted.where((p) => p.pinNumber <= 8).toList();
    final bottom = sorted.where((p) => p.pinNumber >= 9).toList();

    return AnimatedBuilder(
      animation: glow,
      builder: (context, _) {
        final t = glow.value;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.settings_input_hdmi, color: _kTeal, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    'OBD-II Diagnostic Connector · 16-pin',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Connector housing (trapezoid-ish)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF060B1A).withAlpha(230),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(10),
                      bottom: Radius.circular(22),
                    ),
                    border: Border.all(color: _kTeal.withAlpha(60)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [for (final p in top) _pinCell(p, t)],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [for (final p in bottom) _pinCell(p, t)],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Glowing pins carry an active bus on this vehicle. '
                'Grey pins are power, ground or unused.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  color: Colors.white38,
                  height: 1.4,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _pinCell(OBDPin p, double t) {
    final active = p.protocol != null;
    final col =
        active ? Color(p.protocol!.colorValue) : const Color(0xFF6B7490);
    final pulse = active ? (0.35 + t * 0.55) : 0.0;
    return Container(
      width: 96,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      decoration: BoxDecoration(
        color: col.withAlpha(active ? (16 + (t * 22).toInt()) : 10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: col.withAlpha(active ? 150 : 45),
          width: active ? 1.2 : 0.8,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: col.withAlpha((pulse * 110).toInt()),
                  blurRadius: 12,
                ),
              ]
            : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: col.withAlpha(40),
              border: Border.all(color: col.withAlpha(170)),
            ),
            alignment: Alignment.center,
            child: Text(
              '${p.pinNumber}',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: col,
              ),
            ),
          ),
          const SizedBox(height: 5),
          if (p.protocol != null)
            Text(
              p.protocol!.shortLabel,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: col,
              ),
            ),
          const SizedBox(height: 2),
          Text(
            p.description,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 8.5,
              color: Colors.white54,
              height: 1.15,
            ),
          ),
        ],
      ),
    );
  }
}
