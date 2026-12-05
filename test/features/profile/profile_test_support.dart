import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:smart_constat/core/services/local_backend.dart';

import '../../support/local_backend_fixtures.dart';

class MemoryBox extends Fake implements Box<String> {
  final valuesByKey = <dynamic, String>{};
  @override
  bool containsKey(dynamic key) => valuesByKey.containsKey(key);
  @override
  Future<void> delete(dynamic key) async => valuesByKey.remove(key);
  @override
  String? get(dynamic key, {String? defaultValue}) =>
      valuesByKey[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key, String value) async {
    valuesByKey[key] = value;
  }
}

class ProfileApi {
  ProfileApi() {
    transport.target = {
      'mode': LocalBackendConfig.environment,
      'database': LocalBackendConfig.database,
      'databasePort': LocalBackendConfig.databasePort,
      'httpPort': LocalBackendConfig.httpPort,
    };
    transport.handler = respond;
    backend = LocalBackend(
      Dio(BaseOptions(baseUrl: LocalBackendConfig.baseUrl))
        ..httpClientAdapter = transport,
      MemoryBox(),
    )..owner = 'mock-owner';
  }
  final transport = Transport();
  late LocalBackend backend;
  final selected = <String, String?>{
    'driver': 'driver-1',
    'vehicle': 'vehicle-1',
    'insurance': 'insurance-1',
  };
  final records = <String, Json>{
    'driver': {
      'id': 'driver-1',
      'fullName': 'Test Driver',
      'licenseNumber': 'PERMIS-42',
      'nationalId': '12345678',
      'address': 'untouched',
    },
    'vehicle': {
      'id': 'vehicle-1',
      'plateNumber': '123 TU 456',
      'brand': 'Test Brand',
      'model': 'Test Model',
      'vin': 'VIN-42',
      'color': 'untouched',
    },
    'insurance': {
      'id': 'insurance-1',
      'companyName': 'Test Insurance',
      'contractNumber': 'POLICY-42',
      'insuredFullName': 'Test Insured',
      'insuredAddress': 'Adresse conservée',
      'remarks': 'untouched',
    },
  };
  int? writeStatus;
  int? selectionStatus;
  String? responseTag = '"profile-1"';
  final confirmed = <String>{};
  Json profile(String kind) => {
    ...records[kind]!,
    'userId': 'mock-owner',
    'isPrimary': selected[kind] == records[kind]!['id'],
    'verificationStatus': confirmed.contains(kind) ? 'confirmed' : 'unverified',
    'createdAt': '2026-11-09T00:00:00.000Z',
    'updatedAt': '2026-11-09T00:00:00.000Z',
  };
  Future<(int, Json, String?)> respond(RequestOptions call) async {
    if (call.method == 'GET' && call.path.startsWith('/constats?')) {
      return (200, {'constats': []}, null);
    }
    if (call.method == 'GET' && call.path == '/notifications') {
      return (200, {'notifications': []}, null);
    }
    if (call.path == '/profiles/primary') {
      if (call.method == 'PATCH') {
        if (selectionStatus != null) {
          return (selectionStatus!, <String, dynamic>{}, null);
        }
        for (final entry in (call.data as Json).entries) {
          selected[entry.key] = entry.value as String?;
        }
      }
      return (
        200,
        {
          'primary': {
            for (final kind in selected.keys)
              kind: {
                'id': selected[kind],
                'profile': selected[kind] == null ? null : profile(kind),
              },
          },
        },
        '"selection-1"',
      );
    }
    final parts = call.path.split('/');
    if (parts.length == 5 &&
        parts[1] == 'profiles' &&
        parts[4] == 'confirm' &&
        call.method == 'POST') {
      final kind = parts[2];
      expect(call.headers['if-match'], responseTag);
      confirmed.add(kind);
      return (200, {'profile': profile(kind)}, '"confirmed-1"');
    }
    if (parts.length == 4 && parts[1] == 'profiles') {
      final kind = parts[2];
      if (call.method != 'GET') {
        if (writeStatus != null) {
          return (writeStatus!, <String, dynamic>{}, null);
        }
        records[kind] = {
          ...records[kind]!,
          ...call.data as Json,
          'id': Uri.decodeComponent(parts[3]),
        };
        confirmed.remove(kind);
      }
      return (200, {'profile': profile(kind)}, responseTag);
    }
    throw StateError('Unexpected mocked request ${call.method} ${call.path}');
  }

  List<RequestOptions> get writes =>
      transport.calls.where((call) => call.method != 'GET').toList();
}
