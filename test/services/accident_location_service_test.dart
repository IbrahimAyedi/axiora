import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/services/accident_location_service.dart';

class _FakeLocationService implements AccidentLocationService {
  _FakeLocationService(this.result);

  final Future<AccidentLocationSelection> Function() result;

  @override
  Future<AccidentLocationSelection> currentLocation() => result();
}

void main() {
  test(
    'mock GPS updates map selection and persists draft coordinates',
    () async {
      const gps = AccidentLocationSelection(
        latitude: 34.7406,
        longitude: 10.7603,
        label: 'Rue de test, Sfax',
      );
      AccidentLocationSelection? persisted;
      final coordinator = AccidentLocationCoordinator(
        service: _FakeLocationService(() async => gps),
        persist: (selection) async => persisted = selection,
      );

      expect(await coordinator.useCurrentLocation(), isTrue);
      expect(coordinator.selection, same(gps));
      expect(coordinator.selection?.latitude, 34.7406);
      expect(coordinator.selection?.longitude, 10.7603);
      expect(coordinator.selection?.label, 'Rue de test, Sfax');
      expect(persisted, same(gps));
    },
  );

  test('permission denied keeps the prior/manual location usable', () async {
    const manual = AccidentLocationSelection(
      latitude: 36.8065,
      longitude: 10.1815,
      label: 'Lieu saisi manuellement',
    );
    AccidentLocationSelection? persisted;
    final coordinator = AccidentLocationCoordinator(
      service: _FakeLocationService(
        () async => throw const AccidentLocationException(
          AccidentLocationFailure.permissionDenied,
        ),
      ),
      initialSelection: manual,
      persist: (selection) async => persisted = selection,
    );

    expect(await coordinator.useCurrentLocation(), isFalse);
    expect(coordinator.lastFailure, AccidentLocationFailure.permissionDenied);
    expect(coordinator.selection, same(manual));
    expect(persisted, isNull);
  });

  test('coordinates are optional and survive constat draft reload', () {
    final now = DateTime(2026, 10, 27);
    final draft = Constat(
      id: 'draft-location',
      userId: 'user',
      referenceNumber: 'REF',
      status: ConstatStatus.draft,
      accidentLocation: 'Rue de test, Sfax',
      accidentLatitude: 34.7406,
      accidentLongitude: 10.7603,
      photoScanIds: const [],
      supportingDocumentScanIds: const [],
      isAutoFilled: false,
      createdAt: now,
      updatedAt: now,
    );

    final reloaded = Constat.fromJson(draft.toJson());
    expect(reloaded.accidentLocation, 'Rue de test, Sfax');
    expect(reloaded.accidentLatitude, 34.7406);
    expect(reloaded.accidentLongitude, 10.7603);

    final legacy = Map<String, dynamic>.from(draft.toJson())
      ..remove('accidentLatitude')
      ..remove('accidentLongitude');
    final legacyReloaded = Constat.fromJson(legacy);
    expect(legacyReloaded.accidentLatitude, isNull);
    expect(legacyReloaded.accidentLongitude, isNull);
  });
}
