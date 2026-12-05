import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/firebase_options.dart';

void main() {
  test('Android Firebase options match the registered application config', () {
    final config =
        jsonDecode(File('android/app/google-services.json').readAsStringSync())
            as Map<String, dynamic>;
    final project = config['project_info'] as Map<String, dynamic>;
    final client = (config['client'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .singleWhere(
          (entry) =>
              entry['client_info']['android_client_info']['package_name'] ==
              'com.example.smart_constat',
        );
    const options = DefaultFirebaseOptions.android;
    expect(options.projectId, 'axiora-01');
    expect(options.projectId, project['project_id']);
    expect(options.messagingSenderId, project['project_number']);
    expect(options.storageBucket, project['storage_bucket']);
    expect(options.appId, client['client_info']['mobilesdk_app_id']);
    expect(options.apiKey, client['api_key'][0]['current_key']);
  });

  test('Web configuration uses the registered Axiora Admin app', () {
    const options = DefaultFirebaseOptions.web;
    expect(options.projectId, 'axiora-01');
    expect(options.appId, '1:210003807293:web:23f7ece6a16857bf41ae54');
    expect(options.messagingSenderId, '210003807293');
    expect(options.authDomain, 'axiora-01.firebaseapp.com');
    expect(options.storageBucket, 'axiora-01.firebasestorage.app');
  });
}
