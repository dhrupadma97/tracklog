// TrackLog Field: the technician's app (the user APK).
//
//   flutter build apk -t lib/main_field.dart
//
// Starts Supabase and the session keep-alive, then the field app. Nothing
// from the main app's router or screens is imported, so the APK carries
// only what the technician uses.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'presentation/field_app/field_app.dart';
import 'services/session_keepalive.dart';
import 'services/supabase_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await SupabaseService.initialize();
  } catch (e) {
    // The app still opens; sign-in will say there is no signal.
    debugPrint('Failed to initialize Supabase: $e');
  }

  // Renews the sign-in when the phone wakes the app after a long gap, so
  // the first send of the morning is not refused for an expired token.
  SessionKeepalive.instance.start();

  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  runApp(const FieldApp());
}
