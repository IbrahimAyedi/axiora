import 'canonical_business_status.dart';

class InvalidTransitionException implements Exception {
  InvalidTransitionException(this.from, this.to);
  final CanonicalBusinessStatus from;
  final CanonicalBusinessStatus to;

  @override
  String toString() => 'Invalid transition from $from to $to';
}

class CanonicalConstatStateMachine {
  static void validateTransition(
    CanonicalBusinessStatus from,
    CanonicalBusinessStatus to,
  ) {
    final validTransitions = _getValidTransitions(from);
    if (!validTransitions.contains(to)) {
      throw InvalidTransitionException(from, to);
    }
  }

  static bool isValidTransition(
    CanonicalBusinessStatus from,
    CanonicalBusinessStatus to,
  ) {
    return _getValidTransitions(from).contains(to);
  }

  static Set<CanonicalBusinessStatus> _getValidTransitions(
    CanonicalBusinessStatus from,
  ) {
    switch (from) {
      case CanonicalBusinessStatus.draft:
        return {
          CanonicalBusinessStatus.waitingPartyBRegistration,
          CanonicalBusinessStatus.waitingPartyB,
        };
      case CanonicalBusinessStatus.waitingPartyBRegistration:
        return {CanonicalBusinessStatus.waitingPartyB};
      case CanonicalBusinessStatus.waitingPartyB:
        return {
          CanonicalBusinessStatus.waitingAdmin,
          CanonicalBusinessStatus.correctionRequestedByPartyB,
          CanonicalBusinessStatus.rejectedByPartyB,
        };
      case CanonicalBusinessStatus.correctionRequestedByPartyB:
        return {CanonicalBusinessStatus.waitingPartyB};
      case CanonicalBusinessStatus.rejectedByPartyB:
        return {}; // Terminal
      case CanonicalBusinessStatus.waitingAdmin:
        return {
          CanonicalBusinessStatus.approved,
          CanonicalBusinessStatus.correctionRequestedByAdmin,
          CanonicalBusinessStatus.rejectedByAdmin,
        };
      case CanonicalBusinessStatus.correctionRequestedByAdmin:
        // Safest is to return to Party B for re-confirmation if A corrects,
        // or straight to waitingPartyB so A can fix it.
        return {CanonicalBusinessStatus.waitingPartyB};
      case CanonicalBusinessStatus.approved:
        return {}; // Terminal
      case CanonicalBusinessStatus.rejectedByAdmin:
        return {}; // Terminal
    }
  }
}
