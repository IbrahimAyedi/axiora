import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/insurance_ocr_service.dart';
import 'package:smart_constat/features/assurance/presentation/screens/scan_assurance_screen.dart';

void main() {
  test(
    'connection and backend authentication errors have distinct safe messages',
    () {
      expect(
        insuranceScanVisibleError(
          const InsuranceOcrFailure('CONNECTION_ERROR'),
        ),
        contains('Impossible de joindre'),
      );
      expect(
        insuranceScanVisibleError(
          const InsuranceOcrFailure('AUTH_SERVICE_UNAVAILABLE'),
        ),
        contains('serveur OCR est joignable'),
      );
      expect(
        insuranceScanVisibleError(const InsuranceOcrFailure('AUTH_REQUIRED')),
        contains('reconnecter'),
      );
      expect(
        insuranceScanVisibleError(
          const InsuranceOcrFailure('OCR_AUTH_REJECTED'),
        ),
        contains('Vous restez connecté'),
      );
      expect(
        insuranceScanVisibleError(
          const InsuranceOcrFailure('PRIVATE_BACKEND_DETAIL'),
        ),
        isNot(contains('PRIVATE_BACKEND_DETAIL')),
      );
    },
  );

  test(
    'terminal auth recovery suppresses the generic OCR unavailable error',
    () {
      expect(
        insuranceScanVisibleError(const TerminalAuthRecoveryException()),
        isNull,
      );
      expect(
        insuranceScanVisibleError(Exception('ordinary OCR failure')),
        contains('Le service OCR d’assurance est indisponible'),
      );
    },
  );
}
