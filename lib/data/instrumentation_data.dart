/// TrackLog — Instrumentation Intelligence Data Layer
/// Real owned inventory + per-vehicle CAN configs + schematic backbone.
/// Source of truth: .claude/skills/instrumentation-intelligence/reference/instrument-knowledge.md
///
/// Owned gear (confirmed 2026-07-17): GL2000 ("GLM 2000"), Kvaser, Raptor CAL,
/// CANoe, VBOX 3i Dual Antenna, IMU. Everything else was dropped.

// ─── Protocol Enum ──────────────────────────────────────────────────────────
enum BusProtocol {
  can2A,    // CAN 2.0A (11-bit)
  can2B,    // CAN 2.0B (29-bit)
  canFD,    // CAN FD
  lin,      // LIN
  flexRay,  // FlexRay
  ethernet, // Automotive Ethernet (DoIP / SOME/IP)
  analog,   // Analog (voltage, current, thermocouple)
  digitalIO,// Digital I/O
  gpsGnss,  // GPS / GNSS
  imu,      // IMU / Accelerometer / INS
  video,    // Video / Camera sync
  sent,     // SENT protocol
}

extension BusProtocolExt on BusProtocol {
  String get label {
    switch (this) {
      case BusProtocol.can2A: return 'CAN 2.0A';
      case BusProtocol.can2B: return 'CAN 2.0B';
      case BusProtocol.canFD: return 'CAN FD';
      case BusProtocol.lin: return 'LIN';
      case BusProtocol.flexRay: return 'FlexRay';
      case BusProtocol.ethernet: return 'Ethernet';
      case BusProtocol.analog: return 'Analog';
      case BusProtocol.digitalIO: return 'Digital I/O';
      case BusProtocol.gpsGnss: return 'GPS/GNSS';
      case BusProtocol.imu: return 'IMU/INS';
      case BusProtocol.video: return 'Video';
      case BusProtocol.sent: return 'SENT';
    }
  }

  String get shortLabel {
    switch (this) {
      case BusProtocol.can2A: return 'CAN';
      case BusProtocol.can2B: return 'CAN';
      case BusProtocol.canFD: return 'FD';
      case BusProtocol.lin: return 'LIN';
      case BusProtocol.flexRay: return 'FR';
      case BusProtocol.ethernet: return 'ETH';
      case BusProtocol.analog: return 'ANA';
      case BusProtocol.digitalIO: return 'DIO';
      case BusProtocol.gpsGnss: return 'GPS';
      case BusProtocol.imu: return 'IMU';
      case BusProtocol.video: return 'VID';
      case BusProtocol.sent: return 'SENT';
    }
  }

  /// True for any CAN-family protocol (used for channel budgeting).
  bool get isCan =>
      this == BusProtocol.can2A ||
      this == BusProtocol.can2B ||
      this == BusProtocol.canFD;

  int get colorValue {
    switch (this) {
      case BusProtocol.can2A: return 0xFFFF4D4D;   // Red
      case BusProtocol.can2B: return 0xFFFF6B6B;   // Light red
      case BusProtocol.canFD: return 0xFF00F3FF;   // Teal
      case BusProtocol.lin: return 0xFFAA66FF;     // Purple
      case BusProtocol.flexRay: return 0xFFFFB547;  // Orange
      case BusProtocol.ethernet: return 0xFF4FC3F7; // Light blue
      case BusProtocol.analog: return 0xFF81C784;   // Green
      case BusProtocol.digitalIO: return 0xFFFFD54F;// Yellow
      case BusProtocol.gpsGnss: return 0xFF4CAF50;  // Green
      case BusProtocol.imu: return 0xFFFF8A65;      // Orange
      case BusProtocol.video: return 0xFFE040FB;    // Pink
      case BusProtocol.sent: return 0xFF80DEEA;     // Cyan
    }
  }
}


// ─── Schematic wire colours ─────────────────────────────────────────────────
// Colouring wires by protocol alone made the canvas unreadable: every vehicle
// bus is classic CAN, so nearly every line rendered the same red. Wires are now
// coloured by BUS IDENTITY first — CAN 1 / CAN 2 / CAN 3 each get their own hue
// — and fall back to the signal family only for links that ride no vehicle bus.

/// Per-bus hues, widely separated and legible on the dark canvas.
const List<int> kBusPalette = [
  0xFFFFB300, // bus 1 — amber
  0xFF2E9BFF, // bus 2 — blue
  0xFFFF4FD8, // bus 3 — magenta
  0xFFA6E22E, // bus 4 — lime
  0xFFFF7043, // bus 5 — deep orange
  0xFF9C7BFF, // bus 6 — violet
];

const int kWirePowerColor = 0xFFFF4D4D;  // power — red, wiring convention
const int kWireGroundColor = 0xFF90A4AE; // ground — grey
const int kWireGnssColor = 0xFF00E676;   // GPS / GNSS — green
const int kWireImuColor = 0xFFFFA270;    // inertial — warm orange
const int kWireFlashColor = 0xFFB388FF;  // calibration / flashing — violet
const int kWireDeviceColor = 0xFF00E5D0; // device ↔ device link — aqua

/// Colour of one schematic wire, chosen for maximum visual separation.
/// Order matters: power/ground first, then vehicle-bus identity, then the
/// signal family for everything that rides no numbered bus.
int wireColorValue(SchematicConnection c) {
  final l = c.label.toLowerCase();
  if (l.contains('power') || l.contains('12v') || l.contains('supply')) {
    return kWirePowerColor;
  }
  if (l.contains('gnd') || l.contains('ground')) return kWireGroundColor;

  final idx = c.busIndex;
  if (idx != null && idx > 0) return kBusPalette[(idx - 1) % kBusPalette.length];

  if (l.contains('flash') || l.contains('xcp')) return kWireFlashColor;
  if (l.contains('gps') || l.contains('gnss')) return kWireGnssColor;

  switch (c.protocol) {
    case BusProtocol.imu: return kWireImuColor;
    case BusProtocol.gpsGnss: return kWireGnssColor;
    case BusProtocol.analog: return 0xFF81C784;
    case BusProtocol.lin: return 0xFFB388FF;
    case BusProtocol.ethernet: return 0xFF4FC3F7;
    case BusProtocol.video: return 0xFFE040FB;
    case BusProtocol.digitalIO: return 0xFFFFD54F;
    case BusProtocol.sent: return 0xFF80DEEA;
    case BusProtocol.flexRay: return 0xFFFFA726;
    default: return kWireDeviceColor;
  }
}

/// Legend grouping key for a wire — the bus it belongs to, or its signal family.
/// Wires sharing a key share a colour, so the legend has one row per key.
String wireLegendKey(SchematicConnection c) {
  final l = c.label.toLowerCase();
  if (l.contains('power') || l.contains('12v') || l.contains('supply')) {
    return 'Power';
  }
  if (l.contains('gnd') || l.contains('ground')) return 'Ground';
  final idx = c.busIndex;
  if (idx != null && idx > 0) return 'CAN $idx';
  if (l.contains('flash') || l.contains('xcp')) return 'Calibration / flash';
  if (l.contains('gps') || l.contains('gnss')) return 'GPS / GNSS';
  switch (c.protocol) {
    case BusProtocol.imu: return 'Inertial';
    case BusProtocol.gpsGnss: return 'GPS / GNSS';
    case BusProtocol.analog: return 'Analog';
    default: return 'Device link';
  }
}


/// Parse a [BusProtocol] from its stored name (JSON); falls back to classic CAN.
BusProtocol busProtocolFromName(String? name) {
  if (name == null) return BusProtocol.can2A;
  return BusProtocol.values.firstWhere(
    (p) => p.name == name,
    orElse: () => BusProtocol.can2A,
  );
}

/// Parse an [InstrumentCategory] from its stored name (JSON).
InstrumentCategory instrumentCategoryFromName(String? name) {
  if (name == null) return InstrumentCategory.connector;
  return InstrumentCategory.values.firstWhere(
    (c) => c.name == name,
    orElse: () => InstrumentCategory.connector,
  );
}


// ─── Instrument Category ────────────────────────────────────────────────────
enum InstrumentCategory {
  logger,
  interfaceDevice,
  software,
  sensor,
  ecu,
  receiver,
  display,
  power,
  connector,
}

extension InstrumentCategoryExt on InstrumentCategory {
  String get label {
    switch (this) {
      case InstrumentCategory.logger: return 'Data Logger';
      case InstrumentCategory.interfaceDevice: return 'Interface';
      case InstrumentCategory.software: return 'Software';
      case InstrumentCategory.sensor: return 'Sensor';
      case InstrumentCategory.ecu: return 'ECU / Controller';
      case InstrumentCategory.receiver: return 'Receiver';
      case InstrumentCategory.display: return 'Display';
      case InstrumentCategory.power: return 'Power';
      case InstrumentCategory.connector: return 'Connector';
    }
  }

  String get icon {
    switch (this) {
      case InstrumentCategory.logger: return 'sd_storage';
      case InstrumentCategory.interfaceDevice: return 'usb';
      case InstrumentCategory.software: return 'computer';
      case InstrumentCategory.sensor: return 'sensors';
      case InstrumentCategory.ecu: return 'memory';
      case InstrumentCategory.receiver: return 'settings_input_antenna';
      case InstrumentCategory.display: return 'tablet_android';
      case InstrumentCategory.power: return 'power';
      case InstrumentCategory.connector: return 'cable';
    }
  }
}


// ─── Instrument Vertical (activity grouping) ────────────────────────────────
// The 3 verticals the engineer thinks in: Calibration / Validation / Data
// Collection. A tool can belong to several; Kvaser + Power are shared infra.
// ─── Sites (where the gear physically lives) ────────────────────────────────
/// The two locations holding SightLine instrumentation. An instrument may be
/// present at one site or both.
enum InstrumentSite { natrax, hyderabad }

extension InstrumentSiteExt on InstrumentSite {
  String get label {
    switch (this) {
      case InstrumentSite.natrax: return 'NATRAX';
      case InstrumentSite.hyderabad: return 'Hyderabad';
    }
  }

  String get subtitle {
    switch (this) {
      case InstrumentSite.natrax: return 'Proving Ground, Indore';
      case InstrumentSite.hyderabad: return 'Goodyear, Hyderabad';
    }
  }

  int get colorValue {
    switch (this) {
      case InstrumentSite.natrax: return 0xFF00F3FF;    // teal
      case InstrumentSite.hyderabad: return 0xFFFFB300; // amber
    }
  }
}

enum InstrumentVertical { calibration, validation, dataCollection }

extension InstrumentVerticalExt on InstrumentVertical {
  String get label {
    switch (this) {
      case InstrumentVertical.calibration: return 'Calibration';
      case InstrumentVertical.validation: return 'Validation';
      case InstrumentVertical.dataCollection: return 'Data Collection';
    }
  }
}

// ─── Schematic Section (lockable grouping on the canvas) ────────────────────
/// The two independently lockable schematic groups + the base wiring.
/// Base = OBD → buses → logger/sensor backbone (the data-collection layer).
enum SchematicSection { base, calibration, validation }

extension SchematicSectionExt on SchematicSection {
  String get label {
    switch (this) {
      case SchematicSection.base: return 'Base';
      case SchematicSection.calibration: return 'Calibration';
      case SchematicSection.validation: return 'Validation';
    }
  }
}

/// Vertical band a section occupies on the schematic canvas, as fractions of
/// canvas height. Bands are fixed and never overlap, so one section's zone can
/// never swallow another's nodes — nodes are clamped to their own band.
class SectionBand {
  final double top;
  final double bottom;
  const SectionBand(this.top, this.bottom);

  double get height => bottom - top;
}

const Map<SchematicSection, SectionBand> sectionBands = {
  SchematicSection.base: SectionBand(0.0, 0.55),
  SchematicSection.calibration: SectionBand(0.57, 0.755),
  SchematicSection.validation: SectionBand(0.775, 1.0),
};

SectionBand bandFor(SchematicSection s) =>
    sectionBands[s] ?? sectionBands[SchematicSection.base]!;

// ─── Layered schematic columns (left → right signal flow) ───────────────────
// The clean "standard" layout places every node in a fixed column so the
// diagram reads left→right and wires can be routed orthogonally without the
// old free-floating tangle.
const int schematicColumnCount = 5;

const List<String> schematicColumnLabels = [
  'Vehicle',
  'Vehicle Buses',
  'Sensors',
  'Loggers & ECU',
  'Display & Power',
];

/// Preferred top-to-bottom order within a column (by node id) to reduce wire
/// crossings. Unknown ids sort after these.
const List<String> schematicNodeOrder = [
  'obd_port',
  'can1_bus', 'can2_bus', 'can3_bus',
  'huf', 'imu', 'vbox', 'vbox_power',
  'gl2000', 'raptor', 'kvaser',
  'car_12v', 'power_bar', 'pc_canoe', 'display',
];

/// Column (layer) index 0..[schematicColumnCount]-1 for a node.
int schematicColumn(SchematicNode n) {
  switch (n.id) {
    case 'obd_port':
      return 0;
    case 'can1_bus':
    case 'can2_bus':
    case 'can3_bus':
      return 1;
    case 'imu':
    case 'vbox':
    // The VBOX has its own battery (not the distribution box), right below it.
    case 'vbox_power':
    case 'huf':
      // The HUF receiver is a signal source feeding the Raptor, so it belongs
      // with the sensors rather than downstream with the display.
      return 2;
    case 'gl2000':
    case 'raptor':
    case 'kvaser':
      return 3;
    case 'pc_canoe':
    case 'display':
    // Power is drawn as wires (9 Dec 2026): the car's 12 V on top, the box
    // below it feeding the HUF, the Display and the loggers. From the left
    // its wires crossed every bus.
    case 'car_12v':
    case 'power_bar':
      return 4;
  }
  // Fallback for user-added nodes, by category.
  switch (n.nodeType) {
    case InstrumentCategory.connector:
      return 1;
    case InstrumentCategory.sensor:
    case InstrumentCategory.power:
      return 2;
    case InstrumentCategory.logger:
    case InstrumentCategory.ecu:
    case InstrumentCategory.interfaceDevice:
      return 3;
    case InstrumentCategory.software:
    case InstrumentCategory.display:
    case InstrumentCategory.receiver:
      return 4;
  }
}

/// Sort key within a column — index in [schematicNodeOrder]; unknowns last.
int schematicRow(SchematicNode n) {
  final i = schematicNodeOrder.indexOf(n.id);
  return i < 0 ? 900 : i;
}

/// Default schematic section for an instrument. Kvaser is the calibration tool
/// (it flashes the Raptor ECUs); the validation chain is Raptor (models) →
/// Display. Everything else — buses, logger, sensors, power, and CANoe (which
/// only stores the VBOX/IMU stream) — is base.
SchematicSection sectionForInstrument(String? instrumentId) {
  switch (instrumentId) {
    case 'kvaser':
      return SchematicSection.calibration;
    case 'raptor_cal':
    case 'display_uiux':
      return SchematicSection.validation;
    default:
      return SchematicSection.base;
  }
}

/// Parse a [SchematicSection] from its stored name; legacy rows without one
/// fall back to the instrument default.
SchematicSection schematicSectionFromName(String? name, {String? instrumentId}) {
  if (name == null) return sectionForInstrument(instrumentId);
  return SchematicSection.values.firstWhere(
    (s) => s.name == name,
    orElse: () => sectionForInstrument(instrumentId),
  );
}


const Map<InstrumentVertical, Set<String>> verticalInstrumentIds = {
  // Calibration — Raptor is OPTIONAL here. Kvaser flashes the Raptor ECU firmware.
  InstrumentVertical.calibration: {'kvaser', 'raptor_cal', 'power_breakout'},
  // Validation — Raptor is MANDATORY (runs the tire-intelligence models → Display).
  InstrumentVertical.validation: {
    'raptor_cal', 'display_uiux', 'gl2000', 'canoe',
    'vbox_3i_dual', 'imu', 'huf_receiver', 'power_breakout',
  },
  // Data Collection — the recording/sensing gear.
  InstrumentVertical.dataCollection: {
    'gl2000', 'huf_receiver', 'vbox_3i_dual', 'imu', 'display_uiux', 'power_breakout',
  },
};

/// Instruments in a given vertical (order follows the catalog).
/// Pass [site] to narrow the list to gear held at that location.
List<Instrument> instrumentsForVertical(InstrumentVertical v,
    {InstrumentSite? site}) {
  final ids = verticalInstrumentIds[v] ?? const <String>{};
  return instrumentCatalog
      .where((i) => ids.contains(i.id))
      .where((i) => site == null || i.sites.contains(site))
      .toList();
}

/// Every instrument held at [site].
List<Instrument> instrumentsAtSite(InstrumentSite site) =>
    instrumentCatalog.where((i) => i.sites.contains(site)).toList();

/// Total unit count at [site] (respects per-instrument quantity).
int unitCountAtSite(InstrumentSite site) =>
    instrumentsAtSite(site).fold(0, (sum, i) => sum + i.quantity);

/// Is the Raptor ECU mandatory for this vertical? (Validation: yes; Calibration: optional.)
bool raptorMandatoryFor(InstrumentVertical v) => v == InstrumentVertical.validation;


// ─── Tire Intelligence Models ───────────────────────────────────────────────
// The SightLine models validated on-vehicle. Path: Vehicle CAN → Raptor CAL
// (models run here) → Display. Raptor is REQUIRED for validation.
class TireModel {
  final String name;
  final String description;
  final String? sensor; // extra sensor this model relies on, if any
  const TireModel({required this.name, required this.description, this.sensor});
}

const List<TireModel> tireIntelligenceModels = [
  TireModel(
    name: 'AQD',
    description: 'Aquaplaning Detection — detects loss of tire–road contact on water film.',
  ),
  TireModel(
    name: 'Leak Detection',
    description: 'Detects tire pressure loss / slow leaks from sensor + CAN data.',
  ),
  TireModel(
    name: 'Dynamic Friction Estimate',
    description: 'Estimates available road–tire friction in real time.',
  ),
  TireModel(
    name: 'Dynamic Load Estimation',
    description: 'Estimates per-tire load using a tire-mounted sensor.',
    sensor: 'Tire-mounted sensor',
  ),
];


// ─── Instrument Status ──────────────────────────────────────────────────────
enum InstrumentStatus {
  available,
  inUse,
  underCalibration,
  faulty,
}

extension InstrumentStatusExt on InstrumentStatus {
  String get label {
    switch (this) {
      case InstrumentStatus.available: return 'Available';
      case InstrumentStatus.inUse: return 'In Use';
      case InstrumentStatus.underCalibration: return 'Calibrating';
      case InstrumentStatus.faulty: return 'Faulty';
    }
  }

  int get colorValue {
    switch (this) {
      case InstrumentStatus.available: return 0xFF4CAF50;
      case InstrumentStatus.inUse: return 0xFFFFB547;
      case InstrumentStatus.underCalibration: return 0xFF42A5F5;
      case InstrumentStatus.faulty: return 0xFFFF4D6A;
    }
  }
}


// ─── Instrument Model ───────────────────────────────────────────────────────
class Instrument {
  final String id;
  final String name;
  final String brand;
  final InstrumentCategory category;
  final Set<BusProtocol> supportedProtocols;
  final bool supportsCAnFD;
  final Map<BusProtocol, int> channelCount; // protocol → number of channels
  final String description;
  final InstrumentStatus status;
  final int quantity;
  final DateTime? calibrationDueDate;
  final String? notes;

  // ── Capability flags (drive the physics rules R1–R9) ──
  /// Software that cannot reach the vehicle bus on its own — needs a hardware
  /// interface (VN / Kvaser). E.g. CANoe. (Rule R2/R3)
  final bool requiresInterface;

  /// Part of the fixed backbone: every captured bus must reach this device.
  /// True for Raptor CAL and the GL2000. (Rule R8)
  final bool mustReceiveAllSignals;

  /// GNSS with dual antenna → true heading + slip angle + pitch/roll + yaw,
  /// valid even at rest. Single antenna cannot do slip/low-speed heading. (Rule R4)
  final bool dualAntenna;

  /// Site(s) where this unit physically lives. Defaults to NATRAX — every item
  /// currently in the catalog is NATRAX gear. Hyderabad entries are added by
  /// tagging an instrument with [InstrumentSite.hyderabad]; a unit present at
  /// both sites carries both.
  final Set<InstrumentSite> sites;

  const Instrument({
    required this.id,
    required this.name,
    required this.brand,
    required this.category,
    required this.supportedProtocols,
    required this.supportsCAnFD,
    required this.channelCount,
    required this.description,
    this.status = InstrumentStatus.available,
    this.quantity = 1,
    this.calibrationDueDate,
    this.notes,
    this.requiresInterface = false,
    this.mustReceiveAllSignals = false,
    this.dualAntenna = false,
    this.sites = const {InstrumentSite.natrax},
  });

  int get totalChannels =>
      channelCount.values.fold(0, (sum, c) => sum + c);

  /// CAN channels only (classic + FD) — used for channel budgeting (R5).
  int get canChannels => channelCount.entries
      .where((e) => e.key.isCan)
      .fold(0, (sum, e) => sum + e.value);

  /// True if this device is a hardware bus interface (Kvaser / VN) that
  /// software like CANoe can connect through. (R2)
  bool get isBusInterface => category == InstrumentCategory.interfaceDevice;
}


// ─── OBD Pin Definition ─────────────────────────────────────────────────────
class OBDPin {
  final int pinNumber;
  final String description;
  final BusProtocol? protocol;
  final bool isHighLine; // true = CANH, false = CANL
  final bool isPresent;

  const OBDPin({
    required this.pinNumber,
    required this.description,
    this.protocol,
    this.isHighLine = true,
    this.isPresent = true,
  });

  Map<String, dynamic> toJson() => {
        'pinNumber': pinNumber,
        'description': description,
        'protocol': protocol?.name,
        'isHighLine': isHighLine,
        'isPresent': isPresent,
      };

  factory OBDPin.fromJson(Map<String, dynamic> j) => OBDPin(
        pinNumber: (j['pinNumber'] as num?)?.toInt() ?? 0,
        description: j['description'] as String? ?? '',
        protocol: j['protocol'] == null
            ? null
            : busProtocolFromName(j['protocol'] as String?),
        isHighLine: j['isHighLine'] as bool? ?? true,
        isPresent: j['isPresent'] as bool? ?? true,
      );
}


// ─── Vehicle CAN Bus Definition ─────────────────────────────────────────────
class VehicleBus {
  final String id;
  final String name;
  final BusProtocol protocol;
  final int? obdPinHigh;
  final int? obdPinLow;
  final String? description;
  final String? dbcFile; // associated DBC (Phase 3)

  const VehicleBus({
    required this.id,
    required this.name,
    required this.protocol,
    this.obdPinHigh,
    this.obdPinLow,
    this.description,
    this.dbcFile,
  });

  bool get isCanFD => protocol == BusProtocol.canFD;

  VehicleBus copyWith({
    String? name,
    BusProtocol? protocol,
    int? obdPinHigh,
    int? obdPinLow,
    String? description,
    String? dbcFile,
    bool clearDbc = false,
  }) =>
      VehicleBus(
        id: id,
        name: name ?? this.name,
        protocol: protocol ?? this.protocol,
        obdPinHigh: obdPinHigh ?? this.obdPinHigh,
        obdPinLow: obdPinLow ?? this.obdPinLow,
        description: description ?? this.description,
        dbcFile: clearDbc ? null : (dbcFile ?? this.dbcFile),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'protocol': protocol.name,
        'obdPinHigh': obdPinHigh,
        'obdPinLow': obdPinLow,
        'description': description,
        'dbcFile': dbcFile,
      };

  factory VehicleBus.fromJson(Map<String, dynamic> j) => VehicleBus(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        protocol: busProtocolFromName(j['protocol'] as String?),
        obdPinHigh: (j['obdPinHigh'] as num?)?.toInt(),
        obdPinLow: (j['obdPinLow'] as num?)?.toInt(),
        description: j['description'] as String?,
        dbcFile: j['dbcFile'] as String?,
      );
}


// ─── Schematic Node ─────────────────────────────────────────────────────────
class SchematicNode {
  final String id;
  final String label;
  final String? sublabel;
  final InstrumentCategory nodeType;
  final String? instrumentId; // links to Instrument.id if applicable
  final SchematicSection section; // lockable grouping (base = unsectioned)
  double x; // position (fraction 0..1 of canvas width)
  double y; // position (fraction 0..1 of canvas height)

  SchematicNode({
    required this.id,
    required this.label,
    this.sublabel,
    required this.nodeType,
    this.instrumentId,
    SchematicSection? section,
    required this.x,
    required this.y,
  }) : section = section ?? sectionForInstrument(instrumentId);

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'sublabel': sublabel,
        'nodeType': nodeType.name,
        'instrumentId': instrumentId,
        'section': section.name,
        'x': x,
        'y': y,
      };

  factory SchematicNode.fromJson(Map<String, dynamic> j) => SchematicNode(
        id: j['id'] as String? ?? '',
        label: j['label'] as String? ?? '',
        sublabel: j['sublabel'] as String?,
        nodeType: instrumentCategoryFromName(j['nodeType'] as String?),
        instrumentId: j['instrumentId'] as String?,
        section: schematicSectionFromName(j['section'] as String?,
            instrumentId: j['instrumentId'] as String?),
        x: (j['x'] as num?)?.toDouble() ?? 0.5,
        y: (j['y'] as num?)?.toDouble() ?? 0.5,
      );
}


// ─── Schematic Connection ───────────────────────────────────────────────────
class SchematicConnection {
  final String fromNodeId;
  final String toNodeId;
  final String label;
  final BusProtocol protocol;
  final int? busIndex; // e.g., CAN 1, CAN 2, CAN 3

  /// The channel this wire uses on the device at each end, e.g. 'CAN 3' on
  /// the Raptor. Drawn as a small tag where the wire meets that card. Null =
  /// not numbered.
  final String? fromPort;
  final String? toPort;

  const SchematicConnection({
    required this.fromNodeId,
    required this.toNodeId,
    required this.label,
    required this.protocol,
    this.busIndex,
    this.fromPort,
    this.toPort,
  });

  Map<String, dynamic> toJson() => {
        'fromNodeId': fromNodeId,
        'toNodeId': toNodeId,
        'label': label,
        'protocol': protocol.name,
        'busIndex': busIndex,
        if (fromPort != null) 'fromPort': fromPort,
        if (toPort != null) 'toPort': toPort,
      };

  factory SchematicConnection.fromJson(Map<String, dynamic> j) =>
      SchematicConnection(
        fromNodeId: j['fromNodeId'] as String? ?? '',
        toNodeId: j['toNodeId'] as String? ?? '',
        label: j['label'] as String? ?? '',
        protocol: busProtocolFromName(j['protocol'] as String?),
        busIndex: (j['busIndex'] as num?)?.toInt(),
        fromPort: j['fromPort'] as String?,
        toPort: j['toPort'] as String?,
      );
}


// ─── Vehicle Profile ────────────────────────────────────────────────────────
class VehicleProfile {
  final String id;
  final String name;
  final String manufacturer;
  final List<VehicleBus> buses;
  final List<OBDPin> obdPinout;
  final List<SchematicNode> schematicNodes;
  final List<SchematicConnection> schematicConnections;

  const VehicleProfile({
    required this.id,
    required this.name,
    required this.manufacturer,
    required this.buses,
    required this.obdPinout,
    required this.schematicNodes,
    required this.schematicConnections,
  });

  Set<BusProtocol> get requiredProtocols =>
      buses.map((b) => b.protocol).toSet();

  /// Vehicle CAN buses only — count drives the CAN channel budget (R5).
  List<VehicleBus> get canBuses =>
      buses.where((b) => b.protocol.isCan).toList();

  bool get hasCanFD => buses.any((b) => b.isCanFD);
}


// ═══════════════════════════════════════════════════════════════════════════
//  HARDCODED DATA — real owned inventory
// ═══════════════════════════════════════════════════════════════════════════

// ─── Instrument Catalog ─────────────────────────────────────────────────────
final List<Instrument> instrumentCatalog = [
  // ── Vector GL2000 — the primary standalone data logger (classic CAN ONLY) ──
  Instrument(
    id: 'gl2000',
    name: 'GL2000 ("GLM")',
    brand: 'Vector',
    category: InstrumentCategory.logger,
    supportedProtocols: {BusProtocol.can2A, BusProtocol.can2B, BusProtocol.lin},
    supportsCAnFD: false,
    channelCount: {BusProtocol.can2A: 4, BusProtocol.lin: 2},
    description:
        'Primary standalone data logger. Classic CAN 2.0 + LIN, up to 4 CAN channels. '
        'NO CAN FD — this is the key limitation: on an FD bus the GL2000 cannot log.',
    status: InstrumentStatus.inUse,
    quantity: 1,
    mustReceiveAllSignals: true,
    notes: 'Backbone: every captured bus must also reach the GL2000 (R8). '
        'Classic CAN only → FD buses must be logged elsewhere (Raptor/CANoe).',
  ),

  // ── Kvaser interface (flashes the Raptor ECUs) ──
  Instrument(
    id: 'kvaser',
    name: 'Kvaser Interface',
    brand: 'Kvaser',
    category: InstrumentCategory.interfaceDevice,
    supportedProtocols: {BusProtocol.can2A, BusProtocol.can2B},
    supportsCAnFD: false,
    channelCount: {BusProtocol.can2A: 1},
    description:
        'USB CAN interface used to FLASH the Raptor ECUs — that is its one main function. '
        'Not part of the live vehicle capture path.',
    status: InstrumentStatus.available,
    quantity: 1,
    notes: 'Primary role: flashing Raptor ECU firmware (Calibration). ⚠ Confirm exact model.',
  ),

  // ── New Eagle Raptor CAL — rapid-proto controller (CAN + CAN FD) ──
  Instrument(
    id: 'raptor_cal',
    name: 'Raptor CAL (RCM80)',
    brand: 'New Eagle',
    category: InstrumentCategory.ecu,
    supportedProtocols: {
      BusProtocol.can2A,
      BusProtocol.can2B,
      BusProtocol.canFD,
      BusProtocol.analog,
      BusProtocol.digitalIO,
    },
    supportsCAnFD: true,
    channelCount: {BusProtocol.canFD: 4, BusProtocol.analog: 8, BusProtocol.digitalIO: 8},
    description:
        'Rapid-prototyping controller running the SightLine tire-intelligence models '
        '(AQD, Leak Detection, Dynamic Friction, Dynamic Load) → output to the Display. '
        'Vehicle CAN feeds it here. 4 CAN/CAN FD, 8 analog, 8 DIO.',
    status: InstrumentStatus.inUse,
    quantity: 1,
    mustReceiveAllSignals: true,
    notes: 'MANDATORY for Validation (models run here → Display). OPTIONAL for Calibration. '
        'Flashed via Kvaser. Connector J2 (Black Key): 64319211.',
  ),

  // ── Vector CANoe — PC software for storage / analysis ──
  Instrument(
    id: 'canoe',
    name: 'CANoe',
    brand: 'Vector',
    category: InstrumentCategory.software,
    supportedProtocols: {
      BusProtocol.can2A,
      BusProtocol.can2B,
      BusProtocol.canFD,
      BusProtocol.lin,
    },
    supportsCAnFD: true,
    channelCount: {},
    description:
        'PC software used to store and analyse VBOX/IMU data streams and logged CAN data.',
    status: InstrumentStatus.available,
    quantity: 1,
    notes: 'Stores VBOX 3i data alongside the GL2000.',
  ),

  // ── Racelogic VBOX 3i Dual Antenna — standalone GNSS (slip angle, heading) ──
  Instrument(
    id: 'vbox_3i_dual',
    name: 'VBOX 3i Dual Antenna',
    brand: 'Racelogic',
    category: InstrumentCategory.sensor,
    supportedProtocols: {BusProtocol.gpsGnss, BusProtocol.can2A, BusProtocol.analog},
    supportsCAnFD: false,
    channelCount: {BusProtocol.gpsGnss: 1, BusProtocol.can2A: 2, BusProtocol.analog: 4},
    description:
        'Standalone 100 Hz GPS+GLONASS unit. Dual antenna → TRUE heading + slip angle + '
        'pitch/roll + yaw rate, valid even at rest. Gets IMU values; is NOT fed any '
        'vehicle CAN. Its data is stored in the GL2000 and CANoe.',
    status: InstrumentStatus.inUse,
    quantity: 1,
    dualAntenna: true,
    notes: 'Separate entity: IMU → VBOX → GL2000 / CANoe (PC). No vehicle CAN input.',
  ),

  // ── Racelogic IMU (integrated with VBOX 3i) ──
  Instrument(
    id: 'imu',
    name: 'IMU',
    brand: 'Racelogic',
    category: InstrumentCategory.sensor,
    supportedProtocols: {BusProtocol.imu, BusProtocol.can2A},
    supportsCAnFD: false,
    channelCount: {BusProtocol.imu: 1},
    description:
        'Inertial measurement unit, Kalman-fused with the VBOX 3i to improve slip/attitude '
        'accuracy and bridge GNSS dropouts.',
    status: InstrumentStatus.inUse,
    quantity: 1,
    notes: '⚠ Confirm model (e.g. Racelogic IMU04). Integrated with VBOX 3i.',
  ),

  // ── Setup components (vehicle-specific accessories) ──
  Instrument(
    id: 'huf_receiver',
    name: 'HUF Receiver',
    brand: 'HUF',
    category: InstrumentCategory.receiver,
    supportedProtocols: {BusProtocol.can2A},
    supportsCAnFD: false,
    channelCount: {BusProtocol.can2A: 1},
    description: 'TPMS receiver → tire pressure/temperature over CAN (TMS_CAN).',
    status: InstrumentStatus.inUse,
    quantity: 1,
    notes: 'Tire-intelligence accessory. Feeds the Raptor CAL and the GL2000 (TMS_CAN).',
  ),
  Instrument(
    id: 'display_uiux',
    name: 'Display UI/UX',
    brand: 'Custom',
    category: InstrumentCategory.display,
    supportedProtocols: {BusProtocol.can2A},
    supportsCAnFD: false,
    channelCount: {BusProtocol.can2A: 1},
    description: 'Custom display for real-time visualization. Fed by the Raptor CAL.',
    status: InstrumentStatus.inUse,
    quantity: 1,
  ),
  Instrument(
    id: 'power_breakout',
    name: 'Power Breakout Bar',
    brand: 'Custom',
    category: InstrumentCategory.power,
    supportedProtocols: {},
    supportsCAnFD: false,
    channelCount: {},
    description: 'Fused power distribution for the instrumentation backbone.',
    status: InstrumentStatus.inUse,
    quantity: 1,
    notes: 'Provides fused power to GL2000, Raptor CAL, HUF, Display, VBOX.',
  ),
];


// ─── Example Vehicle: TATA BETA (EV) ────────────────────────────────────────
// Demonstrates the fixed parallel backbone (every bus → GL2000 AND Raptor CAL).
// Both logged CAN buses are classic CAN 2.0. ADAS (pins 2/10, also classic
// CAN) is on the connector but not logged — dropped from the setup on
// request, 8 Dec 2026 — so it stays in the pinout only.
const List<OBDPin> tataBetaOBDPinout = [
  OBDPin(pinNumber: 1,  description: 'Ignition'),
  OBDPin(pinNumber: 2,  description: 'ADAS CANH',        protocol: BusProtocol.can2A, isHighLine: true),
  OBDPin(pinNumber: 3,  description: 'EV CANH',          protocol: BusProtocol.can2A, isHighLine: true),
  OBDPin(pinNumber: 4,  description: 'Chassis Ground'),
  OBDPin(pinNumber: 5,  description: 'Signal Ground'),
  OBDPin(pinNumber: 6,  description: 'Diagnostics CANH', protocol: BusProtocol.can2A, isHighLine: true),
  OBDPin(pinNumber: 7,  description: 'PT_CAN H',         protocol: BusProtocol.can2A, isHighLine: true),
  OBDPin(pinNumber: 8,  description: 'Body CANH',        protocol: BusProtocol.can2A, isHighLine: true),
  OBDPin(pinNumber: 9,  description: 'Body CANL',        protocol: BusProtocol.can2A, isHighLine: false),
  OBDPin(pinNumber: 10, description: 'ADAS CANL',        protocol: BusProtocol.can2A, isHighLine: false),
  OBDPin(pinNumber: 11, description: 'EV CANL',          protocol: BusProtocol.can2A, isHighLine: false),
  OBDPin(pinNumber: 12, description: 'BCM LIN2 (Sunroof)', protocol: BusProtocol.lin),
  OBDPin(pinNumber: 13, description: 'BCM LIN1 (PDC)',   protocol: BusProtocol.lin),
  OBDPin(pinNumber: 14, description: 'Diagnostics CANL', protocol: BusProtocol.can2A, isHighLine: false),
  OBDPin(pinNumber: 15, description: 'PT_CAN L',         protocol: BusProtocol.can2A, isHighLine: false),
  OBDPin(pinNumber: 16, description: 'Battery Positive'),
];

final VehicleProfile tataBetaProfile = VehicleProfile(
  id: 'tata_beta',
  name: 'TATA BETA (EV)',
  manufacturer: 'Tata Motors',
  buses: const [
    VehicleBus(id: 'pt_can',   name: 'PT CAN',   protocol: BusProtocol.can2A, obdPinHigh: 7, obdPinLow: 15, description: 'Powertrain'),
    VehicleBus(id: 'body_can', name: 'Body CAN', protocol: BusProtocol.can2A, obdPinHigh: 8, obdPinLow: 9,  description: 'Body electronics'),
  ],
  obdPinout: tataBetaOBDPinout,
  // The schematic's "Tidy" action restores these positions by node id.
  // y is the node's height in its column (0 = top, 1 = bottom); the screen
  // takes it from here for every node id this template knows. Chosen so the
  // wiring reads in bands (test/schematic_router_test.dart checks no wire
  // runs through a card and which wires cross):
  //   • top: the car's 12 V into the distribution box (top right), which
  //     feeds the HUF in one straight line over the Raptor, the Display
  //     below it, and both loggers down the lane beside them;
  //   • middle: PT CAN and Body CAN run straight across the empty sensor
  //     column and split into the Raptor and the GL2000, with the HUF's
  //     TMS_CAN;
  //   • bottom: the VBOX on its own CAN into the GL2000, its own battery
  //     below it.
  // The Raptor, the GL2000 and the OBD list their channels inside their
  // cards; the Display and the VBOX are moved level with their channel's
  // row, so their wires are straight.
  //
  // A reviewer's notes (9 Dec 2026): PT CAN / Body CAN rather than CAN 1 /
  // CAN 2 on the vehicle side; the GL2000's channels named; power wires
  // drawn; the Kvaser (not always connected) and the IMU (not needed) off
  // the schematic — both stay in the instrument list. CANoe is off it too
  // (8 Dec 2026). The owner the same evening: one common distribution box,
  // 12 V from the car, powers everything except the VBOX, which has its own
  // battery; and 120 Ω on every CAN line, starting at the vehicle OBD. On
  // 10 Dec 2026: one side only, at the end the line starts from.
  schematicNodes: [
    // ── Vehicle, buses ──
    // Its CAN pins are its channels (pinout above): PT CAN 7/15, Body 8/9.
    SchematicNode(id: 'obd_port', label: 'Vehicle OBD', sublabel: 'TATA BETA', nodeType: InstrumentCategory.connector, x: 0.06, y: 0.44),
    SchematicNode(id: 'can1_bus', label: 'PT CAN',   sublabel: 'CAN 2.0', nodeType: InstrumentCategory.connector, x: 0.19, y: 0.33),
    SchematicNode(id: 'can2_bus', label: 'Body CAN', sublabel: 'CAN 2.0', nodeType: InstrumentCategory.connector, x: 0.19, y: 0.55),
    // ── Loggers / ECU: Raptor above, GL2000 below ──
    SchematicNode(id: 'raptor', label: 'Raptor CAL', sublabel: 'Models', nodeType: InstrumentCategory.ecu, instrumentId: 'raptor_cal', x: 0.46, y: 0.36),
    SchematicNode(id: 'gl2000', label: 'GL2000', sublabel: 'Logger', nodeType: InstrumentCategory.logger, instrumentId: 'gl2000', x: 0.44, y: 0.67),
    // ── Sensors: TPMS above the bus band (level with the distribution box,
    //    so its power line is straight), the VBOX below it ──
    SchematicNode(id: 'huf', label: 'HUF', sublabel: 'TPMS', nodeType: InstrumentCategory.receiver, instrumentId: 'huf_receiver', x: 0.30, y: 0.225),
    SchematicNode(id: 'vbox', label: 'VBOX 3i', sublabel: 'Dual Antenna', nodeType: InstrumentCategory.sensor, instrumentId: 'vbox_3i_dual', x: 0.30, y: 0.72),
    SchematicNode(id: 'vbox_power', label: 'VBOX Battery', sublabel: 'Own power, not PDB', nodeType: InstrumentCategory.power, x: 0.30, y: 0.90),
    // ── Power, then the Display level with the Raptor that drives it ──
    SchematicNode(id: 'car_12v', label: 'Car 12 V', sublabel: 'From the vehicle', nodeType: InstrumentCategory.power, x: 0.74, y: 0.07),
    SchematicNode(id: 'power_bar', label: 'Power Distribution', sublabel: 'PDB · common 12 V', nodeType: InstrumentCategory.power, instrumentId: 'power_breakout', x: 0.74, y: 0.225),
    SchematicNode(id: 'display', label: 'Display', sublabel: 'UI/UX', nodeType: InstrumentCategory.display, instrumentId: 'display_uiux', x: 0.74, y: 0.40),
  ],
  schematicConnections: [
    // OBD → buses, on its CAN pins
    SchematicConnection(fromNodeId: 'obd_port', toNodeId: 'can1_bus', label: 'PT CAN',   protocol: BusProtocol.can2A, busIndex: 1, fromPort: 'Pin 7/15'),
    SchematicConnection(fromNodeId: 'obd_port', toNodeId: 'can2_bus', label: 'Body CAN', protocol: BusProtocol.can2A, busIndex: 2, fromPort: 'Pin 8/9'),
    // Parallel backbone (R8): every bus → GL2000 AND Raptor CAL.
    // Raptor CAN channels (Dhrupad, 8 Dec 2026): CAN 1 = PT CAN in, and also
    // its output CAN; CAN 2 = the HUF; CAN 3 = the Display; CAN 4 = Body CAN.
    // GL2000 channels (confirmed by the owner, 9 Dec 2026): CAN 1 = PT
    // CAN, CAN 2 = Body CAN, CAN 3 = TMS_CAN, CAN 4 = the VBOX.
    SchematicConnection(fromNodeId: 'can1_bus', toNodeId: 'gl2000', label: 'PT CAN', protocol: BusProtocol.can2A, busIndex: 1, toPort: 'CAN 1'),
    SchematicConnection(fromNodeId: 'can1_bus', toNodeId: 'raptor', label: 'PT CAN', protocol: BusProtocol.can2A, busIndex: 1, toPort: 'CAN 1'),
    SchematicConnection(fromNodeId: 'can2_bus', toNodeId: 'gl2000', label: 'Body CAN', protocol: BusProtocol.can2A, busIndex: 2, toPort: 'CAN 2'),
    SchematicConnection(fromNodeId: 'can2_bus', toNodeId: 'raptor', label: 'Body CAN', protocol: BusProtocol.can2A, busIndex: 2, toPort: 'CAN 4'),
    // HUF TPMS receiver: tire pressure/temperature (TMS_CAN) goes INTO the
    // Raptor, which runs the models and drives the Display, AND into the
    // GL2000 (Vector "GLM") so it is logged with the vehicle buses (Dhrupad,
    // 8 Dec 2026). Same label, so it draws as one wire that splits.
    SchematicConnection(fromNodeId: 'huf',    toNodeId: 'raptor',  label: 'TMS_CAN', protocol: BusProtocol.can2A, toPort: 'CAN 2'),
    SchematicConnection(fromNodeId: 'huf',    toNodeId: 'gl2000',  label: 'TMS_CAN', protocol: BusProtocol.can2A, toPort: 'CAN 3'),
    SchematicConnection(fromNodeId: 'raptor', toNodeId: 'display', label: 'Display CAN', protocol: BusProtocol.can2A, fromPort: 'CAN 3'),
    // The Raptor's output CAN goes to the logger on its CAN 1 — the PT CAN
    // it also listens on, hence PT CAN's colour; it reaches the GL2000's
    // CAN 1 the same way.
    SchematicConnection(fromNodeId: 'raptor', toNodeId: 'gl2000',  label: 'Output · CAN 1', protocol: BusProtocol.can2A, busIndex: 1, fromPort: 'CAN 1', toPort: 'CAN 1'),
    // The VBOX on its OWN CAN into the logger, alongside the two vehicle
    // buses rather than in parallel with them. No vehicle CAN goes in.
    SchematicConnection(fromNodeId: 'vbox', toNodeId: 'gl2000', label: 'VBOX CAN',  protocol: BusProtocol.can2A, busIndex: 4, toPort: 'CAN 4'),
    // Power (the owner, 9 Dec 2026): the car's 12 V into one common
    // distribution box, which powers everything but the VBOX; the VBOX has
    // its own battery.
    SchematicConnection(fromNodeId: 'car_12v', toNodeId: 'power_bar', label: 'Power', protocol: BusProtocol.analog),
    SchematicConnection(fromNodeId: 'power_bar', toNodeId: 'gl2000', label: 'Power', protocol: BusProtocol.analog, toPort: '12 V'),
    SchematicConnection(fromNodeId: 'power_bar', toNodeId: 'raptor', label: 'Power', protocol: BusProtocol.analog, toPort: '12 V'),
    SchematicConnection(fromNodeId: 'power_bar', toNodeId: 'huf', label: 'Power', protocol: BusProtocol.analog),
    SchematicConnection(fromNodeId: 'power_bar', toNodeId: 'display', label: 'Power', protocol: BusProtocol.analog),
    SchematicConnection(fromNodeId: 'vbox_power', toNodeId: 'vbox', label: 'Power', protocol: BusProtocol.analog),
  ],
);


// ─── All Vehicle Profiles ───────────────────────────────────────────────────
final List<VehicleProfile> allVehicleProfiles = [
  tataBetaProfile,
];
