import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'app/app.dart';
import 'core/services/local_draft_service.dart';
import 'firebase_options.dart';
import 'core/services/local_backend.dart';

@visibleForTesting
bool isInvalidQaAuthSession(FirebaseAuthException error) {
  final code = error.code.toLowerCase();
  final message = (error.message ?? '').toUpperCase();
  return code == 'invalid-user-token' ||
      code == 'user-token-expired' ||
      message.contains('INVALID_REFRESH_TOKEN');
}

Future<void> _validatePersistedQaAuthSession() async {
  final auth = FirebaseAuth.instance;
  final user = auth.currentUser;
  if (user == null) return;

  try {
    await user.getIdToken(true);
    debugPrint('[Firebase QA] Persisted Auth session verified.');
  } on FirebaseAuthException catch (error) {
    final invalid = isInvalidQaAuthSession(error);
    debugPrint(
      '[Firebase QA] Persisted Auth validation failed: '
      'code=${error.code}, invalidRefreshToken=$invalid, '
      'message=${error.message}',
    );
    if (invalid) {
      await auth.signOut();
      debugPrint('[Firebase QA] Invalid persisted Auth session cleared.');
    }
  }
}

Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (LocalBackendConfig.enabled) {
    LocalBackendConfig.validate();
    await Hive.initFlutter();
    final box = await Hive.openBox<String>(LocalBackendConfig.boxName);
    runApp(ProviderScope(overrides: [
      localDraftServiceProvider.overrideWith((ref) => LocalDraftService(
        HiveLocalDraftStore(box), files: HiveLocalDraftFileStorage(box))),
    ], child: const App()));
    return;
  }
  // Explicit, debug-only local integration switch. Normal builds keep using
  // the Firebase project configured in firebase_options.dart.
  const useFirebaseEmulators = bool.fromEnvironment('USE_FIREBASE_EMULATORS');
  if (useFirebaseEmulators && !kDebugMode) {
    throw StateError('Firebase QA emulators require a debug build.');
  }
  const firebaseEmulatorProjectId = String.fromEnvironment(
    'FIREBASE_EMULATOR_PROJECT_ID',
    defaultValue: 'demo-axiora-01',
  );
  const firebaseEmulatorHostOverride = String.fromEnvironment(
    'FIREBASE_EMULATOR_HOST',
  );
  final firebaseEmulatorHost = firebaseEmulatorHostOverride.isNotEmpty
      ? firebaseEmulatorHostOverride
      : !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? '10.0.2.2'
      : '127.0.0.1';
  final configuredOptions = DefaultFirebaseOptions.currentPlatform;
  final useLocalFirebase = kDebugMode && useFirebaseEmulators;
  if (useLocalFirebase && firebaseEmulatorProjectId != 'demo-axiora-01') {
    throw StateError('Firebase QA project ID must be demo-axiora-01.');
  }

  //lena bech na3melo initialization ll firebase
  await Firebase.initializeApp(
    options: useLocalFirebase
        ? FirebaseOptions(
            apiKey: configuredOptions.apiKey,
            appId: configuredOptions.appId,
            messagingSenderId: configuredOptions.messagingSenderId,
            projectId: firebaseEmulatorProjectId,
            storageBucket: '$firebaseEmulatorProjectId.appspot.com',
          )
        : configuredOptions,
  );

  if (useLocalFirebase) {
    await FirebaseAuth.instance.useAuthEmulator(firebaseEmulatorHost, 9099);
    FirebaseFirestore.instance.useFirestoreEmulator(firebaseEmulatorHost, 8085);
    FirebaseFunctions.instance.useFunctionsEmulator(firebaseEmulatorHost, 5001);
    FirebaseStorage.instance.useStorageEmulator(firebaseEmulatorHost, 9199);
    await _validatePersistedQaAuthSession();
  }

  // Hive: cache local mte3 drafts (offline/crash safety, Firestore yb9a source of truth)
  await Hive.initFlutter();
  await Hive.openBox<String>(constatDraftsBoxName);

  runApp(const ProviderScope(child: App()));
}
