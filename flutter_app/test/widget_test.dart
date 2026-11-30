import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:training_logger/app.dart';
import 'package:training_logger/database/database.dart';
import 'package:training_logger/providers/app_providers.dart';
import 'package:training_logger/providers/backup_provider.dart';
import 'package:training_logger/providers/load_settings_provider.dart';
import 'package:training_logger/providers/theme_provider.dart';
import 'package:training_logger/update/app_update.dart';
import 'package:training_logger/utils/format_utils.dart';

/// Starting the app is the one path nothing else covers: the provider
/// overrides `main()` installs are only wrong at runtime.
void main() {
  late AppDatabase db;
  late SharedPreferences prefs;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues({'theme_index': 2});
    prefs = await SharedPreferences.getInstance();
  });
  tearDown(() => db.close());

  testWidgets('the app starts on the day view with its bottom nav',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        prefsProvider.overrideWithValue(prefs),
        themeIndexProvider.overrideWith(() => ThemeNotifier(2, prefs)),
        loadSettingsProvider.overrideWith(
            () => LoadSettingsNotifier(LoadSettings.fromPrefs(prefs), prefs)),
      ],
      child: const TrainingLoggerApp(),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Exercises'), findsOneWidget);
    // The day the app opens on is today, which the nav bar shows as the
    // selected destination.
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the day view has a Settings button, and fits a narrow phone',
      (tester) async {
    final day = DateTime.now().subtract(const Duration(days: 6));
    await db.insertSet(WorkoutSetsCompanion.insert(
      categoryId: await db.insertOrGetCategory('Dead Hang'),
      dateStr:    dateStrFrom(day),
      timestamp:  day.millisecondsSinceEpoch,
      reps:       const Value(5),
    ));
    tester.view.physicalSize     = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        prefsProvider.overrideWithValue(prefs),
        themeIndexProvider.overrideWith(() => ThemeNotifier(2, prefs)),
        loadSettingsProvider.overrideWith(
            () => LoadSettingsNotifier(LoadSettings.fromPrefs(prefs), prefs)),
        thisBuildProvider.overrideWith(
            (ref) async => (version: '1.8.1', installs: true)),
      ],
      child: const TrainingLoggerApp(),
    ));
    await tester.pumpAndSettle();

    // The widest the row gets: a date's label, and the More menu a day with
    // sets brings. A layout overflow would fail the test.
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
    }
    expect(find.byTooltip('More'), findsOneWidget);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Export backup'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
