import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import 'dart:ui';
import 'dart:math' as math;

import '../../routes/app_routes.dart';
import '../../services/billing_baseline.dart';
import '../../services/dashboard_insights.dart';
import '../../services/project_catalog.dart';
import '../../services/project_manager.dart';
import 'dashboard_panels.dart';
import '../../services/project_status_service.dart';
import '../../services/po_budget_loader.dart';
import '../../services/project_registry.dart';
import 'new_project_dialog.dart';
import '../../services/session_keepalive.dart';
import '../../services/spend_breakdown_service.dart';
import '../../theme/admin_tone.dart';
import 'projects_page_reads.dart';
import 'spend_detail_dialog.dart';

// ─── Project metadata registry ────────────────────────────────────────────────
class _CarDetail {
  final String name;
  final IconData icon;
  const _CarDetail(this.name, this.icon);
}

/// Explicit lifecycle state for a PoC. Set per project below rather than
/// inferred from session count, so a finished project (Mahindra EV) can read
/// "Completed" while keeping its billing history.
enum ProjectStatus { active, paused, upcoming, completed }

extension ProjectStatusExt on ProjectStatus {
  String get label {
    switch (this) {
      case ProjectStatus.active: return 'ACTIVE';
      case ProjectStatus.paused: return 'PAUSED';
      case ProjectStatus.upcoming: return 'UPCOMING';
      case ProjectStatus.completed: return 'COMPLETED';
    }
  }

  /// Badge colour. Active/Upcoming follow the card accent; Paused is amber so
  /// a stopped programme is visibly different from a running one at a glance;
  /// Completed is green.
  Color color(Color accent) {
    switch (this) {
      case ProjectStatus.active: return accent;
      case ProjectStatus.paused: return const Color(0xFFFFB547);
      case ProjectStatus.upcoming: return accent;
      case ProjectStatus.completed: return const Color(0xFF22C55E);
    }
  }
}

class _ProjectMeta {
  final String displayName;
  final String vehicle;
  final String vehicleType;
  final String description;
  final String? imagePath;

  /// True when [imagePath] is a photograph that carries its own scenery rather
  /// than a vehicle cut out on a dark ground.
  ///
  /// The cutouts are floated over the card and dissolved at the edges, which
  /// only works because there is nothing behind the vehicle to dissolve. A
  /// photograph run through the same treatment reads as a bright rectangle
  /// pasted onto a dark card, so it is laid in full-bleed and dimmed instead —
  /// deliberate backdrop rather than failed cutout. Swap in a background-free
  /// image and this can go back to false.
  final bool imageHasBackdrop;

  /// Who took the photo and its licence, printed small on the card. Required
  /// by the Creative Commons licence of the Wikimedia Commons pictures.
  final String? imageCredit;

  final Color accentColor;
  final Color glowColor;
  final List<String> specs;
  final List<_CarDetail> details;
  final ProjectStatus status;
  const _ProjectMeta({
    required this.displayName,
    required this.vehicle,
    required this.vehicleType,
    required this.description,
    this.imagePath,
    this.imageHasBackdrop = false,
    this.imageCredit,
    required this.accentColor,
    required this.glowColor,
    this.specs = const [],
    this.details = const [],
    this.status = ProjectStatus.upcoming,
  });
}

/// Accent colours for programmes added from the app, taken in turn.
const _addedAccents = [
  Color(0xFFB794F6),
  Color(0xFFF59E0B),
  Color(0xFF22C55E),
  Color(0xFFF472B6),
  Color(0xFF38BDF8),
];

/// A card for a programme added from the app: its looked-up picture laid in
/// full-bleed (a photograph carries its own scenery), its three chips, and
/// its details on hover.
_ProjectMeta _metaForAdded(ProgrammeProfile p, int i) {
  final accent = _addedAccents[i % _addedAccents.length];
  return _ProjectMeta(
    displayName: p.displayName,
    vehicle: p.vehicle,
    vehicleType: p.vehicleType.isEmpty
        ? (p.powertrain == 'bev' ? 'Battery Electric Vehicle' : 'Passenger vehicle')
        : p.vehicleType,
    description: p.summary.isEmpty
        ? 'Goodyear SightLine validation on the ${p.vehicle}.'
        : p.summary,
    imagePath: (p.imageUrl ?? '').isEmpty ? null : p.imageUrl,
    imageHasBackdrop: true,
    accentColor: accent,
    glowColor: accent,
    specs: p.specs,
    details: [for (final d in p.details) _CarDetail(d, Icons.info_outline_rounded)],
  );
}

/// An asset, or a picture on the web for a programme added from the app.
Widget _vehicleImage(String path,
    {BoxFit fit = BoxFit.cover, double? height, Alignment alignment = Alignment.center}) {
  if (path.startsWith('http')) {
    return Image.network(path,
        fit: fit,
        height: height,
        alignment: alignment,
        errorBuilder: (_, __, ___) => const Center(
            child: Icon(Icons.directions_car_outlined, color: Colors.white24, size: 56)));
  }
  return Image.asset(path, fit: fit, height: height, alignment: alignment);
}

const _knownProjects = {
  'mahindra ev poc': _ProjectMeta(
    displayName: 'Mahindra EV PoC',
    vehicle: 'Mahindra XEV 9e',
    vehicleType: 'Battery Electric Vehicle',
    description: 'Goodyear SightLine validation on the Mahindra XEV 9e BEV platform. '
        'Real-time tire-road friction estimation, aquaplaning onset detection and tire health '
        'monitoring integrated with the vehicle\'s ADAS stack at NATRAX proving ground.',
    imagePath: 'assets/images/mahindra_xev9e_hero.png',
    status: ProjectStatus.completed,
    accentColor: Color(0xFFE8002D),
    glowColor: Color(0xFFE8002D),
    specs: ['INGLO Architecture', '79 kWh Battery', 'AWD · 285 kW'],
    details: [
      _CarDetail('Approved OEM Size: 235/55 R19', Icons.circle_outlined),
      _CarDetail('INGLO EV Architecture Platform', Icons.layers_rounded),
      _CarDetail('79 kWh LFP Battery (175 kW DC Fast)', Icons.battery_charging_full_rounded),
      _CarDetail('Dual-Motor AWD · 285 kW (382 hp)', Icons.bolt_rounded),
      _CarDetail('MIDC Certified Range: 560 km', Icons.map_rounded),
    ],
  ),
  'mahindra ice poc': _ProjectMeta(
    displayName: 'Mahindra ICE PoC',
    vehicle: 'Mahindra XUV 7XO',
    vehicleType: 'Internal Combustion Engine SUV',
    description: 'SightLine sensor fusion and friction estimation benchmarking on the Mahindra XUV 7XO ICE platform. '
        'Validating pressure & load sensing, predictive maintenance alerts, and tire wear state '
        'measurement across dynamic handling tracks.',
    imagePath: 'assets/images/mahindra_7xo.webp',
    status: ProjectStatus.active,
    accentColor: Color(0xFF4A9EFF),
    glowColor: Color(0xFF4A9EFF),
    specs: ['mStallion 3.0 Turbo', 'AdrenoX 5.0', '4WD · 206 kW'],
    details: [
      _CarDetail('Approved OEM Size: 235/60 R18', Icons.circle_outlined),
      _CarDetail('mStallion 2.0L TGDi Turbo Petrol', Icons.settings_suggest_rounded),
      _CarDetail('Output: 200 hp @ 380 Nm Torque', Icons.speed_rounded),
      _CarDetail('Transmission: 6-Speed AT / 4WD', Icons.settings_input_component_rounded),
      _CarDetail('Frequency Selective Damping (FSD)', Icons.build_circle_rounded),
    ],
  ),
  // Replaced the Kia Sonet in this slot on 8 Dec 2026. The specs are the
  // European Bayon's published ones and are PLACEHOLDERS until the vehicle
  // arrives: engine, gearbox and tyre size all need confirming. The Sonet's
  // confirmed 215/60 R16 does not carry over.
  //
  // Photo: "2021 Hyundai Bayon Premium T-GDi MHEV 1.0 (1).jpg" by Vauxford,
  // CC BY-SA 4.0, Wikimedia Commons (the Wikipedia article's lead picture),
  // scaled to 960 px. https://commons.wikimedia.org/wiki/File:2021_Hyundai_Bayon_Premium_T-GDi_MHEV_1.0_(1).jpg
  'hyundai bayon poc': _ProjectMeta(
    displayName: 'Hyundai Bayon PoC',
    vehicle: 'Hyundai Bayon',
    vehicleType: 'Turbo Petrol Mild-Hybrid Crossover',
    description: 'Goodyear SightLine proof-of-concept on the Hyundai Bayon, which takes '
        'over the slot planned for the Kia Sonet. A B-segment crossover on the smallest '
        'wheel in the programme so far, which makes it the reference case for friction '
        'estimation and inflation pressure monitoring on a higher-profile tyre.',
    imagePath: 'assets/images/hyundai_bayon.jpg',
    imageHasBackdrop: true,
    imageCredit: 'Photo: Vauxford · CC BY-SA 4.0',
    status: ProjectStatus.upcoming,
    accentColor: Color(0xFFB794F6),
    glowColor: Color(0xFF8B5CF6),
    specs: ['1.0 T-GDi 48V', '7-Speed DCT', 'B-Segment Crossover'],
    details: [
      _CarDetail('OEM tyre size: to be confirmed', Icons.circle_outlined),
      _CarDetail('1.0L T-GDi Turbo Petrol, 48V mild hybrid', Icons.settings_suggest_rounded),
      _CarDetail('Output: 100 PS @ 172 Nm (to be confirmed)', Icons.speed_rounded),
      _CarDetail('Transmission: 7-Speed DCT / 6-Speed iMT', Icons.settings_input_component_rounded),
      _CarDetail('Specs are placeholders until the vehicle arrives', Icons.info_outline_rounded),
    ],
  ),
  'tata harrier ev poc': _ProjectMeta(
    displayName: 'Tata Harrier EV PoC',
    vehicle: 'Tata Harrier.ev QWD',
    vehicleType: 'Dual-Motor Battery Electric SUV',
    description: 'Goodyear SightLine validation on the Tata Harrier.ev in Quad Wheel Drive form. '
        'Dual-motor torque split makes this the first programme where friction estimation and '
        'tire health monitoring are exercised against independently driven axles, alongside '
        'aquaplaning onset detection across the wet handling and braking tracks.',
    imagePath: 'assets/images/tata_harrier_ev.webp',
    imageHasBackdrop: true,
    status: ProjectStatus.active,
    accentColor: Color(0xFF9BC53D),
    glowColor: Color(0xFF6FA320),
    specs: ['acti.ev+ Architecture', '75 kWh Battery', 'QWD · Dual Motor'],
    details: [
      _CarDetail('Approved OEM Size: 245/55 R19', Icons.circle_outlined),
      _CarDetail('acti.ev+ EV Architecture Platform', Icons.layers_rounded),
      _CarDetail('75 kWh Battery (120 kW DC Fast)', Icons.battery_charging_full_rounded),
      _CarDetail('Quad Wheel Drive · Dual Motor · 504 Nm', Icons.bolt_rounded),
      _CarDetail('MIDC Certified Range: 622 km', Icons.map_rounded),
    ],
  ),
  // Announced 8 Dec 2026. Every figure is a PLACEHOLDER until the vehicle
  // arrives. The Sierra.ev is expected on the same acti.ev+ platform as the
  // Harrier.ev, which is why it is the natural follow-on to that programme.
  //
  // Photo: "Tata Sierra (Yellow), Bengaluru (2026).jpg" by Gpkp, CC BY-SA 4.0,
  // Wikimedia Commons, scaled to 960 px. It shows the Sierra body, which the
  // EV shares; it was the only photo of the new Sierra on Commons (8 Dec
  // 2026). Swap in a Sierra.ev picture when there is one.
  // https://commons.wikimedia.org/wiki/File:Tata_Sierra_(Yellow),_Bengaluru_(2026).jpg
  'tata sierra ev poc': _ProjectMeta(
    displayName: 'Tata Sierra EV PoC',
    vehicle: 'Tata Sierra.ev QWD',
    vehicleType: 'Dual-Motor Battery Electric SUV',
    description: 'Goodyear SightLine validation on the Tata Sierra.ev. Expected on the same '
        'acti.ev+ architecture as the Harrier.ev, so friction estimation and tire health '
        'results can be read against the Harrier programme on a shorter, lighter body.',
    imagePath: 'assets/images/tata_sierra_ev.jpg',
    imageHasBackdrop: true,
    imageCredit: 'Photo: Gpkp · CC BY-SA 4.0',
    status: ProjectStatus.upcoming,
    accentColor: Color(0xFFF5A524),
    glowColor: Color(0xFFD97706),
    // QWD confirmed by the owner, 9 Dec 2026; battery still to come.
    specs: ['acti.ev+ Architecture', 'Battery TBC', 'QWD · Dual Motor'],
    details: [
      _CarDetail('OEM tyre size: to be confirmed', Icons.circle_outlined),
      _CarDetail('acti.ev+ EV architecture (as the Harrier.ev)', Icons.layers_rounded),
      _CarDetail('Battery size: to be confirmed', Icons.battery_charging_full_rounded),
      _CarDetail('QWD: dual motor, all-wheel drive', Icons.bolt_rounded),
      _CarDetail('Specs are placeholders until the vehicle arrives', Icons.info_outline_rounded),
    ],
  ),
};

// Goodyear SightLine tire intelligence features
const _tireFeatures = [
  _TireFeature('Friction Estimation', Icons.speed_rounded),
  _TireFeature('Aquaplaning Detection', Icons.water_rounded),
  _TireFeature('Tire Health Monitoring', Icons.monitor_heart_rounded),
  _TireFeature('Pressure & Load Sensing', Icons.compress_rounded),
  _TireFeature('Predictive Maintenance', Icons.build_circle_rounded),
];

class _TireFeature {
  final String name;
  final IconData icon;
  const _TireFeature(this.name, this.icon);
}

// ─── Data model ───────────────────────────────────────────────────────────────
class _ProjectCard {
  final String projectKey;
  final String displayName;
  final _ProjectMeta meta;
  double totalInclGst = 0;
  double subtotalExcl = 0;
  int sessions = 0;
  DateTime? lastActivity;

  _ProjectCard({
    required this.projectKey,
    required this.displayName,
    required this.meta,
  });

  /// The status to show: what has been recorded against this programme, or
  /// the value compiled into [meta] if nothing has.
  ///
  /// [meta.status] stays as the fallback rather than being deleted, so the
  /// screen reads correctly before the override table exists and keeps
  /// reading correctly if it is ever unavailable.
  ProjectStatus get status {
    switch (ProjectStatusService.instance.statusFor(projectKey)) {
      case ProgrammeStatus.active:
        return ProjectStatus.active;
      case ProgrammeStatus.paused:
        return ProjectStatus.paused;
      case ProgrammeStatus.upcoming:
        return ProjectStatus.upcoming;
      case ProgrammeStatus.completed:
        return ProjectStatus.completed;
    }
  }

  /// Active but no session for more than three weeks ([kIdleAfterDays]):
  /// the same rule the timeline uses, so the two always agree.
  bool get isIdle => isIdleProgramme(
      ProjectStatusService.instance.statusFor(projectKey), lastActivity, DateTime.now());

  /// Days since the last session, for the idle badge.
  int get idleDays =>
      lastActivity == null ? 0 : daysSince(lastActivity!, DateTime.now());

  String get statusNotes => ProjectStatusService.instance.notesFor(projectKey);
  DateTime? get completedOn =>
      ProjectStatusService.instance.completedOnFor(projectKey);
}

/// Records where a PoC stands, and why.
///
/// Reachable from the status badge on the card. Marking a demo finished was
/// previously a `const` edit in two files, a web build and a deploy, so in
/// practice a programme's status was whatever it had been when the bundle was
/// last cut.
///
/// Editable afterwards on purpose, including back to Active: a PoC that is
/// signed off and then reopened for a follow-up is ordinary, and a one-way
/// switch would have people avoid the control rather than correct it.
Future<void> _editStatus(BuildContext context, _ProjectCard p) async {
  var status = switch (p.status) {
    ProjectStatus.active => ProgrammeStatus.active,
    ProjectStatus.paused => ProgrammeStatus.paused,
    ProjectStatus.upcoming => ProgrammeStatus.upcoming,
    ProjectStatus.completed => ProgrammeStatus.completed,
  };
  final notes = TextEditingController(text: p.statusNotes);
  var completedOn = p.completedOn ?? DateTime.now();
  var saving = false;
  String? error;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      Widget option(ProgrammeStatus s, String label, String hint, Color c) {
        final on = status == s;
        return GestureDetector(
          onTap: saving ? null : () => setD(() => status = s),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: on ? c.withOpacity(0.12) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: on ? c.withOpacity(0.6) : const Color(0xFF1E293B)),
            ),
            child: Row(children: [
              Icon(on ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 16, color: on ? c : const Color(0xFF6B7490)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: on ? c : Colors.white)),
                      Text(hint,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 10, color: const Color(0xFF6B7490))),
                    ]),
              ),
            ]),
          ),
        );
      }

      return AlertDialog(
        scrollable: true,
        backgroundColor: const Color(0xFF0A1025),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(p.displayName,
            style: GoogleFonts.spaceGrotesk(
                color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 360,
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                option(ProgrammeStatus.active, 'Active',
                    'Testing is running', const Color(0xFF00F3FF)),
                option(ProgrammeStatus.paused, 'Paused',
                    'Stopped for now, coming back', const Color(0xFFFFB547)),
                option(ProgrammeStatus.upcoming, 'Upcoming',
                    'Agreed, not started', const Color(0xFF8A93AD)),
                option(ProgrammeStatus.completed, 'Completed',
                    'Demo done, nothing further planned',
                    const Color(0xFF22C55E)),
                if (status == ProgrammeStatus.completed) ...[
                  const SizedBox(height: 4),
                  GestureDetector(
                    onTap: saving
                        ? null
                        : () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: completedOn,
                              firstDate: DateTime(2026, 1, 1),
                              lastDate: DateTime.now()
                                  .add(const Duration(days: 1)),
                              helpText: 'Date the PoC finished',
                            );
                            if (picked != null) {
                              setD(() => completedOn = picked);
                            }
                          },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF1E293B)),
                      ),
                      child: Row(children: [
                        const Icon(Icons.event,
                            size: 15, color: Color(0xFF6B7490)),
                        const SizedBox(width: 10),
                        Text(
                            'Finished ${DateFormat('d MMM yyyy').format(completedOn)}',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 12, color: Colors.white70)),
                      ]),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: notes,
                  enabled: !saving,
                  maxLines: 4,
                  minLines: 2,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 12.5, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'What was demonstrated, what is outstanding...',
                    hintStyle: GoogleFonts.spaceGrotesk(
                        fontSize: 11.5, color: const Color(0xFF4A5470)),
                    filled: true,
                    fillColor: const Color(0xFF050811),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: Color(0xFF1E293B))),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: Color(0xFF1E293B))),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(error!,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 11, color: const Color(0xFFFF6B6B))),
                ],
                const SizedBox(height: 6),
                Text(
                    'Status and notes can be changed again at any time, '
                    'including back to Active.',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 9.5,
                        color: const Color(0xFF4A5470),
                        height: 1.4)),
              ]),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx),
            child: Text('Cancel',
                style:
                    GoogleFonts.spaceGrotesk(color: const Color(0xFF6B7490))),
          ),
          TextButton(
            onPressed: saving
                ? null
                : () async {
                    setD(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await ProjectStatusService.instance.set(
                        rawKey: p.projectKey,
                        status: status,
                        notes: notes.text,
                        completedOn: completedOn,
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                    } catch (e) {
                      // Named rather than swallowed: the usual cause is the
                      // project_status table not existing yet, and a silent
                      // failure here looks like the save worked.
                      setD(() {
                        saving = false;
                        error = 'Could not save: $e';
                      });
                    }
                  },
            child: Text(saving ? 'Saving...' : 'Save',
                style: GoogleFonts.spaceGrotesk(
                    color: const Color(0xFF00F3FF),
                    fontWeight: FontWeight.w700)),
          ),
        ],
      );
    }),
  );
  notes.dispose();
}

// ─── Screen ───────────────────────────────────────────────────────────────────
// Card geometry. Fixed rather than intrinsic: the rail lays every card out
// at one height, so a long description or an extra spec chip can no longer
// change how much of the page the projects take up.
//
// 8 Dec 2026: taller hero for the photo, and room for the spend trend row
// between the spec chips and the KPI row.
// 9 Dec 2026, the owner: "I feel size is big". 384 → 320 tall (photo
// 170 → 120), and four to a row from 1180px, so on their screen every
// running programme is in view at once instead of three and an arrow.
const double _kCardHeight = 320;
const double _kHeroHeight = 120;

/// Room above a card for its hover lift, inside the rail's clip.
const double _kLiftRoom = 6;

/// Idle (active, no session for three weeks): the amber the dashboard uses
/// for "needs a look".
const Color _kIdleColor = Color(0xFFFFB547);

/// Below this width the page is laid out for a phone (9 Dec 2026, the
/// owner: Projects is the home page of the Android app too). The page is at
/// least 680 px wide whenever the window is 900 px or more (the side rail
/// takes 220), so the desktop layout never takes these branches.
const double _kPhoneWidth = 600;

/// The page's colours by theme (lib/theme/admin_tone.dart). On the website
/// (dark) each is exactly the colour the page always used; in the Android
/// Admin app (light, the owner, 9 Dec 2026) each reads at 4.5:1 or better.
class _Tone {
  const _Tone(this.light);
  final bool light;

  /// The web's cyan as text, icons and edges; teal on light.
  Color get cyan => light ? LightTone.teal : const Color(0xFF00F3FF);

  /// Headings and figures.
  Color get ink => light ? LightTone.ink : Colors.white;

  /// Hairlines and faint fills, always at a low alpha: white on dark, the
  /// navy ink on light.
  Color get hair => light ? const Color(0xFF0A1025) : Colors.white;

  /// Second-line text.
  Color get slate => light ? LightTone.inkSoft : const Color(0xFF94A3B8);

  Color get red => light ? LightTone.red : const Color(0xFFFF6B6B);

  /// The dark fill behind the header and the badges on a card's picture;
  /// white on light.
  Color get deep => light ? LightTone.card : const Color(0xFF030712);

  /// A programme's or a status's own colour used as text: as it is on
  /// dark, darkened to 4.5:1 on light.
  Color text(Color c) => light ? readableOnLight(c) : c;
}

class ProjectSelectionScreen extends StatefulWidget {
  const ProjectSelectionScreen({super.key, this.reads});

  /// Where the page's rows come from: the database unless a test hands in
  /// its own.
  final ProjectsPageReads? reads;

  @override
  State<ProjectSelectionScreen> createState() => _ProjectSelectionScreenState();
}

class _ProjectSelectionScreenState extends State<ProjectSelectionScreen>
    with TickerProviderStateMixin {
  bool _isLoading = true;
  List<_ProjectCard> _projects = [];
  int? _hoveredIndex;

  _Tone get _tone => _Tone(context.isLight);

  /// Why the last load failed, or null if it did not. Kept separate from an
  /// empty project list: "nothing came back" and "the query never landed"
  /// look identical on screen otherwise, and only one of them is worth a
  /// retry button.
  String? _error;

  /// Reloads once a resumed session has a usable token again, so a tab woken
  /// after the token's hour repairs itself instead of sitting on the error.
  StreamSubscription<void>? _keepaliveSub;

  /// Retrying and the keepalive's own reload can land together, since the
  /// retry is what renewed the token in the first place. One load is enough.
  bool _loadInFlight = false;

  // Horizontal project rail. _railScroll mirrors the controller offset so
  // the arrows and dots rebuild as it moves. A notifier rather than
  // setState: a setState per scrolled pixel rebuilt the whole page, every
  // card included, just to move a dot.
  final ScrollController _railCtrl = ScrollController();
  final ValueNotifier<double> _railScroll = ValueNotifier(0);

  /// The sessions the cards were counted from, kept for the timeline, which
  /// is rebuilt when a status is edited.
  List<Map<String, dynamic>> _sessionRows = const [];

  /// Catalogue key -> card, in catalogue order.
  Map<String, _ProjectCard> _cardsByKey = const {};

  ProgrammeTimeline? _timeline;
  PoBudget? _poBudget;

  // Completed programmes are kept out of the main rail but not dropped:
  // they still carry the bulk of the spend and their own billing history.
  List<_ProjectCard> _completed = [];

  /// Every programme's spend by kind, before GST — what TOTAL SPEND opens.
  SpendBreakdown? _spend;
  bool _showCompleted = false;

  /// What the rail is currently laying out.
  List<_ProjectCard> get _rail => _showCompleted ? _completed : _projects;

  /// Every programme regardless of state, for the headline totals.
  List<_ProjectCard> get _allProjects => [..._projects, ..._completed];

  late AnimationController _fadeCtrl;
  late AnimationController _pulseCtrl;
  late Animation<double> _fadeAnim;
  late Animation<double> _pulseAnim;

  final _usdFmt = NumberFormat.currency(locale: 'en_US', symbol: '\$', decimalDigits: 0);
  final _inrCompact = NumberFormat.compactCurrency(locale: 'en_IN', symbol: '₹', decimalDigits: 1);

  String _fmtUsd(double inrWithGst) {
    if (inrWithGst == 0) return '\$0';
    return _usdFmt.format(inrWithGst / 83.0);
  }

  @override
  void initState() {
    super.initState();
    _fadeCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat(reverse: true);
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);
    _pulseAnim = CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut);
    _railCtrl.addListener(() {
      if (!mounted || !_railCtrl.hasClients) return;
      _railScroll.value = _railCtrl.position.pixels;
    });
    _keepaliveSub = SessionKeepalive.instance.onSessionRefreshed.listen((_) {
      if (mounted) _loadProjects();
    });
    // The recorded statuses decide which tab a card sits under, so the rail
    // has to rebuild when one is edited rather than waiting for a reload.
    ProjectStatusService.instance.addListener(_onStatusChanged);
    ProjectStatusService.instance.load();
    _loadProjects();
  }

  @override
  void dispose() {
    ProjectStatusService.instance.removeListener(_onStatusChanged);
    _keepaliveSub?.cancel();
    _railCtrl.dispose();
    _railScroll.dispose();
    _fadeCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  /// Re-partitions the rail after a status is edited. Cheap: the cards are
  /// already loaded and only their grouping changes. The timeline is rebuilt
  /// with it, since a status decides where a programme's bar ends.
  void _onStatusChanged() {
    if (!mounted) return;
    setState(() {
      final (live, done) = _partition(_cardsByKey.values.toList());
      _projects = live;
      _completed = done;
      _timeline = _buildTimeline();
    });
  }

  /// The rail's order: running programmes first, then active ones that have
  /// gone idle (no session for three weeks — [kIdleAfterDays]), then paused,
  /// then upcoming. Completed programmes go to their own tab.
  ///
  /// Partitioning rather than sorting keeps catalogue order inside each
  /// group — List.sort is not stable, so a comparator on status alone could
  /// shuffle two active programmes past each other between loads.
  ///
  /// Paused sits after the running programmes rather than with the finished
  /// ones: the work is coming back and the kit is still committed to it.
  /// Idle goes behind running (the owner, 9 Dec 2026) but ahead of paused:
  /// nobody has decided to stop it, so it may simply be owed an entry.
  (List<_ProjectCard>, List<_ProjectCard>) _partition(List<_ProjectCard> ordered) {
    List<_ProjectCard> where(bool Function(_ProjectCard) test) =>
        ordered.where(test).toList();
    final live = [
      ...where((p) => p.status == ProjectStatus.active && !p.isIdle),
      ...where((p) => p.status == ProjectStatus.active && p.isIdle),
      ...where((p) => p.status == ProjectStatus.paused),
      ...where((p) => p.status == ProjectStatus.upcoming),
    ];
    return (live, where((p) => p.status == ProjectStatus.completed));
  }

  /// Every programme on the card rail, on one time axis. Built from the same
  /// sessions the cards counted, so the two agree.
  ProgrammeTimeline? _buildTimeline() {
    if (_cardsByKey.isEmpty) return null;
    final status = ProjectStatusService.instance;
    return ProgrammeTimeline.build(
      programmes: [
        for (final e in _cardsByKey.entries)
          TimelineProgramme(
            key: e.key,
            name: e.value.displayName,
            status: status.statusFor(e.key),
            completedOn: status.completedOnFor(e.key),
          ),
      ],
      sessions: _sessionRows,
      now: DateTime.now(),
      // Three months past today: room for the "last session" labels and the
      // upcoming programmes' slots to the right of the today line.
      monthsAhead: 3,
    );
  }

  Future<void> _loadProjects() async {
    if (_loadInFlight) return;
    _loadInFlight = true;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final reads = widget.reads ?? const ProjectsPageReads();

      // Every read the page needs starts at once (8 Dec 2026). One after
      // another they were the wait: the sessions, then their services, then
      // the registry, then the whole spend breakdown, each waiting for the
      // last. The spend breakdown waits only for the registry, because it
      // lists the programmes the registry adds. Spend and the PO budget may
      // fail on their own without taking the page down; the sessions read is
      // the one the page cannot do without, so its failure still lands in
      // the catch below.
      final registryF = reads.registry();
      final spendF = registryF
          .then((_) => reads.spend())
          .then<SpendBreakdown?>((s) => s)
          .catchError((Object _) => null);
      final poInputsF = reads.poInputs();
      final sessionsRaw = await reads.sessions();
      await registryF;
      final spend = await spendF;

      // Session services are only the fallback for when the spend breakdown
      // failed: when it loads, every card's money is read from it instead.
      final Map<String, double> svcCostMap = {};
      if (spend == null) {
        final sessionIds =
            sessionsRaw.map((s) => s['id'] as String).toList();
        if (sessionIds.isNotEmpty) {
          final svcsRaw = await reads.services(sessionIds);
          for (final s in svcsRaw) {
            final sid = s['session_id'] as String;
            final cost = (s['total_cost'] as num?)?.toDouble() ?? 0.0;
            svcCostMap[sid] = (svcCostMap[sid] ?? 0) + cost;
          }
        }
      }

      // The compiled programmes first, then any added from the app
      // (public.projects) — each with a card built from its saved details.
      final Map<String, _ProjectCard> cardMap = {};
      for (final entry in _knownProjects.entries) {
        cardMap[entry.key] = _ProjectCard(
          projectKey: entry.value.displayName,
          displayName: entry.value.displayName,
          meta: entry.value,
        );
      }
      var added = 0;
      for (final p in ProjectRegistry.instance.profiles.values) {
        if (cardMap.containsKey(p.key)) continue;
        final meta = _metaForAdded(p, added++);
        cardMap[p.key] = _ProjectCard(
          projectKey: p.displayName,
          displayName: p.displayName,
          meta: meta,
        );
      }

      // ── Canonical totals, corrected 15 Sep 2026 ──────────────────────────
      // Track+Acc (excl) = Rs 14,87,719 | Workshop (excl) = Rs 2,45,000
      // Subtotal excl = Rs 17,32,719
      //
      // The tax-inclusive twin, Rs 20,44,608.42, is RETIRED as of 2 Nov 2026,
      // not recomputed. NATRAX bill this SEZ unit under Bond / LUT without
      // payment of IGST, so there is no inclusive figure to show any more:
      // the card now carries the ex-GST subtotal in both places. The old
      // number is left written here because it appears on reports issued
      // before that date and somebody will come looking for it.
      //
      // WAS Rs 17,23,719 / Rs 20,33,988.42. Rs 9,000 light, and the gap is
      // one specific session: 18-May-2026, T16, 24 min, 1 billable hour at
      // 9,000. The original Excel import dropped that row, so every figure
      // derived from the import inherited the hole -- including the old
      // hardcoded May total of Rs 3,77,739, which is exactly Rs 3,86,739
      // minus the same 9,000.
      //
      // T16 is NOT an estimate. It is on INV/26-27/388, inside the
      // Rs 1,73,500 of May track lines, so the invoice-backed figure has to
      // include it. 20260915020000_fix_excel_import.sql restored the session.
      //
      // The arithmetic closes exactly against what the Analyser now computes:
      //   track from sessions   1,33,000 + 9,66,000 + 1,73,500 = 12,72,500
      //   accessories           BillingBaseline.accessoriesTotal = 2,15,219
      //                                            Track + Acc  = 14,87,719
      // and 14,78,719 - 2,15,219 = 12,63,500, the track total WITHOUT T16.
      //
      // Changed with Dhrupad's explicit agreement. Pinned figures do not move
      // on their own; this one moved because the invoice says so.
      const double mahindraEvSubtotalExcl = 1732719.0;

      // For non-EV projects, still compute from Supabase (future PoCs)
      for (final s in sessionsRaw) {
        final rawName = (s['project_name'] as String?)?.trim() ?? '';
        final projName = (rawName.isEmpty || rawName.toLowerCase() == 'general')
            ? 'Mahindra EV PoC'
            : rawName;
        final key = projName.toLowerCase();
        if (!cardMap.containsKey(key)) continue;
        // Skip Mahindra EV PoC — we use hardcoded Excel total below
        if (key == 'mahindra ev poc') {
          // Still count sessions and track last activity date
          cardMap[key]!.sessions += 1;
          final startDt = DateTime.tryParse(s['started_at'] as String? ?? '');
          if (startDt != null) {
            if (cardMap[key]!.lastActivity == null ||
                startDt.isAfter(cardMap[key]!.lastActivity!)) {
              cardMap[key]!.lastActivity = startDt;
            }
          }
          continue;
        }

        final sid = s['id'] as String;
        final track = (s['total_cost'] as num?)?.toDouble() ?? 0.0;
        final svc = svcCostMap[sid] ?? 0.0;
        final excl = track + svc;
        cardMap[key]!.subtotalExcl += excl;
        // Nil-rated like everything not yet invoiced (SEZ, 2 Nov 2026); this
        // fallback still grossed it up by 18% until 8 Dec 2026.
        cardMap[key]!.totalInclGst += excl * (1 + BillingBaseline.currentGstRate);
        cardMap[key]!.sessions += 1;
        final startDt = DateTime.tryParse(s['started_at'] as String? ?? '');
        if (startDt != null) {
          if (cardMap[key]!.lastActivity == null ||
              startDt.isAfter(cardMap[key]!.lastActivity!)) {
            cardMap[key]!.lastActivity = startDt;
          }
        }
      }

      // Set Mahindra EV PoC to exact Excel grand total
      final evCard = cardMap['mahindra ev poc'];
      if (evCard != null) {
        evCard.subtotalExcl = mahindraEvSubtotalExcl;
        // Nil-rated, so the "total" is the subtotal. Same number twice is the
        // honest answer here, not a copy-paste slip.
        evCard.totalInclGst = mahindraEvSubtotalExcl;
      }

      // The full spend, on one basis (13 Nov 2026). The figures above grossed
      // the live programmes up by 18% while Mahindra EV stood before GST, and
      // left the muster out. SpendBreakdown adds workshop, manpower and dead
      // weight, nothing grossed up — NATRAX bill this SEZ unit without GST —
      // and keeps Mahindra EV pinned to its invoices. When it loads, every
      // card and the headline read from it; if it fails, the old figures
      // stand rather than the screen going blank.
      if (spend != null) {
        for (final card in cardMap.values) {
          final row = spend.rowFor(card.displayName);
          if (row == null) continue;
          card.subtotalExcl = row.total;
          // Named "incl GST" from before the SEZ ruling; it is now the same
          // before-GST figure, because there is no GST on it to include.
          card.totalInclGst = row.total;
        }
      }

      // The PO budget needs NATRAX's spend by month, so without the spend
      // breakdown it is not shown at all: a budget with no logged work in it
      // would overstate what is free.
      final poInputs = await poInputsF;
      final budget = spend == null || poInputs == null
          ? null
          : PoBudgetLoader.build(poInputs, spend);

      // Maintain fixed order — cardMap was filled from _knownProjects in
      // order, so reading its values back keeps that order without naming
      // each project again here.
      final (live, done) = _partition(cardMap.values.toList());

      if (mounted) {
        setState(() {
          _projects = live;
          _completed = done;
          _spend = spend;
          _poBudget = budget;
          _cardsByKey = cardMap;
          _sessionRows = sessionsRaw;
          _timeline = _buildTimeline();
          _isLoading = false;
        });
        _fadeCtrl.forward();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = _describeFailure(e);
      });
      // Forward on the failure path too. The content sits inside a
      // FadeTransition driven by this controller, so leaving it at 0 renders
      // the whole page - error message included - completely invisible.
      _fadeCtrl.forward();
    } finally {
      _loadInFlight = false;
    }
  }

  /// A short, actionable reason for a failed load. An expired token is worth
  /// naming outright: it is the one cause the user can clear themselves, and
  /// it is what a tab left open past the token's hour always hits.
  static String _describeFailure(Object e) {
    const expired =
        'Your session expired while this tab was idle. Retry to sign back in.';
    if (e is AuthException) return expired;
    if (e is PostgrestException) {
      final message = e.message.toLowerCase();
      if (e.code == 'PGRST301' ||
          e.code == '401' ||
          message.contains('jwt') ||
          message.contains('expired')) {
        return expired;
      }
      return e.message;
    }
    return 'Could not reach the database. Check your connection and retry.';
  }

  /// Renew the token before querying again - a plain reload would just take
  /// the same 401 a second time.
  Future<void> _retry() async {
    await SessionKeepalive.instance.refreshIfStale();
    if (mounted) await _loadProjects();
  }

  void _selectProject(_ProjectCard p) {
    ProjectManager.instance.setProject(p.displayName);
    context.push('/monthly-invoices-screen', extra: p.displayName);
  }

  // ─── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final light = context.isLight;
    return Scaffold(
      backgroundColor: light ? LightTone.page : const Color(0xFF030712),
      body: Stack(
        children: [
          // Animated starfield / deep space background
          // Painted once, on its own layer: nothing in front of it repaints it.
          // The light app has a plain page.
          if (!light)
            const Positioned.fill(
                child: RepaintBoundary(child: _DeepSpaceBackground())),
          // Content
          SafeArea(
            child: _isLoading
                ? _buildLoader()
                : FadeTransition(
                    opacity: _fadeAnim,
                    child: _error != null ? _buildError() : _buildContent(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoader() {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          width: 56, height: 56,
          child: CircularProgressIndicator(color: _tone.cyan, strokeWidth: 1.5),
        ),
        const SizedBox(height: 20),
        Text('INITIALISING R&D SUITE…',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 11, color: _tone.slate, letterSpacing: 2)),
      ]),
    );
  }

  Widget _buildError() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTopBar(),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 56, height: 56,
                    decoration: BoxDecoration(
                      color: _tone.red.withOpacity(0.08),
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: _tone.red.withOpacity(0.3)),
                    ),
                    child: Icon(Icons.cloud_off_rounded,
                        color: _tone.red, size: 24),
                  ),
                  const SizedBox(height: 20),
                  Text('COULD NOT LOAD PROGRAMMES',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 11, fontWeight: FontWeight.w700,
                          color: _tone.red, letterSpacing: 2)),
                  const SizedBox(height: 12),
                  Text(_error!,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 13, height: 1.5,
                          color: _tone.slate)),
                  const SizedBox(height: 24),
                  GestureDetector(
                    onTap: _retry,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 14),
                        decoration: BoxDecoration(
                          color: _tone.cyan.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: _tone.cyan.withOpacity(0.3)),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.refresh_rounded,
                              color: _tone.cyan, size: 18),
                          const SizedBox(width: 10),
                          Text('RETRY',
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 12, fontWeight: FontWeight.w700,
                                  color: _tone.cyan,
                                  letterSpacing: 2)),
                        ]),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContent() {
    return LayoutBuilder(builder: (ctx, page) {
      final body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Headline and live stats, side by side where there is room.
          // Each section rises into place a beat after the one above
          // (9 Dec 2026); the cards follow one by one inside the rail.
          EntranceReveal(child: _buildHeroHeadline()),
          const SizedBox(height: 18),
          // Running vs completed - two views of the same rail.
          _buildRailTabs(),
          const SizedBox(height: 12),
          // Every programme on one rail.
          LayoutBuilder(
              builder: (ctx, c) => _buildProjectCarousel(c.maxWidth)),
          const SizedBox(height: 18),
          // When things ran, and how much PO money is left to run on.
          EntranceReveal(
              delay: const Duration(milliseconds: 460),
              child: _buildInsights()),
          const SizedBox(height: 20),
          _buildAllProjectsButton(),
        ],
      );
      if (page.maxWidth >= _kPhoneWidth) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTopBar(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(28, 16, 28, 28),
                child: body,
              ),
            ),
          ],
        );
      }
      // A phone: the header scrolls away with the page instead of holding
      // a slice of a small screen, and 16 px a side leaves the cards room.
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTopBar(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: body,
            ),
          ],
        ),
      );
    });
  }

  Widget _buildTopBar() {
    return LayoutBuilder(builder: (ctx, c) {
      if (c.maxWidth < _kPhoneWidth) return _buildPhoneTopBar();
      return ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            padding: const EdgeInsets.fromLTRB(28, 20, 28, 16),
            decoration: BoxDecoration(
              color: _tone.deep.withOpacity(0.6),
              border: Border(bottom: BorderSide(color: _tone.hair.withOpacity(0.06))),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Brand
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('NATRAX TRACK LOG',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 10, fontWeight: FontWeight.w700,
                          color: _tone.cyan, letterSpacing: 3)),
                  const SizedBox(height: 3),
                  Text('Vehicle Validation Team',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 20, fontWeight: FontWeight.w800, color: _tone.ink)),
                ]),

                const Spacer(),

                // Status badge
                _liveBadge(),

                Container(margin: const EdgeInsets.symmetric(horizontal: 20), width: 1, height: 36,
                  color: _tone.hair.withOpacity(0.1)),

                // Goodyear SightLine logo
                _poweredBy(),
              ],
            ),
          ),
        ),
      );
    });
  }

  /// The header on a phone: the brand on its own line at full size, then the
  /// live count and "POWERED BY" Goodyear SightLine, right-aligned as on the
  /// web (the owner, 9 Dec 2026: "I should be able to see goodyear
  /// sightline"). The logo is 7:1, so beside the brand on a 360 px phone it
  /// squeezed both. No blur: on a phone the header scrolls with the page,
  /// over a background that does not move, where a blur shows nothing.
  Widget _buildPhoneTopBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        // White on light, with a hairline under it.
        color: _tone.light ? LightTone.card : const Color(0xFF030712).withValues(alpha: 0.6),
        border: Border(bottom: BorderSide(
            color: _tone.light ? LightTone.line : Colors.white.withValues(alpha: 0.06))),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('NATRAX TRACK LOG',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 10, fontWeight: FontWeight.w700,
                color: _tone.cyan, letterSpacing: 2.5)),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text('Vehicle Validation Team',
              maxLines: 1,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 20, fontWeight: FontWeight.w800, color: _tone.ink)),
        ),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          _liveBadge(),
          const SizedBox(width: 12),
          // Whatever room is left; at 360 px that is the logo's full 156 px.
          // Narrower still, the logo shrinks rather than runs off the edge.
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: _poweredBy(logoHeight: 22),
            ),
          ),
        ]),
      ]),
    );
  }

  /// "LIVE · 4 Projects", with its breathing dot.
  Widget _liveBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: _tone.cyan.withOpacity(0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _tone.cyan.withOpacity(0.3)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AnimatedBuilder(
          animation: _pulseAnim,
          builder: (_, __) => Container(
            width: 6, height: 6,
            decoration: BoxDecoration(
              color: _tone.cyan,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(
                color: _tone.cyan.withOpacity(0.4 + _pulseAnim.value * 0.4),
                blurRadius: 6,
              )],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text('LIVE · ${_projects.length} Projects',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 11, fontWeight: FontWeight.w700,
                color: _tone.cyan)),
      ]),
    );
  }

  /// The Goodyear SightLine logo, under "POWERED BY". Never removed. On
  /// light, the black logo as it is; on the dark web, the same logo turned
  /// white.
  Widget _poweredBy({double logoHeight = 28}) {
    if (_tone.light) {
      return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        Text('POWERED BY',
            style: GoogleFonts.spaceGrotesk(fontSize: 8, color: LightTone.faint, letterSpacing: 2)),
        const SizedBox(height: 6),
        Image.asset(LightTone.logo,
            height: logoHeight,
            fit: BoxFit.contain,
            semanticLabel: 'Goodyear SightLine logo'),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
      Text('POWERED BY',
          style: GoogleFonts.spaceGrotesk(fontSize: 8, color: const Color(0xFF94A3B8), letterSpacing: 2)),
      const SizedBox(height: 6),
      ColorFiltered(
        colorFilter: const ColorFilter.matrix(<double>[
          -1, 0, 0, 0, 255,
           0,-1, 0, 0, 255,
           0, 0,-1, 0, 255,
           0, 0, 0, 1,   0,
        ]),
        child: Image.asset('assets/images/goodyear_sightline_logo.png', height: logoHeight, fit: BoxFit.contain),
      ),
    ]);
  }

  Widget _buildHeroHeadline() {
    // Compute totals across all loaded projects
    final all = _allProjects;
    final totalSessions = all.fold(0, (s, p) => s + p.sessions);
    // The breakdown's own total when it loaded: it also carries manpower
    // worked before the muster, which belongs to no programme card.
    final totalSpendInclGst =
        _spend?.total ?? all.fold<double>(0.0, (s, p) => s + p.totalInclGst);
    final activeCount =
        all.where((p) => p.status == ProjectStatus.active).length;
    final upcomingCount =
        all.where((p) => p.status == ProjectStatus.upcoming).length;
    // Active but not run for three weeks: still counted as active, and said.
    final idleCount = all.where((p) => p.isIdle).length;
    final activeHint = [
      if (idleCount > 0) '$idleCount idle',
      if (upcomingCount > 0) '$upcomingCount upcoming',
    ].join(' · ');

    // Last COMPLETE month across every programme, against the month before:
    // the current month is only part-way through and would always read low.
    final now = DateTime.now();
    final lastMonth = addMonths(monthKeyOf(now), -1);
    final priorMonth = addMonths(lastMonth, -1);
    final byMonth = _spend?.byMonth ?? const <String, double>{};
    final lastSpend = byMonth[lastMonth] ?? 0;
    final priorSpend = byMonth[priorMonth] ?? 0;
    final monthChange =
        priorSpend == 0 ? null : (lastSpend - priorSpend) / priorSpend;
    final budget = _poBudget;
    final forecast = _poForecast;

    // [headline] is the "Select your Project" size: 30, or 24 on a phone,
    // where 30 takes two lines.
    Widget titleOf(double headline) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          // Live: the same pulse as a running programme's badge.
          PulseDot(color: _tone.cyan, size: 6, box: 14),
          const SizedBox(width: 6),
          Text('ACTIVE PROJECTS',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10, fontWeight: FontWeight.w700,
                  color: _tone.cyan, letterSpacing: 3)),
        ]),
        const SizedBox(height: 8),
        // One line rather than two — the headline used to eat 78px of the
        // height the cards need.
        RichText(
          text: TextSpan(children: [
            TextSpan(
              text: 'Select your ',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: headline, fontWeight: FontWeight.w800,
                  color: _tone.ink, height: 1.1),
            ),
            TextSpan(
              text: 'Project',
              style: GoogleFonts.spaceGrotesk(
                fontSize: headline, fontWeight: FontWeight.w800, height: 1.1,
                // On light, teal to a deep blue, both 4.5:1 on the page.
                foreground: Paint()..shader = (_tone.light
                    ? const LinearGradient(colors: [LightTone.teal, LightTone.blue])
                    : const LinearGradient(
                  colors: [Color(0xFF00F3FF), Color(0xFF4A9EFF)],
                )).createShader(const Rect.fromLTWH(0, 0, 220, 38)),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 6),
        Text(
          'Goodyear SightLine PoC validation · NATRAX Proving Ground, Indore',
          style: GoogleFonts.spaceGrotesk(
              fontSize: 12, color: _tone.slate),
        ),
      ],
    );

    // The tiles, in order. [phone] only changes their type size.
    List<Widget> tilesOf(bool phone) => [
          _statItem(
            label: 'ACTIVE PoCs',
            value: '$activeCount / ${all.length}',
            color: _tone.cyan,
            icon: Icons.science_rounded,
            hint: activeHint.isEmpty ? null : activeHint,
            phone: phone,
          ),
          _statItem(
            label: 'TOTAL SESSIONS',
            value: '$totalSessions',
            countTo: totalSessions.toDouble(),
            countFormat: (v) => v.round().toString(),
            color: const Color(0xFF4A9EFF),
            icon: Icons.directions_car_rounded,
            phone: phone,
          ),
          _statItem(
            label: 'TOTAL SPEND',
            value: _inrCompact.format(totalSpendInclGst),
            countTo: totalSpendInclGst,
            countFormat: _inrCompact.format,
            color: const Color(0xFFE8002D),
            icon: Icons.currency_rupee_rounded,
            hint: _spend == null ? null : 'before GST · details ›',
            onTap: _spend == null
                ? null
                : () => SpendDetailDialog.show(context, _spend!),
            phone: phone,
          ),
          if (_spend != null)
            _statItem(
              label: '${monthName(lastMonth).toUpperCase()} SPEND',
              value: inrShort(lastSpend),
              countTo: lastSpend,
              countFormat: inrShort,
              color: const Color(0xFFB794F6),
              icon: Icons.show_chart_rounded,
              hint: monthChange == null
                  ? 'none in ${monthName(priorMonth)}'
                  : '${monthChange >= 0 ? '▲' : '▼'} '
                      '${(monthChange.abs() * 100).round()}% vs ${monthName(priorMonth)}',
              phone: phone,
            ),
          if (budget != null)
            _statItem(
              label: budget.isShort ? 'PO SHORT BY' : 'PO FREE TO BOOK',
              value: inrShort(budget.free.abs()),
              countTo: budget.free.abs(),
              countFormat: inrShort,
              color: budget.isShort
                  ? const Color(0xFFFF6B6B)
                  : const Color(0xFFF59E0B),
              icon: Icons.account_balance_wallet_outlined,
              // "may": the shortfall counts workshop at its worst case. Once
              // a next PO is forecast, the tile says it: that is the action.
              hint: budget.isShort
                  ? 'new PO may be needed ›'
                  : forecast != null && forecast.isNeeded && forecast.raiseBy != null
                      ? 'next PO ${inrShort(forecast.ask)} by ${DateFormat("MMM ''yy").format(forecast.raiseBy!)} ›'
                      : budget.runsOutAround == null
                          ? 'PO Tracker ›'
                          : 'lasts to ~${DateFormat("MMM ''yy").format(budget.runsOutAround!)} ›',
              onTap: () => context.go(AppRoutes.poTracker),
              phone: phone,
            ),
        ];

    // One row of tiles with a rule between each, as it always was.
    Widget tileRow(List<Widget> tiles,
            {CrossAxisAlignment align = CrossAxisAlignment.center}) =>
        Row(crossAxisAlignment: align, children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) _statDivider(),
            tiles[i],
          ],
        ]);

    // A phone: two tiles to a row, a line between rows; an odd last tile
    // has the row to itself (the PO tile, whose hint is the longest). Tops
    // line up, as one hint may take two lines and the other none.
    Widget tileGrid(List<Widget> tiles) => Column(children: [
          for (var i = 0; i < tiles.length; i += 2) ...[
            if (i > 0)
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(vertical: 10),
                color: _tone.hair.withValues(alpha: 0.06),
              ),
            tileRow(tiles.sublist(i, math.min(i + 2, tiles.length)),
                align: CrossAxisAlignment.start),
          ],
        ]);

    Widget statsOf(bool phone) => Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: glassPanel(
          edge: _tone.cyan.withOpacity(0.18), light: _tone.light),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        phone ? tileGrid(tilesOf(true)) : tileRow(tilesOf(false)),
        const SizedBox(height: 12),
        Container(height: 1, color: _tone.hair.withOpacity(0.06)),
        const SizedBox(height: 10),
        // Feature pills on a single scrollable line. They used to wrap onto
        // two or three rows and push the cards below the fold.
        SizedBox(
          height: 24,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _tireFeatures.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final f = _tireFeatures[i];
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: _tone.cyan.withOpacity(0.07),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: _tone.cyan.withOpacity(0.18)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(f.icon, color: _tone.cyan, size: 11),
                  const SizedBox(width: 5),
                  Text(f.name,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 10, fontWeight: FontWeight.w600,
                          // Full strength on light: 90% teal on its tint
                          // would fall under 4.5:1.
                          color: _tone.light
                              ? LightTone.teal
                              : const Color(0xFF00F3FF).withOpacity(0.9))),
                ]),
              );
            },
          ),
        ),
      ]),
    );

    return LayoutBuilder(builder: (ctx, c) {
      final phone = c.maxWidth < _kPhoneWidth;
      // Six tiles since 8 Dec 2026: below ~1200 the title and the tiles stop
      // fitting beside each other legibly, so the title goes on top.
      if (c.maxWidth < 1200) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          titleOf(phone ? 24 : 30),
          SizedBox(height: phone ? 14 : 16),
          statsOf(phone),
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(width: 330, child: titleOf(30)),
        const SizedBox(width: 28),
        Expanded(child: statsOf(false)),
      ]);
    });
  }

  Widget _statItem({
    required String label,
    required String value,
    required Color color,
    required IconData icon,
    String? hint,
    VoidCallback? onTap,
    // A figure to count up to on load, with the formatter that gives
    // [value]; the last frame is [value] exactly.
    double? countTo,
    String Function(double)? countFormat,
    // A phone: a size up throughout, and the hint may take two lines, as
    // there are two tiles to a row rather than five.
    bool phone = false,
  }) {
    final ink = PanelInk.of(context);
    final valueStyle = GoogleFonts.spaceGrotesk(
        fontSize: phone ? 20 : 18, fontWeight: FontWeight.w800, color: _tone.ink, height: 1.1);
    // The colour is on the icon only; the words stay in the text inks so a
    // tile reads the same whoever is looking (and in a screenshot).
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: _tone.text(color), size: phone ? 13 : 12),
        const SizedBox(width: 5),
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: phone ? 9.5 : 8.5, fontWeight: FontWeight.w700,
                  color: ink.secondary, letterSpacing: phone ? 1 : 1.2)),
        ),
      ]),
      const SizedBox(height: 5),
      if (countTo != null && countFormat != null)
        CountUp(
            value: countTo,
            format: countFormat,
            style: valueStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis)
      else
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: valueStyle),
      if (hint != null)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(hint,
              maxLines: phone ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: phone ? 10.5 : 9.5, fontWeight: FontWeight.w600,
                  color: onTap == null ? ink.muted : ink.secondary)),
        ),
    ]);
    return Expanded(
      child: onTap == null
          ? body
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(onTap: onTap, child: body),
            ),
    );
  }

  Widget _statDivider() => Container(
        width: 1, height: 36, color: _tone.hair.withOpacity(0.08),
        margin: const EdgeInsets.symmetric(horizontal: 12),
      );

  /// Every programme on a single horizontal rail.
  ///
  /// This replaced a wrapping grid. The grid was correct — it flowed into as
  /// many columns as fit and wrapped — but each card was ~590px tall, so the
  /// moment a fourth programme pushed onto a second row nothing below the
  /// first row was visible without scrolling, and on a laptop even the first
  /// row was clipped. The rail keeps every programme on one line: as many as
  /// fit are shown at once, and any beyond that are one arrow, or one swipe,
  /// away. The card itself is now a fixed [_kCardHeight] summary, with the
  /// description and spec sheet revealed on hover instead of always printed.
  Widget _buildProjectCarousel(double totalWidth) {
    if (_rail.isEmpty) return const SizedBox.shrink();

    const gap = 20.0;
    // Smaller cards (9 Dec 2026), so more of them to a row: about 290px
    // each is the narrowest the trend caption and the three numbers fit.
    final perView = totalWidth >= 1180
        ? 4
        : totalWidth >= 900
            ? 3
            : totalWidth >= 620
                ? 2
                : 1;
    // Never stretch fewer cards than fit across the full width, or two
    // programmes on a wide monitor would each take half the screen.
    final shown = math.min(perView, _rail.length);
    final cardWidth = (totalWidth - gap * (shown - 1)) / shown;
    final extent = cardWidth + gap;
    final overflows = _rail.length > shown;
    final steps = overflows ? _rail.length - shown : 0;
    // A phone: one card at a time, swiped, settling on a whole card. The
    // arrows are left off: at this width they sit over the card's own
    // words. The dots below still show where you are, and still move it.
    final phone = totalWidth < _kPhoneWidth;
    bool atStart(double at) => at <= 1;
    bool atEnd(double at) => steps == 0 || at >= extent * steps - 1;

    // Only the arrows and dots follow the scroll position; the cards do not
    // rebuild while the rail moves.
    Widget onScroll(Widget Function(double at) build) =>
        ValueListenableBuilder<double>(
          valueListenable: _railScroll,
          builder: (_, at, __) => build(at),
        );

    return Column(children: [
      SizedBox(
        height: _kCardHeight + _kLiftRoom,
        child: Stack(clipBehavior: Clip.none, children: [
          ListView.separated(
            controller: _railCtrl,
            scrollDirection: Axis.horizontal,
            // Room above each card, so lifting on hover is not clipped.
            padding: const EdgeInsets.only(top: _kLiftRoom),
            physics: !overflows
                ? const NeverScrollableScrollPhysics()
                : phone
                    ? _CardSnapPhysics(
                        extent: extent, parent: const BouncingScrollPhysics())
                    : const BouncingScrollPhysics(),
            itemCount: _rail.length,
            separatorBuilder: (_, __) => const SizedBox(width: gap),
            itemBuilder: (ctx, i) => SizedBox(
              width: cardWidth,
              // One after another, left to right; keyed by tab so switching
              // to COMPLETED and back plays it again.
              child: EntranceReveal(
                key: ValueKey('${_showCompleted}_${_rail[i].projectKey}'),
                delay: Duration(milliseconds: 140 + 80 * i),
                child: _buildProjectCard(_rail[i], i),
              ),
            ),
          ),
          if (overflows && !phone) ...[
            Positioned(
              left: -6, top: 0, bottom: 0,
              child: Center(
                child: onScroll((at) => _railArrow(
                      Icons.chevron_left_rounded,
                      enabled: !atStart(at),
                      onTap: () => _nudgeRail(-extent),
                    )),
              ),
            ),
            Positioned(
              right: -6, top: 0, bottom: 0,
              child: Center(
                child: onScroll((at) => _railArrow(
                      Icons.chevron_right_rounded,
                      enabled: !atEnd(at),
                      onTap: () => _nudgeRail(extent),
                    )),
              ),
            ),
          ],
        ]),
      ),
      if (overflows) ...[
        const SizedBox(height: 16),
        onScroll((at) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(steps + 1, (i) {
            final active = (at / extent).round() == i;
            return GestureDetector(
              onTap: () => _scrollRailTo(extent * i),
              // A phone: the dot's tap area reaches past the 7 px dot.
              behavior: phone ? HitTestBehavior.opaque : null,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  margin: phone
                      ? const EdgeInsets.symmetric(horizontal: 6, vertical: 10)
                      : const EdgeInsets.symmetric(horizontal: 4),
                  width: active ? 22 : 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: active
                        ? _tone.cyan
                        : _tone.light
                            ? LightTone.lineStrong.withAlpha(110)
                            : Colors.white.withOpacity(0.22),
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: active && !_tone.light
                        ? [
                            BoxShadow(
                                color: const Color(0xFF00F3FF).withOpacity(0.5),
                                blurRadius: 8)
                          ]
                        : null,
                  ),
                ),
              ),
            );
          }),
        )),
      ],
    ]);
  }

  /// Running programmes and finished ones answer different questions, so the
  /// rail shows one set at a time. The default view is only what is live;
  /// completed programmes keep their billing history one click away.
  Widget _buildRailTabs() {
    Widget running() => _railTab(
          label: 'RUNNING',
          count: _projects.length,
          selected: !_showCompleted,
          color: _tone.cyan,
          onTap: () => _switchRail(false),
        );
    Widget completed() => _railTab(
          label: 'COMPLETED',
          count: _completed.length,
          selected: _showCompleted,
          color: _tone.light ? LightTone.green : const Color(0xFF22C55E),
          onTap: () => _switchRail(true),
        );
    return LayoutBuilder(builder: (ctx, c) {
      // A phone: the two tabs and NEW PROJECT do not fit on one line, so
      // NEW PROJECT goes to the next one instead of off the edge.
      if (c.maxWidth < _kPhoneWidth) {
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_completed.isNotEmpty) ...[running(), completed()],
            _newProjectButton(),
          ],
        );
      }
      return Row(children: [
        if (_completed.isNotEmpty) ...[
          running(),
          const SizedBox(width: 10),
          completed(),
        ],
        const Spacer(),
        // A new programme, added here rather than in the code (19 Nov 2026).
        _newProjectButton(),
      ]);
    });
  }

  Widget _newProjectButton() => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () async {
            final added = await NewProjectDialog.show(context);
            if (added == true && mounted) {
              await _loadProjects();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('Project added. It is in every list in the app now.',
                      style: GoogleFonts.spaceGrotesk(fontSize: 13)),
                  behavior: SnackBarBehavior.floating,
                ));
              }
            }
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: _tone.cyan.withOpacity(0.08),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _tone.cyan.withOpacity(0.5)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.add_rounded, size: 15, color: _tone.cyan),
              const SizedBox(width: 6),
              Text('NEW PROJECT',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.6,
                      color: _tone.cyan)),
            ]),
          ),
        ),
      );

  Widget _railTab({
    required String label,
    required int count,
    required bool selected,
    required Color color,
    required VoidCallback onTap,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? color.withOpacity(0.12)
                : _tone.light ? LightTone.card : Colors.white.withOpacity(0.03),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? color.withOpacity(0.55) : _tone.hair.withOpacity(0.08),
            ),
            boxShadow: selected && !_tone.light
                ? [BoxShadow(color: color.withOpacity(0.18), blurRadius: 14)]
                : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 6, height: 6,
              decoration: BoxDecoration(
                color: selected ? color : _tone.light ? LightTone.faint : const Color(0xFF5A6480),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(label,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
                    color: selected ? color : _tone.light ? LightTone.inkSoft : const Color(0xFF8892B0))),
            const SizedBox(width: 8),
            Text('$count',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? _tone.ink
                        : _tone.light ? LightTone.faint : const Color(0xFF5A6480))),
          ]),
        ),
      ),
    );
  }

  void _switchRail(bool completed) {
    if (_showCompleted == completed) return;
    if (_railCtrl.hasClients) _railCtrl.jumpTo(0);
    setState(() {
      _showCompleted = completed;
      _hoveredIndex = null;
    });
  }

  Widget _railArrow(IconData icon,
      {required bool enabled, required VoidCallback onTap}) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: enabled ? 1 : 0.25,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: enabled ? onTap : null,
          child: Container(
            width: 40, height: 40,
            decoration: BoxDecoration(
              color: _tone.light
                  ? LightTone.card
                  : const Color(0xFF0D1520).withOpacity(0.9),
              shape: BoxShape.circle,
              border:
                  Border.all(color: _tone.cyan.withOpacity(0.35)),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(_tone.light ? 0.15 : 0.55),
                    blurRadius: 16),
              ],
            ),
            child: Icon(icon, color: _tone.cyan, size: 22),
          ),
        ),
      ),
    );
  }

  void _nudgeRail(double delta) {
    if (!_railCtrl.hasClients) return;
    _scrollRailTo(_railCtrl.position.pixels + delta);
  }

  void _scrollRailTo(double offset) {
    if (!_railCtrl.hasClients) return;
    _railCtrl.animateTo(
      offset.clamp(_railCtrl.position.minScrollExtent,
          _railCtrl.position.maxScrollExtent),
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _buildProjectCard(_ProjectCard p, int idx) {
    final isHovered = _hoveredIndex == idx;
    final meta = p.meta;
    final accent = meta.accentColor;
    final glow = meta.glowColor;
    final lastAct = p.lastActivity != null
        ? DateFormat('dd MMM yy').format(p.lastActivity!)
        : '—';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoveredIndex = idx),
      onExit: (_) => setState(() => _hoveredIndex = null),
      child: GestureDetector(
        onTap: () => _selectProject(p),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          height: _kCardHeight,
          // Lifts a little under the pointer, into [_kLiftRoom].
          transform: Matrix4.translationValues(0, isHovered ? -_kLiftRoom + 1 : 0, 0),
          // Glass by gradient, not by BackdropFilter (8 Dec 2026): a live blur
          // behind every card was re-run whenever anything behind it moved,
          // which on the web is most of the cost of this screen. The card is
          // near-opaque, so the blur was barely visible anyway.
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              // A white card on light, with the programme's colour as a tint.
              colors: [
                Color.alphaBlend(
                    accent.withOpacity(isHovered ? 0.10 : 0.04),
                    _tone.light ? LightTone.card : const Color(0xFF111A2B)),
                _tone.light ? LightTone.card : const Color(0xFF0A111E),
              ],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: isHovered
                  ? accent.withOpacity(0.6)
                  : _tone.light ? LightTone.line : Colors.white.withOpacity(0.07),
              width: isHovered ? 1.5 : 1,
            ),
            boxShadow: isHovered
                ? [
                    BoxShadow(
                        color: glow.withOpacity(0.25),
                        blurRadius: 40,
                        spreadRadius: -4)
                  ]
                : [
                    BoxShadow(
                        color: Colors.black.withOpacity(_tone.light ? 0.07 : 0.4),
                        blurRadius: 20)
                  ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: _cardResting(p, meta, accent, glow, lastAct, isHovered),
          ),
        ),
      ),
    );
  }

  /// The card at rest: hero image, identity, and the three numbers a manager
  /// scans for. Fixed height, so a long spec string cannot change it.
  Widget _cardResting(_ProjectCard p, _ProjectMeta meta, Color accent,
      Color glow, String lastAct, bool isHovered) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildVehicleHero(meta, accent, p, isHovered),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _tone.ink)),
                const SizedBox(height: 2),
                Row(children: [
                  Icon(
                      meta.vehicleType.contains('Electric')
                          ? Icons.electric_bolt_rounded
                          : Icons.local_gas_station_rounded,
                      color: _tone.text(accent),
                      size: 12),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text('${meta.vehicle}  ·  ${meta.vehicleType}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: _tone.text(accent))),
                  ),
                ]),
                const SizedBox(height: 8),
                _specChips(meta, accent),
                const Spacer(),
                _trendRow(p, accent),
                const SizedBox(height: 8),
                Container(height: 1, color: _tone.hair.withOpacity(0.06)),
                const SizedBox(height: 10),
                _kpiRow(p, accent, glow, lastAct, isHovered),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Six months of the programme's spend, read from the same breakdown as
  /// the card's total. A closed programme's window ends at its last month
  /// with spend; everything else runs to this month.
  Widget _trendRow(_ProjectCard p, Color accent) {
    final spend = _spend;
    if (spend == null) {
      return SpendTrendRow(
        trend: SpendTrend.of(const {}, now: DateTime.now(), live: true),
        accent: accent,
        emptyText: 'Spend by month could not be loaded',
      );
    }
    final row = spend.rowFor(p.displayName);
    final live = p.status != ProjectStatus.completed;
    return SpendTrendRow(
      trend: SpendTrend.of(row?.byMonth ?? const {},
          now: DateTime.now(), live: live),
      accent: accent,
      emptyText: p.status == ProjectStatus.upcoming
          ? 'No spend yet. It starts when the vehicle arrives.'
          : 'No spend in the last six months',
    );
  }

  /// Spec chips on one scrollable line. Wrapping them made the card height
  /// depend on how long a given set of spec strings happened to be.
  ///
  /// At four cards to a row the last chip often runs past the edge, so the
  /// line fades out there rather than being cut off mid-word, and pointing
  /// at it lists every spec.
  Widget _specChips(_ProjectMeta meta, Color accent) {
    return LayoutBuilder(builder: (context, c) {
      // The line's own width: each chip's words, its 9px padding either side
      // and 1px border, and the 6px gaps between.
      final dir = Directionality.of(context);
      var needed = 6.0 * (meta.specs.length - 1);
      for (final s in meta.specs) {
        final tp = TextPainter(
          text: TextSpan(text: s, style: _specChipStyle(accent)),
          textDirection: dir,
          maxLines: 1,
        )..layout();
        needed += tp.width + 20;
        tp.dispose();
      }
      final line = _specChipLine(meta, accent);
      if (needed <= c.maxWidth) return line;
      return Tooltip(
        message: meta.specs.join('  ·  '),
        waitDuration: const Duration(milliseconds: 300),
        child: ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            colors: [Colors.white, Colors.white, Colors.transparent],
            stops: [0.0, 0.86, 1.0],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: line,
        ),
      );
    });
  }

  TextStyle _specChipStyle(Color accent) => GoogleFonts.spaceGrotesk(
      fontSize: 9, fontWeight: FontWeight.w700, color: _tone.text(accent), letterSpacing: 1);

  Widget _specChipLine(_ProjectMeta meta, Color accent) {
    return SizedBox(
      height: 21,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: meta.specs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withOpacity(0.08),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: accent.withOpacity(0.25)),
          ),
          child: Text(meta.specs[i], style: _specChipStyle(accent)),
        ),
      ),
    );
  }

  Widget _kpiRow(_ProjectCard p, Color accent, Color glow, String lastAct,
      bool isHovered) {
    // At four to a row the three figures have about 230px. On a narrower
    // card they shrink a touch together rather than overflow or lose
    // letters. Each column is as wide as its label, which is wider than the
    // counting figure, so the shrink does not wobble while it counts.
    return Row(children: [
      Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _miniKpi('TOTAL (USD)',
                p.totalInclGst > 0 ? _fmtUsd(p.totalInclGst) : 'Upcoming', accent,
                countTo: p.totalInclGst > 0 ? p.totalInclGst : null),
            const SizedBox(width: 12),
            _miniKpi('SESSIONS', '${p.sessions}', const Color(0xFF94A3B8)),
            const SizedBox(width: 12),
            // An idle programme's last day is the point, so it is in amber.
            _miniKpi('LAST ACTIVE', lastAct, const Color(0xFF94A3B8),
                valueColor: p.isIdle ? _tone.text(_kIdleColor) : null),
          ]),
        ),
      ),
      const SizedBox(width: 8),
      AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: isHovered ? accent.withOpacity(0.25) : accent.withOpacity(0.1),
          shape: BoxShape.circle,
          border: Border.all(color: accent.withOpacity(isHovered ? 0.7 : 0.35)),
          boxShadow: isHovered
              ? [BoxShadow(color: glow.withOpacity(0.5), blurRadius: 12)]
              : [],
        ),
        child: Icon(Icons.arrow_forward_rounded, color: _tone.text(accent), size: 15),
      ),
    ]);
  }

  Widget _buildVehicleHero(_ProjectMeta meta, Color accent, _ProjectCard p, bool isHovered) {
    // On light the picture is shown as it is and fades into the white card;
    // the badges over it sit on white.
    final light = _tone.light;
    return SizedBox(
      height: _kHeroHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Background gradient
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accent.withOpacity(0.15),
                    light
                        ? accent.withValues(alpha: 0.04)
                        : const Color(0xFF030712).withOpacity(0.85),
                  ],
                ),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
            ),
          ),
          // Grid lines overlay
          Positioned.fill(
            child: CustomPaint(painter: _GridPainter(color: accent.withOpacity(0.05))),
          ),
          // Photographic image — laid in full-bleed and dimmed into the card's
          // palette, then faded out towards the bottom so the text below it
          // keeps its contrast. See _ProjectMeta.imageHasBackdrop.
          if (meta.imagePath != null && meta.imageHasBackdrop)
            Positioned.fill(
              child: ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0.0, 0.45, 0.95],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: ColorFiltered(
                    // Pulls the scenery down towards the card's own darkness so
                    // it sits behind the copy rather than competing with it.
                    colorFilter: ColorFilter.mode(
                      light
                          ? Colors.white.withValues(alpha: 0.12)
                          : const Color(0xFF030712).withOpacity(0.55),
                      BlendMode.srcOver,
                    ),
                    child: AnimatedScale(
                      duration: const Duration(milliseconds: 300),
                      scale: isHovered ? 1.06 : 1.0,
                      child: _vehicleImage(
                        meta.imagePath!,
                        fit: BoxFit.cover,
                        alignment: Alignment.center,
                      ),
                    ),
                  ),
                ),
              ),
            )
          // Floating vehicle image – background stripped via gradient mask
          else if (meta.imagePath != null)
            Positioned(
              bottom: -16,
              right: -10,
              left: 20,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                transform: Matrix4.translationValues(0, isHovered ? -8 : 0, 0),
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [Colors.transparent, Colors.white, Colors.white],
                    stops: [0.0, 0.22, 1.0],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.white, Colors.white, Colors.transparent],
                      stops: [0.0, 0.55, 1.0],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: _vehicleImage(
                      meta.imagePath!,
                      height: 98,
                      fit: BoxFit.contain,
                      alignment: Alignment.centerRight,
                    ),
                  ),
                ),
              ),
            )
          else
            Center(child: Icon(Icons.directions_car_outlined, color: accent.withOpacity(0.4), size: 48)),

          // Edge-blend overlays to dissolve image into card background
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: light
                      ? [
                          LightTone.card.withValues(alpha: 0.9),
                          LightTone.card.withValues(alpha: 0.25),
                          Colors.transparent,
                        ]
                      : [
                    const Color(0xFF0D1520).withOpacity(0.85),
                    const Color(0xFF0D1520).withOpacity(0.2),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.3, 0.65],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    accent.withOpacity(light ? 0.3 : 0.55),
                    accent.withOpacity(0.1),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.25, 0.6],
                ),
              ),
            ),
          ),

          // Status badge — recorded against the programme, or the compiled
          // fallback. Tappable, because marking a PoC finished used to mean a
          // code change, a web build and a deploy.
          Builder(builder: (_) {
            final st = p.status;
            final statusColor = _tone.text(st.color(accent));
            final hasNote = p.statusNotes.isNotEmpty;
            final idle = p.isIdle;
            final chip = GestureDetector(
                onTap: () => _editStatus(context, p),
                behavior: HitTestBehavior.opaque,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: light
                          ? LightTone.card.withValues(alpha: 0.94)
                          : statusColor.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: statusColor.withOpacity(0.4)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      st == ProjectStatus.completed
                          ? Icon(Icons.check_circle, size: 9, color: statusColor)
                          // Running now: the dot pulses. Idle, paused and
                          // upcoming keep a still dot.
                          : PulseDot(
                              color: statusColor,
                              pulsing: st == ProjectStatus.active && !idle,
                              size: 5,
                              box: 11,
                            ),
                      const SizedBox(width: 6),
                      Text(st.label,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 8, fontWeight: FontWeight.w700,
                              color: statusColor, letterSpacing: 1.5)),
                      // Says a note exists without spending card space on it:
                      // the card is a fixed height and the note is free text.
                      if (hasNote) ...[
                        const SizedBox(width: 5),
                        Icon(Icons.sticky_note_2_outlined,
                            size: 9,
                            color: light ? statusColor : statusColor.withOpacity(0.8)),
                      ],
                      const SizedBox(width: 4),
                      Icon(Icons.edit_outlined,
                          size: 8,
                          color: light ? statusColor : statusColor.withOpacity(0.55)),
                    ]),
                  ),
                ),
              );
            return Positioned(
              left: 14, top: 12,
              // Stacked, not side by side: on a card four to a row the two
              // badges side by side would run into the spend badge.
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                chip,
                // Active, but no session for three weeks.
                if (idle) ...[
                  const SizedBox(height: 5),
                  Tooltip(
                    message: 'No session for ${p.idleDays} days. Still marked '
                        'Active; it moves back up once a session is logged.',
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: light
                            ? LightTone.card.withValues(alpha: 0.94)
                            : const Color(0xFF030712).withOpacity(0.7),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: _kIdleColor.withOpacity(0.55)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.pause_circle_outline_rounded,
                            size: 10, color: _tone.text(_kIdleColor)),
                        const SizedBox(width: 4),
                        Text('IDLE · ${p.idleDays} DAYS',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 8, fontWeight: FontWeight.w700,
                                color: _tone.text(_kIdleColor), letterSpacing: 1.2)),
                      ]),
                    ),
                  ),
                ],
              ]),
            );
          }),

          // Photo credit, which the Creative Commons licence asks for.
          if (meta.imageCredit != null)
            Positioned(
              right: 14,
              bottom: 6,
              child: Text(meta.imageCredit!,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 8,
                      color: light ? LightTone.faint : Colors.white.withOpacity(0.45))),
            ),

          // INR value badge (top right)
          if (p.totalInclGst > 0)
            Positioned(
              right: 14, top: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: light
                      ? LightTone.card.withValues(alpha: 0.94)
                      : const Color(0xFF030712).withOpacity(0.7),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _tone.hair.withOpacity(0.1)),
                ),
                child: Text(
                  _inrCompact.format(p.totalInclGst),
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 9, fontWeight: FontWeight.w700,
                      color: light ? LightTone.ink : Colors.white70),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The next PO to raise, from the budget and the programmes still waiting
  /// for their vehicle. Worked out on each build rather than stored, so a
  /// status changed on a card (an upcoming programme starting) moves it at
  /// once.
  PoForecast? get _poForecast {
    final budget = _poBudget;
    if (budget == null) return null;
    // Shared with the PO Tracker, so both name the same next PO.
    return PoBudgetLoader.forecast(budget);
  }

  /// The timeline and the PO budget, side by side on a wide screen. Either
  /// one is simply left out if its data did not load.
  Widget _buildInsights() {
    final timeline = _timeline;
    final budget = _poBudget;
    if (timeline == null && budget == null) return const SizedBox.shrink();
    final timelinePanel = timeline == null
        ? null
        : ProgrammeTimelinePanel(
            timeline: timeline,
            accentFor: (key) =>
                _cardsByKey[key]?.meta.accentColor ?? const Color(0xFF94A3B8),
          );
    final budgetPanel = budget == null
        ? null
        : PoBudgetPanel(
            budget: budget,
            forecast: _poForecast,
            onOpen: () => context.go(AppRoutes.poTracker),
          );
    return LayoutBuilder(builder: (ctx, c) {
      if (_tone.light && c.maxWidth < _kPhoneWidth) {
        return _buildFolds(timeline, budget);
      }
      if (timelinePanel != null && budgetPanel != null && c.maxWidth >= 1100) {
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: timelinePanel),
          const SizedBox(width: 18),
          SizedBox(width: 400, child: budgetPanel),
        ]);
      }
      return Column(children: [
        if (timelinePanel != null) timelinePanel,
        if (timelinePanel != null && budgetPanel != null)
          const SizedBox(height: 18),
        if (budgetPanel != null) budgetPanel,
      ]);
    });
  }

  /// The Android app on a phone (the owner, 9 Dec 2026: "admin apk is very
  /// cluttered"): the timeline, the PO budget and the next PO each folded
  /// to one line that gives its main figure, opened in place with a tap.
  /// The figures are the panels' own, worded as the headline tiles word
  /// them; only the layout changes. The website keeps the full panels.
  Widget _buildFolds(ProgrammeTimeline? timeline, PoBudget? budget) {
    final forecast = budget == null ? null : _poForecast;
    return Column(children: [
      if (timeline != null)
        FoldPanel(
          key: const ValueKey('fold-timeline'),
          icon: Icons.view_timeline_outlined,
          title: 'Programme timeline',
          summary: _timelineSummary(timeline),
          child: ProgrammeTimelinePanel(
            timeline: timeline,
            accentFor: (key) =>
                _cardsByKey[key]?.meta.accentColor ?? const Color(0xFF94A3B8),
            bare: true,
          ),
        ),
      if (budget != null) ...[
        if (timeline != null) const SizedBox(height: 12),
        FoldPanel(
          key: const ValueKey('fold-budget'),
          icon: Icons.account_balance_wallet_outlined,
          title: 'NATRAX PO budget',
          summary: budget.isShort
              ? 'short by ${inrShort(budget.free.abs())}'
              : '${inrShort(budget.free.abs())} free to book',
          alert: budget.isShort,
          child: PoBudgetPanel(
            budget: budget,
            onOpen: () => context.go(AppRoutes.poTracker),
            bare: true,
          ),
        ),
      ],
      if (budget != null && forecast != null) ...[
        const SizedBox(height: 12),
        FoldPanel(
          key: const ValueKey('fold-next-po'),
          icon: Icons.request_quote_outlined,
          title: 'Next PO',
          summary: _nextPoSummary(forecast, budget),
          child: NextPoPanel(forecast: forecast, budget: budget, bare: true),
        ),
      ],
    ]);
  }

  /// "2 active · 2 upcoming · 1 closed": the timeline's rows by status.
  static String _timelineSummary(ProgrammeTimeline t) {
    int count(ProgrammeStatus s) => t.rows.where((r) => r.status == s).length;
    final parts = [
      for (final (s, word) in const [
        (ProgrammeStatus.active, 'active'),
        (ProgrammeStatus.paused, 'paused'),
        (ProgrammeStatus.upcoming, 'upcoming'),
        (ProgrammeStatus.completed, 'closed'),
      ])
        if (count(s) > 0) '${count(s)} $word',
    ];
    return parts.isEmpty ? 'No programmes yet' : parts.join(' · ');
  }

  /// "₹55L by ~4 May 2027": the next PO's figure and when, as the Next PO
  /// section itself says it.
  static String _nextPoSummary(PoForecast f, PoBudget b) {
    if (!f.isNeeded) return 'None needed in the next ${f.planningMonths} months';
    final ask = inrShort(f.ask);
    if (f.raiseBy == null) return '$ask to raise';
    if (!f.raiseBy!.isAfter(b.asOf)) return '$ask to raise now';
    return '$ask by ~${DateFormat('d MMM yyyy').format(f.raiseBy!)}';
  }

  Widget _buildAllProjectsButton() {
    return GestureDetector(
      onTap: () => context.push('/monthly-invoices-screen', extra: null),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: _tone.light
                ? [LightTone.card, Color.alphaBlend(LightTone.teal.withAlpha(12), LightTone.card)]
                : [
              const Color(0xFF00F3FF).withOpacity(0.06),
              const Color(0xFF4A9EFF).withOpacity(0.04),
            ]),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _tone.cyan.withOpacity(0.25)),
            boxShadow: [BoxShadow(color: _tone.cyan.withOpacity(0.06), blurRadius: 20)],
          ),
          child: Row(children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(
                color: _tone.cyan.withOpacity(0.1),
                shape: BoxShape.circle,
                border: Border.all(color: _tone.cyan.withOpacity(0.3)),
              ),
              child: Icon(Icons.analytics_outlined, color: _tone.cyan, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('All Projects — Consolidated View',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 15, fontWeight: FontWeight.w700, color: _tone.ink)),
              Text('Combined KPIs, expense trends, and session logs across all PoCs',
                  style: GoogleFonts.spaceGrotesk(fontSize: 11, color: _tone.slate)),
            ])),
            Icon(Icons.arrow_forward_ios_rounded, color: _tone.cyan, size: 16),
          ]),
        ),
      ),
    );
  }

  /// [countTo]: the rupee figure behind [value], to count up to on first
  /// show (USD, as [value] is). [valueColor] overrides the white figure.
  Widget _miniKpi(String label, String value, Color color,
      {double? countTo, Color? valueColor}) {
    final style = GoogleFonts.spaceGrotesk(
        fontSize: 12, fontWeight: FontWeight.w700, color: valueColor ?? _tone.ink);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label,
          maxLines: 1,
          style: GoogleFonts.spaceGrotesk(
              fontSize: 8, fontWeight: FontWeight.w700,
              // Full strength on light: at 70% a label would fall under 4.5:1.
              color: _tone.light ? readableOnLight(color) : color.withOpacity(0.7),
              letterSpacing: 1.5)),
      const SizedBox(height: 2),
      countTo == null
          ? Text(value, maxLines: 1, style: style)
          : CountUp(value: countTo, format: _fmtUsd, style: style, maxLines: 1),
    ]);
  }
}

// ─── Card rail on a phone ─────────────────────────────────────────────────────
/// Lets a swipe settle on a whole card ([extent] = card + gap) rather than
/// stopping part-way between two. PageScrollPhysics would snap to the
/// viewport's width, which is one gap short of a card step, so each swipe
/// would drift. Used on a phone only; wider screens scroll freely as before.
class _CardSnapPhysics extends ScrollPhysics {
  final double extent;
  const _CardSnapPhysics({required this.extent, super.parent});

  @override
  _CardSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _CardSnapPhysics(extent: extent, parent: buildParent(ancestor));

  double _target(ScrollMetrics position, Tolerance tolerance, double velocity) {
    var card = position.pixels / extent;
    if (velocity < -tolerance.velocity) {
      card -= 0.5;
    } else if (velocity > tolerance.velocity) {
      card += 0.5;
    }
    return (card.roundToDouble() * extent)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    // At either end, let the parent bounce back as it would anyway.
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final target = _target(position, tolerance, velocity);
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(spring, position.pixels, target, velocity,
        tolerance: tolerance);
  }

  @override
  bool get allowImplicitScrolling => false;
}

// ─── Deep Space Background ─────────────────────────────────────────────────────
/// The dark base and its three soft glows.
///
/// Static since 8 Dec 2026. It used to breathe with the pulse animation,
/// which meant three huge blurred circles were redrawn every frame, forever,
/// and every blur in front of them was recomputed too. The breathing moved
/// the glows' opacity by about one percent, which nobody could see. The glows
/// are radial gradients now: the same soft edge, without a blur filter.
class _DeepSpaceBackground extends StatelessWidget {
  const _DeepSpaceBackground();

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(painter: _SpacePainter());
}

class _SpacePainter extends CustomPainter {
  const _SpacePainter();

  void _glow(Canvas canvas, Offset c, double r, Color color, double alpha) {
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(colors: [
          color.withOpacity(alpha),
          color.withOpacity(alpha * 0.55),
          color.withOpacity(0),
        ], stops: const [0.0, 0.5, 1.0])
            .createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(
      all,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF042024), Color(0xFF030712)],
          stops: [0.0, 0.7],
        ).createShader(all),
    );
    // Cyan top-left, red bottom-right, blue centre-right, as before. Each
    // radius takes in the old blur's spread.
    _glow(canvas, Offset(size.width * 0.15, size.height * 0.15),
        size.width * 0.35 + 220, const Color(0xFF00F3FF), 0.05);
    _glow(canvas, Offset(size.width * 0.85, size.height * 0.85),
        size.width * 0.3 + 160, const Color(0xFFE8002D), 0.055);
    _glow(canvas, Offset(size.width * 0.75, size.height * 0.3),
        size.width * 0.25 + 160, const Color(0xFF4A9EFF), 0.035);
  }

  @override
  bool shouldRepaint(_SpacePainter old) => false;
}

class _GridPainter extends CustomPainter {
  final Color color;
  const _GridPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color..strokeWidth = 0.5;
    const spacing = 32.0;
    for (double x = 0; x < size.width; x += spacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.color != color;
}