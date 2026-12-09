// The muster's colours, one per kind, shared by the screen and its panels so
// a workshop day is the same amber in the calendar, the strip and the forms.

import '../../core/app_export.dart';
import '../../services/muster_service.dart';

const kMusterTeal = AppTheme.primary;
const kMusterAmber = Color(0xFFFFB547);
const kMusterRed = Color(0xFFFF6B6B);
const kMusterGreen = Color(0xFF4CAF50);
const kMusterMuted = Color(0xFF6B7490);
const kMusterDead = Color(0xFFB794F6);
const kMusterOther = Color(0xFF4D9FFF);
const kMusterPanel = Color(0xFF0A1025);
const kMusterField = Color(0xFF050811);
const kMusterEdge = Color(0xFF849495);

Color musterKindColour(MusterKind kind) => switch (kind) {
      MusterKind.manpower => kMusterTeal,
      MusterKind.workshop => kMusterAmber,
      MusterKind.deadweight => kMusterDead,
      MusterKind.other => kMusterOther,
    };

IconData musterKindIcon(MusterKind kind) => switch (kind) {
      MusterKind.manpower => Icons.groups,
      MusterKind.workshop => Icons.home_repair_service,
      MusterKind.deadweight => Icons.fitness_center,
      MusterKind.other => Icons.playlist_add_check,
    };
