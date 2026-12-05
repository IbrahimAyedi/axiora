// Local QA test entry point only; normal launcher always builds lib/main.dart.
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:smart_constat/bootstrap.dart';

Future<void> main() async {
  if (!kDebugMode ||
      !const bool.fromEnvironment('USE_FIREBASE_EMULATORS') ||
      const String.fromEnvironment('FIREBASE_EMULATOR_PROJECT_ID') !=
          'demo-axiora-01') {
    throw StateError('This smoke entry point permits local QA only.');
  }
  try {
    await bootstrap();
    if (Firebase.app().options.projectId != 'demo-axiora-01') {
      throw StateError('Unexpected Firebase project.');
    }
    await FirebaseAuth.instance
        .signInWithEmailAndPassword(
          email: 'qa-driver@axiora.test',
          password: '123456',
        )
        .timeout(const Duration(seconds: 30));
    final user = FirebaseAuth.instance.currentUser!;
    if (!user.emailVerified) throw StateError('QA user is not verified.');
    final profile = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 30));
    if (profile.data()?['role'] != 'user') {
      throw StateError('QA user role/profile did not load.');
    }
    debugPrint(
      'AXIORA_PFA_ANDROID_SMOKE AUTH=PASS FIRESTORE=PASS PROJECT=demo-axiora-01',
    );
    // Allow normal reactive routing/session hydration to display the application.
    await Future<void>.delayed(const Duration(seconds: 5));
    debugPrint('AXIORA_PFA_ANDROID_SMOKE APP_LOADED');
  } catch (_) {
    debugPrint('AXIORA_PFA_ANDROID_SMOKE FAIL');
    rethrow;
  }
}
