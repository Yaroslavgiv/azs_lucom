import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'mobile and web builds do not include cloud adapters or old datasets',
    () {
      final packages = File('pubspec.lock').readAsStringSync();
      expect(
        packages,
        isNot(
          matches(
            RegExp(
              r'^  (firebase_|cloud_firestore|_flutterfire)',
              multiLine: true,
            ),
          ),
        ),
      );
      final assets = File('pubspec.yaml').readAsStringSync();
      for (final name in [
        'stations_yandex.json',
        'operational_data.json',
        'station_equipment.json',
      ]) {
        expect(assets, isNot(contains(name)));
      }
      for (final file in [
        'android/app/google-services.json',
        'ios/Runner/GoogleService-Info.plist',
        'lib/firebase_options.dart',
      ]) {
        expect(File(file).existsSync(), isFalse);
      }
      for (final file in [
        'android/settings.gradle.kts',
        'android/app/build.gradle.kts',
      ]) {
        expect(
          File(file).readAsStringSync(),
          isNot(contains('com.google.gms.google-services')),
        );
      }
    },
  );
}
