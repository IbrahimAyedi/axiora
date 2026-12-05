enum CanonicalBusinessStatus {
  draft,
  waitingPartyBRegistration,
  waitingPartyB,
  correctionRequestedByPartyB,
  rejectedByPartyB,
  waitingAdmin,
  correctionRequestedByAdmin,
  approved,
  rejectedByAdmin;

  String get value => name;

  static CanonicalBusinessStatus fromValue(String? value) {
    if (value == null) return CanonicalBusinessStatus.draft;
    return CanonicalBusinessStatus.values.firstWhere(
      (status) => status.name == value,
      orElse: () => CanonicalBusinessStatus.draft,
    );
  }
}
