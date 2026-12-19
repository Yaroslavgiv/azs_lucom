import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/bootstrap.dart';
import 'firebase_options.dart';
import 'features/backend_auth/backend_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (const bool.fromEnvironment('AZS_BACKEND_MODE')) {
    runApp(const ProviderScope(child: BackendApp()));
    return;
  }
  await dotenv.load(fileName: '.env', isOptional: true);
  await configureLocalDatabase();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const ProviderScope(child: AzsApp()));
}
