import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';
import 'screens/setup_screen.dart';
import 'store.dart';

/// Farben – bewusst zurückhaltend: ein Akzent, sonst Grau/Weiss.
class AppFarben {
  static const akzent = Color(0xFF1F4A6E);
  static const hintergrund = Color(0xFFF4F5F7);
  static const linie = Color(0xFFE3E5E8);
  static const feld = Color(0xFFF7F8FA);
  static const text = Color(0xFF1A1C1E);
  static const textLeise = Color(0xFF6B7280);
  static const ok = Color(0xFF2E7D4F);
  static const warten = Color(0xFFB26A00);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.i.load();
  runApp(const MalerRapportApp());
}

ThemeData _theme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppFarben.akzent)
      .copyWith(primary: AppFarben.akzent, surface: Colors.white);
  final radius = BorderRadius.circular(10);
  OutlineInputBorder rand(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: radius,
    borderSide: BorderSide(color: c, width: w),
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Roboto',
    colorScheme: scheme,
    scaffoldBackgroundColor: AppFarben.hintergrund,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppFarben.hintergrund,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: AppFarben.text,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppFarben.linie),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppFarben.feld,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: rand(AppFarben.linie),
      enabledBorder: rand(AppFarben.linie),
      focusedBorder: rand(AppFarben.akzent, 1.5),
      labelStyle: const TextStyle(color: AppFarben.textLeise),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: AppFarben.linie,
      space: 1,
      thickness: 1,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

class MalerRapportApp extends StatelessWidget {
  const MalerRapportApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Malerrapport',
      debugShowCheckedModeBanner: false,
      locale: const Locale('de', 'CH'),
      supportedLocales: const [Locale('de', 'CH'), Locale('de')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: _theme(),
      home: Store.i.angemeldet ? const HomeScreen() : const SetupScreen(),
    );
  }
}
