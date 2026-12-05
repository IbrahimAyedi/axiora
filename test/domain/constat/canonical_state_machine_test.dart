import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/domain/constat/canonical_business_status.dart';
import 'package:smart_constat/core/domain/constat/canonical_constat_state_machine.dart';

void main() {
  group('CanonicalConstatStateMachine', () {
    test('draft can transition to waitingPartyB', () {
      expect(
        CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.draft, CanonicalBusinessStatus.waitingPartyB),
        isTrue,
      );
    });

    test('draft cannot transition directly to approved', () {
      expect(
        CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.draft, CanonicalBusinessStatus.approved),
        isFalse,
      );
      expect(
        () => CanonicalConstatStateMachine.validateTransition(CanonicalBusinessStatus.draft, CanonicalBusinessStatus.approved),
        throwsA(isA<InvalidTransitionException>()),
      );
    });

    test('waitingPartyB transitions', () {
      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingPartyB, CanonicalBusinessStatus.waitingAdmin), isTrue);
      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingPartyB, CanonicalBusinessStatus.correctionRequestedByPartyB), isTrue);
      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingPartyB, CanonicalBusinessStatus.rejectedByPartyB), isTrue);

      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingPartyB, CanonicalBusinessStatus.approved), isFalse);
    });

    test('waitingAdmin transitions', () {
      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingAdmin, CanonicalBusinessStatus.approved), isTrue);
      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingAdmin, CanonicalBusinessStatus.rejectedByAdmin), isTrue);
      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingAdmin, CanonicalBusinessStatus.correctionRequestedByAdmin), isTrue);

      expect(CanonicalConstatStateMachine.isValidTransition(CanonicalBusinessStatus.waitingAdmin, CanonicalBusinessStatus.waitingPartyB), isFalse);
    });

    test('terminal states cannot transition', () {
      final terminalStates = [
        CanonicalBusinessStatus.approved,
        CanonicalBusinessStatus.rejectedByAdmin,
        CanonicalBusinessStatus.rejectedByPartyB,
      ];
      for (final state in terminalStates) {
        for (final to in CanonicalBusinessStatus.values) {
          expect(CanonicalConstatStateMachine.isValidTransition(state, to), isFalse);
        }
      }
    });
  });
}
