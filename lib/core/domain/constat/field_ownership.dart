enum ConstatFieldOwner {
  partyA,
  partyB,
  shared,
  adminOnly,
  systemOnly;
}

class ConstatFieldOwnership {
  static ConstatFieldOwner getOwner(String fieldName) {
    if (fieldName.startsWith('partyA') || fieldName == 'driverSnapshot' || fieldName == 'vehicleSnapshot' || fieldName == 'insuranceSnapshot') {
      return ConstatFieldOwner.partyA;
    }
    if (fieldName.startsWith('partyB') && fieldName != 'partyBTargetInsuranceSnapshot') {
      return ConstatFieldOwner.partyB;
    }
    if (fieldName.startsWith('admin')) {
      return ConstatFieldOwner.adminOnly;
    }
    if (const ['id', 'status', 'participantUids', 'createdAt', 'updatedAt', 'submittedAt', 'version', 'partyAConfirmedAt', 'partyBConfirmedAt', 'schemaVersion'].contains(fieldName)) {
      return ConstatFieldOwner.systemOnly;
    }
    return ConstatFieldOwner.shared;
  }
}
