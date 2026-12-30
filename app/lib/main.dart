import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'screens/home_screen.dart';
import 'services/i18n.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting();
  await loadLanguage();
  runApp(const KinoraApp());
}

class KinoraApp extends StatelessWidget {
  const KinoraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: appLanguage,
      builder: (context, language, _) => MaterialApp(
        title: 'Kinora',
        debugShowCheckedModeBanner: false,
        theme: kinoraTheme(Brightness.light),
        darkTheme: kinoraTheme(Brightness.dark),
        // Urdu also turns the layout around, right to left.
        locale: Locale(language),
        supportedLocales: const [Locale('en'), Locale('ur')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const HomeScreen(),
      ),
    );
  }
}
