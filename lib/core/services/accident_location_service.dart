import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

final accidentLocationServiceProvider = Provider<AccidentLocationService>(
  (ref) => const DeviceAccidentLocationService(),
);

enum AccidentLocationFailure {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  timeout,
  unavailable,
}

class AccidentLocationException implements Exception {
  const AccidentLocationException(this.failure, [this.cause]);

  final AccidentLocationFailure failure;
  final Object? cause;
}

@immutable
class AccidentLocationSelection {
  const AccidentLocationSelection({
    required this.latitude,
    required this.longitude,
    required this.label,
    this.reverseGeocodingFailed = false,
  });

  final double latitude;
  final double longitude;
  final String label;
  final bool reverseGeocodingFailed;
}

abstract interface class AccidentLocationService {
  Future<AccidentLocationSelection> currentLocation();
}

class DeviceAccidentLocationService implements AccidentLocationService {
  const DeviceAccidentLocationService();

  @override
  Future<AccidentLocationSelection> currentLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const AccidentLocationException(
        AccidentLocationFailure.serviceDisabled,
      );
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const AccidentLocationException(
        AccidentLocationFailure.permissionDeniedForever,
      );
    }
    if (permission == LocationPermission.denied) {
      throw const AccidentLocationException(
        AccidentLocationFailure.permissionDenied,
      );
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      try {
        final placemarks = await Geocoding()
            .placemarkFromCoordinates(position.latitude, position.longitude)
            .timeout(const Duration(seconds: 8));
        final label = placemarks.isEmpty
            ? null
            : _humanReadableLabel(placemarks.first);
        return AccidentLocationSelection(
          latitude: position.latitude,
          longitude: position.longitude,
          label:
              label ?? _coordinateLabel(position.latitude, position.longitude),
          reverseGeocodingFailed: label == null,
        );
      } catch (_) {
        return AccidentLocationSelection(
          latitude: position.latitude,
          longitude: position.longitude,
          label: _coordinateLabel(position.latitude, position.longitude),
          reverseGeocodingFailed: true,
        );
      }
    } on TimeoutException catch (error) {
      throw AccidentLocationException(AccidentLocationFailure.timeout, error);
    } on AccidentLocationException {
      rethrow;
    } catch (error) {
      throw AccidentLocationException(
        AccidentLocationFailure.unavailable,
        error,
      );
    }
  }

  static String? _humanReadableLabel(Placemark place) {
    final values = <String?>[
      place.street,
      place.subLocality,
      place.locality,
      place.subAdministrativeArea,
      place.administrativeArea,
    ];
    final unique = <String>[];
    for (final value in values) {
      final text = value?.trim() ?? '';
      if (text.isNotEmpty && !unique.contains(text)) unique.add(text);
    }
    return unique.isEmpty ? null : unique.join(', ');
  }

  static String _coordinateLabel(double latitude, double longitude) =>
      '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';
}

typedef PersistAccidentLocation =
    Future<void> Function(AccidentLocationSelection selection);

class AccidentLocationCoordinator extends ChangeNotifier {
  AccidentLocationCoordinator({
    required AccidentLocationService service,
    required PersistAccidentLocation persist,
    AccidentLocationSelection? initialSelection,
  }) : _service = service,
       _persist = persist,
       _selection = initialSelection;

  final AccidentLocationService _service;
  final PersistAccidentLocation _persist;
  AccidentLocationSelection? _selection;
  AccidentLocationFailure? _lastFailure;
  bool _isLocating = false;

  AccidentLocationSelection? get selection => _selection;
  AccidentLocationFailure? get lastFailure => _lastFailure;
  bool get isLocating => _isLocating;

  Future<bool> useCurrentLocation() async {
    if (_isLocating) return false;
    _isLocating = true;
    _lastFailure = null;
    notifyListeners();
    try {
      final next = await _service.currentLocation();
      _selection = next;
      await _persist(next);
      return true;
    } on AccidentLocationException catch (error) {
      _lastFailure = error.failure;
      return false;
    } catch (_) {
      _lastFailure = AccidentLocationFailure.unavailable;
      return false;
    } finally {
      _isLocating = false;
      notifyListeners();
    }
  }
}
