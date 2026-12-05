// Firebase SDK configuration for axiora-01.
// Android values: android/app/google-services.json.
// Web values: registered Axiora Admin SDK config supplied by the project owner.
// ignore_for_file: type=lint
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.windows:
        return web;
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
      case TargetPlatform.linux:
        throw UnsupportedError(
          'Firebase for this platform has not been registered for axiora-01. '
          'Register the app and run FlutterFire configuration before using it.',
        );
      default:
        throw UnsupportedError('Firebase is not configured for this platform.');
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyA3zGh9iYrUnL9t7ddNgcsATK-Pqnx1CKE',
    appId: '1:210003807293:web:23f7ece6a16857bf41ae54',
    messagingSenderId: '210003807293',
    projectId: 'axiora-01',
    authDomain: 'axiora-01.firebaseapp.com',
    storageBucket: 'axiora-01.firebasestorage.app',
    measurementId: 'G-QMQYH28RSJ',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDb2k3XWJCIUFMkriKeKngQobI-Fzop0ik',
    appId: '1:210003807293:android:daa176273f4a956541ae54',
    messagingSenderId: '210003807293',
    projectId: 'axiora-01',
    storageBucket: 'axiora-01.firebasestorage.app',
  );
}
