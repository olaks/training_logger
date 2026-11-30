import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:training_logger/database/database.dart';
import 'package:training_logger/providers/app_providers.dart';
import 'package:training_logger/providers/backup_provider.dart';
import 'package:training_logger/providers/theme_provider.dart';
import 'package:training_logger/screens/settings/settings_screen.dart';
import 'package:training_logger/update/app_update.dart';

/// Stands in for GitHub and the installer: answers with [build] and
/// [release] (or throws [error]), and records what it was asked to do.
class FakeUpdater implements Updater {
  ThisBuild build;
  Release   release;
  Object?   error;
  final installed = <Release>[];
  final opened    = <Uri>[];

  FakeUpdater({
    this.build   = (version: '1.8.1', installs: true),
    Release? release,
  }) : release = release ?? fakeRelease('1.8.1');

  @override
  Future<ThisBuild> thisBuild() async => build;

  @override
  Future<Release> latest() async {
    if (error != null) throw error!;
    return release;
  }

  @override
  Future<void> install(Release release, void Function(double? done) progress) async {
    progress(0.5);
    installed.add(release);
  }

  @override
  Future<void> openPage(Uri page) async => opened.add(page);
}

/// A release of [version], with an APK unless [apk] is false.
Release fakeRelease(String version, {bool apk = true}) => (
  version: version,
  page:    Uri.parse('https://github.com/olaks/training_logger/releases/tag/v$version'),
  apk:     apk ? Uri.parse('https://example.com/training-logger-v$version.apk') : null,
);

/// Check for updates: reading GitHub's answer, comparing versions, and the
/// Settings tile over a fake GitHub and installer.
void main() {
  group('isNewer', () {
    test('compares by numbers, not as text', () {
      expect(isNewer('1.10.0', '1.9.2'), isTrue);
      expect(isNewer('1.2.1',  '1.2.0'), isTrue);
      expect(isNewer('2.0.0',  '1.99.99'), isTrue);
      expect(isNewer('1.2.0',  '1.2.0'), isFalse);
      expect(isNewer('1.1.3',  '1.2.0'), isFalse);
    });

    test('a missing part is a zero, and a suffix does not count', () {
      expect(isNewer('1.2',    '1.2.0'), isFalse);
      expect(isNewer('1.2.1',  '1.2'),   isTrue);
      expect(isNewer('1.2.0',  '1.2.0-preview'), isFalse);
      expect(isNewer('1.2.1',  '1.2.0-preview'), isTrue);
      expect(isNewer('1.2.0+7', '1.2.0+6'), isFalse);
    });
  });

  group('parseRelease', () {
    const body = '''
      {"tag_name": "v1.3.0",
       "html_url": "https://github.com/olaks/training_logger/releases/tag/v1.3.0",
       "assets": [
         {"name": "training-logger-linux-v1.3.0.zip",
          "browser_download_url": "https://example.com/linux.zip"},
         {"name": "training-logger-v1.3.0.apk",
          "browser_download_url": "https://example.com/app.apk"}]}''';

    test('takes the version from the tag, and the APK among the assets', () {
      final r = parseRelease(body);
      expect(r.version, '1.3.0');
      expect(r.page.toString(),
          'https://github.com/olaks/training_logger/releases/tag/v1.3.0');
      expect(r.apk.toString(), 'https://example.com/app.apk');
    });

    test('a release without an APK has none', () {
      final r = parseRelease(
          '{"tag_name": "1.3.0", "html_url": "https://x", "assets": []}');
      expect(r.version, '1.3.0');
      expect(r.apk, isNull);
    });
  });

  group('Settings', () {
    late AppDatabase       db;
    late SharedPreferences prefs;
    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });
    tearDown(() => db.close());

    /// [testWidgets], with the tree torn down after the body so drift's
    /// stream-close timer runs.
    void testApp(String description, Future<void> Function(WidgetTester) body) =>
        testWidgets(description, (tester) async {
          try {
            await body(tester);
          } finally {
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(milliseconds: 1));
          }
        });

    final tile = find.byKey(const ValueKey('check-for-updates'));
    final offer = find.byKey(const ValueKey('update-available'));

    Future<void> check(WidgetTester tester, FakeUpdater updater) async {
      tester.view.physicalSize     = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          prefsProvider.overrideWithValue(prefs),
          themeIndexProvider.overrideWith(() => ThemeNotifier(0, prefs)),
          updaterProvider.overrideWithValue(updater),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      expect(find.text('Version ${updater.build.version}'), findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    testApp('on the latest version it says so and offers nothing',
        (tester) async {
      final updater = FakeUpdater();
      await check(tester, updater);
      expect(find.text('Version 1.8.1 is the latest'), findsOneWidget);
      expect(offer, findsNothing);
    });

    testApp('a newer release is downloaded and installed on Update',
        (tester) async {
      final updater = FakeUpdater(release: fakeRelease('1.9.0'));
      await check(tester, updater);
      expect(find.text('Version 1.9.0 is available'), findsOneWidget);
      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();
      expect(updater.installed.single.version, '1.9.0');
      expect(find.text('Updating'), findsNothing);
      expect(updater.opened, isEmpty);
    });

    testApp('Later leaves it be', (tester) async {
      final updater = FakeUpdater(release: fakeRelease('1.9.0'));
      await check(tester, updater);
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(offer, findsNothing);
      expect(updater.installed, isEmpty);
    });

    testApp('a build that cannot install over itself opens the release page',
        (tester) async {
      final updater = FakeUpdater(
        build:   (version: '1.8.1', installs: false),
        release: fakeRelease('1.9.0'),
      );
      await check(tester, updater);
      await tester.tap(find.text('Open release page'));
      await tester.pumpAndSettle();
      expect(updater.opened.single, fakeRelease('1.9.0').page);
      expect(updater.installed, isEmpty);
    });

    testApp('a release without an APK opens its page', (tester) async {
      final updater = FakeUpdater(release: fakeRelease('1.9.0', apk: false));
      await check(tester, updater);
      await tester.tap(find.text('Open release page'));
      await tester.pumpAndSettle();
      expect(updater.opened, hasLength(1));
    });

    testApp('no connection says the check failed', (tester) async {
      final updater = FakeUpdater()..error = Exception('no network');
      await check(tester, updater);
      expect(find.textContaining("Couldn't check for updates"), findsOneWidget);
      expect(offer, findsNothing);
    });
  });
}
