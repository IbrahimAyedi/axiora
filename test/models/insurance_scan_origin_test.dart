import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/insurance_scan_origin.dart';

void main() {
  test('all supported route origins parse explicitly', () {
    for (final origin in InsuranceScanOrigin.values) {
      expect(InsuranceScanOrigin.fromRouteExtra(origin.name), origin);
      expect(InsuranceScanOrigin.fromRouteExtra(origin), origin);
    }
  });

  test('unknown and missing origins are rejected safely', () {
    expect(InsuranceScanOrigin.fromRouteExtra(null), isNull);
    expect(InsuranceScanOrigin.fromRouteExtra('constat'), isNull);
  });
}
