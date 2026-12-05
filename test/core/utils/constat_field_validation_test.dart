import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/driver_profile.dart';
import 'package:smart_constat/core/models/insurance_profile.dart';
import 'package:smart_constat/core/utils/constat_field_validation.dart';
import 'package:smart_constat/core/widgets/app_text_input.dart';

void main() {
  group('Tunisian phone normalization', () {
    for (final entry in {
      '22333444': '22333444',
      '22 333 444': '22333444',
      '22-333-444': '22333444',
      '+216 22 333 444': '22333444',
      '00216 22333444': '22333444',
    }.entries) {
      test('normalizes ${entry.key}', () {
        expect(normalizeTunisianPhone(entry.key), entry.value);
      });
    }

    test('rejects invalid lengths without truncation', () {
      expect(normalizeTunisianPhone('2233344'), isNull);
      expect(normalizeTunisianPhone('223334444'), isNull);
      expect(normalizeTunisianPhone('+216223334444'), isNull);
    });

    test('rejects dates and unrelated numeric values', () {
      expect(normalizeTunisianPhone('08-05-2026'), isNull);
      expect(normalizeTunisianPhone('12345678'), isNull);
    });

    test('returns the required verification message', () {
      expect(validateTunisianPhone('2233344'), tunisianPhoneValidationMessage);
    });
  });

  test('CIN prefill remains editable and validation requires eight digits', () {
    expect(normalizeCinPrefill('12 345 678'), '12345678');
    expect(normalizeCinPrefill('12 345 67'), '1234567');
    expect(validateTunisianCin('12345678'), isNull);
    expect(validateTunisianCin('1234567'), tunisianCinValidationMessage);
    expect(validateTunisianCin('1234567A'), tunisianCinValidationMessage);
  });

  test('permit validation preserves current non-empty accepted format', () {
    expect(validateDriverLicenseNumber('01/999999'), isNull);
    expect(validateDriverLicenseNumber('LIC-A'), isNull);
    expect(validateDriverLicenseNumber(''), driverLicenseValidationMessage);
  });

  test('birth place is removed from personal names without guessing', () {
    expect(
      composePersonalName(
        firstName: 'AYEDI',
        lastName: 'IBRAHIM SFAX',
        birthPlace: 'SFAX',
      ),
      'AYEDI IBRAHIM',
    );
    expect(
      composePersonalName(fullName: 'AYEDI IBRAHIM SFAX,', birthPlace: 'SFAX'),
      'AYEDI IBRAHIM',
    );
    expect(composePersonalName(fullName: null, birthPlace: 'SFAX'), isNull);
    expect(composePersonalName(firstName: 'SFAX', birthPlace: 'SFAX'), isNull);

    expect(
      composeDriverDisplayName(
        firstName: 'IBRAHIM SFAX',
        lastName: 'AYEDI',
        birthPlace: 'SFAX',
      ),
      'AYEDI IBRAHIM',
    );
  });

  test('driver profile persists separated identity and location fields', () {
    final profile = DriverProfile(
      id: 'driver-1',
      userId: 'user-1',
      fullName: 'AYEDI IBRAHIM',
      firstName: 'IBRAHIM',
      lastName: 'AYEDI',
      birthPlace: 'SFAX',
      isPrimary: true,
      verificationStatus: ProfileVerificationStatus.confirmed,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

    final restored = DriverProfile.fromJson(profile.toJson());
    expect(restored.fullName, 'AYEDI IBRAHIM');
    expect(restored.firstName, 'IBRAHIM');
    expect(restored.lastName, 'AYEDI');
    expect(restored.birthPlace, 'SFAX');
  });
  testWidgets('CIN scan prefill and manual typing use the same validation', (
    tester,
  ) async {
    final controller = TextEditingController(text: '1234567');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            child: AppTextInput(
              label: 'CIN',
              controller: controller,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(8),
              ],
              validator: validateTunisianCin,
              autovalidateMode: AutovalidateMode.always,
            ),
          ),
        ),
      ),
    );

    expect(find.text(tunisianCinValidationMessage), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '123456789');
    await tester.pump();
    expect(controller.text, '12345678');
    expect(find.text(tunisianCinValidationMessage), findsNothing);
  });
}
