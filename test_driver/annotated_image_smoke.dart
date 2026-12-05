import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/widgets/auth_aware_image.dart';
import 'package:smart_constat/firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const resultUrl = String.fromEnvironment('ANNOTATED_RESULT_URL');
  if (resultUrl.isEmpty) throw StateError('ANNOTATED_RESULT_URL is required.');

  final configured = DefaultFirebaseOptions.currentPlatform;
  await Firebase.initializeApp(
    options: FirebaseOptions(
      apiKey: configured.apiKey,
      appId: configured.appId,
      messagingSenderId: configured.messagingSenderId,
      projectId: 'demo-axiora-01',
      storageBucket: 'demo-axiora-01.appspot.com',
    ),
  );
  await FirebaseAuth.instance.useAuthEmulator('10.0.2.2', 9099);

  final user =
      FirebaseAuth.instance.currentUser ??
      await FirebaseAuth.instance
          .authStateChanges()
          .firstWhere((candidate) => candidate != null)
          .timeout(const Duration(seconds: 10));
  final tokenAvailable = (await user!.getIdToken(true))?.isNotEmpty == true;
  final configuredDamageBaseUrl = await ApiConfig.damageBaseUrl;

  runApp(
    _AnnotatedImageSmokeApp(
      resultUrl: resultUrl,
      uid: user.uid,
      tokenAvailable: tokenAvailable,
      configuredDamageBaseUrl: configuredDamageBaseUrl,
    ),
  );
}

class _AnnotatedImageSmokeApp extends StatelessWidget {
  const _AnnotatedImageSmokeApp({
    required this.resultUrl,
    required this.uid,
    required this.tokenAvailable,
    required this.configuredDamageBaseUrl,
  });

  final String resultUrl;
  final String uid;
  final bool tokenAvailable;
  final String configuredDamageBaseUrl;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        appBar: AppBar(title: const Text('AXIORA annotation smoke')),
        body: Column(
          children: [
            Text('AUTHENTICATED ${uid.isNotEmpty ? 'PASS' : 'FAIL'}'),
            Text('TOKEN ${tokenAvailable ? 'PASS' : 'FAIL'}'),
            Text('DAMAGE_BASE $configuredDamageBaseUrl'),
            Expanded(
              child: AuthAwareImage(
                url: resultUrl,
                fit: BoxFit.contain,
                loadingBuilder: (_, child) =>
                    const Center(child: Text('ANNOTATED_IMAGE_LOADING')),
                errorBuilder: (_, error, stackTrace) => Center(
                  child: Text(
                    'ANNOTATED_IMAGE_FAIL ${error.runtimeType}',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
