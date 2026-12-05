enum InsuranceScanOrigin {
  profile,
  constatPartyA,
  constatPartyB;

  static InsuranceScanOrigin? fromRouteExtra(Object? extra) {
    if (extra is InsuranceScanOrigin) return extra;
    if (extra is! String) return null;
    for (final origin in values) {
      if (origin.name == extra) return origin;
    }
    return null;
  }
}

typedef InsuranceScanRouteExtra =
    ({String? origin, Map<String, String>? existingFields});

InsuranceScanRouteExtra insuranceScanRouteExtra(Object? extra) =>
    extra is InsuranceScanRouteExtra
        ? extra
        : (
            origin: InsuranceScanOrigin.fromRouteExtra(extra)?.name,
            existingFields: null,
          );
