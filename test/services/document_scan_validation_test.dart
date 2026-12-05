import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';

class _DocumentValidationNotifier extends AppSessionNotifier {
  _DocumentValidationNotifier(this.initialState);

  final AppSessionState initialState;

  @override
  AppSessionState build() => initialState;
}

void main() {
  test('wrong document rejection clears stale permis extraction only', () {
    final now = DateTime(2026, 1, 1);
    final container = ProviderContainer(
      overrides: [
        appSessionProvider.overrideWith(
          () => _DocumentValidationNotifier(
            AppSessionState(
              currentUser: UserProfile(
                id: 'qa-user',
                email: 'qa@example.com',
                fullName: 'Profile Name',
                isEmailVerified: true,
                createdAt: now,
                updatedAt: now,
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(appSessionProvider.notifier);

    notifier.startPermisScan(source: 'gallery');
    notifier.markActiveScanProcessing();
    notifier.completePermisScan(
      DriverLicenseData(
        fullName: 'OLD PERSON',
        firstName: 'OLD',
        lastName: 'PERSON',
        licenseNumber: '01/999999',
        nationalId: '12345678',
        dateOfBirth: '1990-01-01',
        birthPlace: 'CITY',
        issueDate: '2020-01-01',
        expiryDate: '2030-01-01',
        category: 'B',
      ),
    );
    expect(
      container.read(appSessionProvider).activeScan?.extractedData?['fullName'],
      'OLD PERSON',
    );

    notifier.startPermisScan(source: 'gallery');
    notifier.markActiveScanProcessing();
    expect(
      container.read(appSessionProvider).activeScan?.status,
      DocumentScanStatus.processing,
    );
    notifier.rejectActiveDocumentScan('DOCUMENT_TYPE_MISMATCH');

    final state = container.read(appSessionProvider);
    expect(state.activeScan?.status, DocumentScanStatus.failed);
    expect(state.activeScan?.extractedData, isNull);
    expect(state.activeScan?.ocrRawText, isNull);
    expect(state.mainDriverProfile, isNull);
    expect(state.currentUser.fullName, 'Profile Name');
  });
}
