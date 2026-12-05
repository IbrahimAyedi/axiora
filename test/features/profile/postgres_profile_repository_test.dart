import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/features/profile/data/postgres_profile_repository.dart';

import 'profile_test_support.dart';

void main() {
  late ProfileApi api;
  late PostgresProfileRepository repository;
  setUp(() {
    api = ProfileApi();
    repository = PostgresProfileRepository(api.backend);
  });

  test(
    'no selected profile means an empty form, with no implicit creation',
    () async {
      api.selected['driver'] = null;
      final form = await repository.loadPrimary('driver');
      expect(form.data, isEmpty);
      expect(form.etag, isNull);
      expect(api.writes, isEmpty);
    },
  );
  for (final kind in ['driver', 'vehicle', 'insurance']) {
    test(
      '$kind updates preserve unseen fields and use the form-owned ETag',
      () async {
        final form = await repository.loadPrimary(kind);
        // A later GET in another screen has a newer shared journal baseline.
        api.responseTag = '"other-screen"';
        await api.backend.read('/profiles/$kind/${form.id}');
        final field = {
          'driver': 'fullName',
          'vehicle': 'plateNumber',
          'insurance': 'companyName',
        }[kind]!;
        final saved = await repository.save(form, {field: 'Edited'});
        expect(api.writes.single.method, 'PATCH');
        expect(api.writes.single.headers['if-match'], '"profile-1"');
        expect(api.writes.single.data, {field: 'Edited'});
        final untouched = {
          'driver': 'address',
          'vehicle': 'color',
          'insurance': 'remarks',
        }[kind]!;
        expect(saved.data[untouched], 'untouched');
        expect(api.writes.single.data, isNot(contains('verificationStatus')));
      },
    );
  }
  test('unchanged form does not write or select anything', () async {
    final form = await repository.loadPrimary('driver');
    await repository.save(form, {'fullName': form.data['fullName']});
    expect(api.writes, isEmpty);
  });
  test(
    'creation is explicit, conditional, then selects with selection ETag',
    () async {
      api.selected['driver'] = null;
      final form = await repository.loadPrimary('driver');
      final saved = await repository.save(form, {'fullName': 'Manual'});
      expect(api.writes.map((call) => call.method), ['PUT', 'PATCH']);
      expect(api.writes.first.headers['if-none-match'], '*');
      expect(api.writes.last.headers['if-match'], '"selection-1"');
      expect(api.writes.last.data, {'driver': form.id});
      expect(saved.data['isPrimary'], true);
      expect(api.transport.calls.last.method, 'GET');
    },
  );
  test(
    'failed selection preserves created identity and blocks duplicate retry',
    () async {
      api.selected['insurance'] = null;
      api.selectionStatus = 412;
      final form = await repository.loadPrimary('insurance');
      EditableProfile? saved;
      try {
        await repository.save(form, {'companyName': 'Manual'});
      } on ProfileSelectionException catch (error) {
        saved = error.saved;
      }
      expect(saved, isNotNull);
      expect(saved!.id, form.id);
      final count = api.writes.length;
      await expectLater(
        repository.save(saved, {'companyName': 'Manual'}),
        throwsA(isA<ProfileSelectionException>()),
      );
      expect(api.writes, hasLength(count));
    },
  );
  for (final status in [400, 401, 409, 412, 428]) {
    test(
      'HTTP $status never falls back, retries, or changes the form baseline',
      () async {
        final form = await repository.loadPrimary('vehicle');
        api.writeStatus = status;
        await expectLater(
          repository.save(form, {'plateNumber': 'Edited'}),
          throwsA(isA<LocalBackendException>()),
        );
        expect(form.etag, '"profile-1"');
        expect(form.data['plateNumber'], '123 TU 456');
        expect(api.writes, hasLength(1));
      },
    );
  }
  test('unknown field is rejected before transport', () async {
    final form = await repository.loadPrimary('driver');
    await expectLater(
      repository.save(form, {'verificationStatus': 'confirmed'}),
      throwsA(isA<LocalBackendException>()),
    );
    expect(api.writes, isEmpty);
  });
  test('changed session cannot write a previous owner form', () async {
    final form = await repository.loadPrimary('driver');
    api.backend.owner = 'different-owner';
    await expectLater(
      repository.save(form, {'fullName': 'Edited'}),
      throwsA(isA<LocalBackendException>()),
    );
    expect(api.writes, isEmpty);
  });
  test('weak ETag cannot be used for editing', () async {
    api.responseTag = 'W/"weak"';
    await expectLater(
      repository.loadPrimary('driver'),
      throwsA(isA<LocalBackendException>()),
    );
    expect(api.writes, isEmpty);
  });
  test('wrong target stops before any profile request', () async {
    api.transport.target['database'] = 'DBAXIORA';
    await expectLater(
      repository.loadPrimary('driver'),
      throwsA(isA<LocalBackendException>()),
    );
    expect(api.transport.calls.map((call) => call.path), ['/dev/target']);
  });
}
