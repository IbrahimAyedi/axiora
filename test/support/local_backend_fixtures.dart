import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:smart_constat/core/services/local_backend.dart';

class Transport implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  Json target = {
    'mode': 'isolated-dev',
    'database': 'axiora_constats_it',
    'databasePort': 55439,
    'httpPort': 3301,
  };
  Future<(int, Json, String?)> Function(RequestOptions)? handler;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    final (status, data, tag) = options.path == '/dev/target'
        ? (200, target, null)
        : await handler!(options);
    return ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        'content-type': ['application/json'],
        if (tag != null) 'etag': [tag],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Json rawDraft({String notes = 'original'}) => {
  'id': 'draft_1',
  'reference_number': 'TEST',
  'status': 'draft',
  'approval_status': 'none',
  'created_at': '2026-11-08T00:00:00.000Z',
  'updated_at': '2026-11-08T00:00:00.000Z',
  'notes': notes,
  'is_auto_filled': false,
  'official_form': {},
};
