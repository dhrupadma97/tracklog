// A boot smoke test for the real app.
//
// It pumps MyApp and follows the signed-out path from the splash screen through
// to login, exercising the router redirect, the theme and Sizer on the way.
// Booting reaches for Supabase, shared preferences and secure storage, none of
// which exist in a VM test, so setUpAll stubs each with the least that lets the
// boot path run.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:tracklog/main.dart';
import 'package:tracklog/presentation/login_screen/login_screen.dart';
import 'package:tracklog/presentation/splash_screen/splash_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Fonts are fetched over the network on first use, which a test cannot do.
    // Fall back to the bundled font rather than logging a failed fetch.
    GoogleFonts.config.allowRuntimeFetching = false;

    // Supabase always backs its PKCE store with shared preferences, whatever
    // else it is told to use for the session itself.
    SharedPreferences.setMockInitialValues({});

    // LoginScreen reads the biometric setting from initState, and
    // BiometricService.isEnabled() hits secure storage without a try/catch.
    FlutterSecureStorage.setMockInitialValues({});

    // A dummy project, so the test can never reach the real one. EmptyLocalStorage
    // stops auth from restoring a session — which is what makes the app boot
    // signed out — and autoRefreshToken off leaves no timer pending at the end.
    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
      ),
    );
  });

  testWidgets('boots to the splash screen, then routes to login when signed out',
      (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();

    expect(find.byType(SplashScreen), findsOneWidget);

    // The splash holds for 2.4s before routing. Step past it by hand rather than
    // with pumpAndSettle: the login screen runs a looping background animation,
    // so the tree never goes quiet.
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
