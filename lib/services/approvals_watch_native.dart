// A phone notification for the owner when the technician sends an entry
// (9 Dec 2026). TrackLog Admin checks in the background every 15 minutes, the
// shortest period Android's WorkManager allows; Android may stretch it when
// the phone is saving battery. No server and no Firebase: the check is the
// same read the Approvals badge does, with the owner's own sign-in.
//
// One sign-in, two isolates. Supabase replaces the refresh token on every
// refresh, and an old one used again signs the account out. So while the
// app's own isolate is alive, the background isolate never touches the
// sign-in: it asks the app's isolate (found through IsolateNameServer) to run
// the check with its session. Only when the app is not running at all does
// the background isolate start Supabase itself, from the session the app
// saved on the phone; the app reads that saved session when it next starts.
//
// The field app (lib/main_field.dart) never starts this: start() is called
// from AppScaffold, and only for accounts that can write.

import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import 'notification_service_native.dart';
import 'supabase_service.dart';

const _kTask = 'tracklog-approvals-check';
const _kPortName = 'tracklog_approvals_app_isolate';
const _kSeenKey = 'tracklog_approvals_notified_v1';

@pragma('vm:entry-point')
void approvalsWatchDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      final app = IsolateNameServer.lookupPortByName(_kPortName);
      if (app != null) {
        // The app's isolate answers at once, then runs the check itself.
        final reply = ReceivePort();
        app.send(reply.sendPort);
        final alive = await reply.first.timeout(const Duration(seconds: 10), onTimeout: () => false);
        reply.close();
        if (alive == true) return true;
        // No answer: the name outlived the app's isolate (Android keeps the
        // process after the app closes). Nobody else holds the sign-in now.
        IsolateNameServer.removePortNameMapping(_kPortName);
      }
      var started = false;
      try {
        Supabase.instance.client;
        started = true;
      } catch (_) {}
      if (!started) {
        await Supabase.initialize(
          url: SupabaseService.supabaseUrl,
          anonKey: SupabaseService.supabaseAnonKey,
          authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
        );
      }
      await ApprovalsWatch.checkNow();
    } catch (e) {
      debugPrint('Approvals check (background) failed: $e');
    }
    // Always "done": a failed check is simply tried again in 15 minutes.
    return true;
  });
}

class ApprovalsWatch {
  ApprovalsWatch._();

  static ReceivePort? _port;
  static bool _registered = false;

  /// Starts the 15-minute check on Android. Safe to call more than once.
  static Future<void> start() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _listen();
    if (_registered) return;
    _registered = true;
    try {
      // Asks for the notification permission (Android 13+) while there is a
      // screen to ask from.
      await NotificationServiceImpl().initialize();
      await Workmanager().initialize(approvalsWatchDispatcher);
      await Workmanager().registerPeriodicTask(
        _kTask,
        _kTask,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } catch (e) {
      _registered = false;
      debugPrint('Approvals check could not be scheduled: $e');
    }
  }

  /// The app's isolate answers the background isolate's call, so the check
  /// uses this isolate's sign-in and the background never refreshes it.
  static void _listen() {
    if (_port != null) return;
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_kPortName);
    IsolateNameServer.registerPortWithName(port.sendPort, _kPortName);
    _port = port;
    port.listen((msg) async {
      if (msg is SendPort) msg.send(true);
      try {
        await checkNow();
      } catch (e) {
        debugPrint('Approvals check (app) failed: $e');
      }
    });
  }

  /// Reads the waiting entries and notifies about any not notified before.
  /// The list of notified ids is replaced by the ids still waiting, so it
  /// never grows and each entry notifies once.
  static Future<void> checkNow() async {
    final db = Supabase.instance.client;
    if (db.auth.currentUser == null) return; // signed out: nothing to check
    // Each isolate refreshes only a sign-in no other live isolate holds (see
    // the top of this file). Concurrent calls within one isolate share one
    // refresh in the auth client.
    if (db.auth.currentSession?.isExpired ?? false) await db.auth.refreshSession();
    final rows = await db
        .from('field_submissions')
        .select('id, entry_date, project_name, submitted_name, submitted_email')
        .eq('status', 'pending')
        .order('submitted_at', ascending: false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // the other isolate may have written it
    final seen = (prefs.getStringList(_kSeenKey) ?? const <String>[]).toSet();
    final ids = [for (final r in rows) '${r['id']}'];
    final fresh = [for (final r in rows) if (!seen.contains('${r['id']}')) r];
    await prefs.setStringList(_kSeenKey, ids);
    if (fresh.isEmpty) return;

    final latest = fresh.first;
    final who = '${latest['submitted_name'] ?? ''}'.trim().isNotEmpty
        ? '${latest['submitted_name']}'.trim()
        : '${latest['submitted_email'] ?? 'the technician'}';
    final day = DateTime.tryParse('${latest['entry_date']}');
    final dayText = day == null ? '' : '${DateFormat('d MMM').format(day)} · ';
    final project = '${latest['project_name'] ?? ''}'.trim();
    final n = ids.length;
    await _show(
      title: 'TrackLog · $n field ${n == 1 ? 'entry' : 'entries'} waiting',
      body: '$dayText${project.isEmpty ? '' : '$project · '}from $who. '
          'Open Approvals to check the cost and approve.',
    );
  }

  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _pluginReady = false;

  static Future<void> _show({required String title, required String body}) async {
    if (!_pluginReady) {
      // No permission request here: the background has no screen to ask
      // from. start() asked already, in the app.
      await _plugin.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ));
      _pluginReady = true;
    }
    await _plugin.show(
      40,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'tracklog_approvals_channel',
          'Approvals',
          channelDescription: 'Field-app entries waiting for your approval',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          color: Color(0xFFFFB547),
        ),
      ),
    );
  }
}
