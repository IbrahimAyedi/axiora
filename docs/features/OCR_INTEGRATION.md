# Smart Constat — OCR Integration Reference

**First implemented**: 2026-04-23
**Last updated**: Part 10 closure (2026-09-18)
**Status**: Production-ready; see Part 10 final report for integrity hashes

---

## Architecture

| Layer | File | Role |
|---|---|---|
| Model | `lib/core/models/ocr_result.dart` | Raw OCR output and extracted data types |
| Service | `lib/core/services/ocr_service.dart` | ML Kit text recognition + document parsers |
| Provider | `lib/core/providers/ocr_provider.dart` | Riverpod singleton for `OcrService` |
| Test screen | `lib/features/scan/presentation/screens/ocr_test_screen.dart` | Dev-only OCR validation screen |

---

## Models (`lib/core/models/ocr_result.dart`)

### `OcrTextResult`

Raw output from `OcrService.recognizeFromFile()`: full text string and list of text lines.

### `VehicleDocumentData` (carte grise)

| Field | Description |
|---|---|
| `ownerName` | Vehicle owner name |
| `plateNumber` | Licence plate (French/Tunisian format) |
| `vin` | 17-character VIN |
| `brand` | Vehicle manufacturer |
| `model` | Vehicle model |
| `registrationDate` | Date string |
| `confidence` | Float 0.0–1.0 |
| `rawText` | Full OCR text |

### `DriverLicenseData`

| Field | Description |
|---|---|
| `firstName` / `lastName` | Name fields |
| `dateOfBirth` | DD/MM/YYYY |
| `licenseNumber` | Licence number string |
| `issuingCountry` | e.g. `FR`, `TN` |
| `expiryDate` | Date string |
| `confidence` | Float 0.0–1.0 |
| `rawText` | Full OCR text |

---

## Service (`lib/core/services/ocr_service.dart`)

### Core methods

```dart
Future<OcrTextResult> recognizeFromFile(File image)
VehicleDocumentData parseVehicleDocument(OcrTextResult result)
DriverLicenseData parseDriverLicense(OcrTextResult result)
InsuranceOcrFields extractInsurance(OcrTextResult result)
Future<void> dispose()
```

**Notes**:
- Latin script optimized for French/Tunisian documents
- Typical processing time: 500ms–2s per image
- `extractInsurance` was added during Part 10 hardening (uses `insuranceOcrServiceProvider`)
- PII debug output was removed in Part 10 (replaced with present/absent markers and confidence metadata)

### Provider

```dart
// In any ConsumerWidget
final ocrService = ref.read(ocrServiceProvider);
final result = await ocrService.recognizeFromFile(imageFile);
final carteGrise = ocrService.parseVehicleDocument(result);
print(carteGrise.plateNumber);
print(carteGrise.confidence); // e.g. 0.87
```

---

## Platform configuration

### Android (`android/app/src/main/AndroidManifest.xml`)

Required permissions:
- `CAMERA`
- `READ_EXTERNAL_STORAGE`
- `WRITE_EXTERNAL_STORAGE`

### iOS (`ios/Runner/Info.plist`)

Required descriptions:
- `NSCameraUsageDescription`
- `NSPhotoLibraryUsageDescription`
- `NSPhotoLibraryAddOnlyUsageDescription`

---

## Dependencies

```yaml
google_mlkit_text_recognition: ^0.11.0
image_picker: ^1.0.7
camera: ^0.10.5+5
```

Minimum platform versions: Android SDK 21, iOS 12.

---

## Router integration

```dart
// route_names.dart
static const String ocrTest = 'ocr-test';
static const String ocrTestPath = '/ocr-test';

// app_router.dart — GoRoute for test screen
GoRoute(path: RouteNames.ocrTestPath, name: RouteNames.ocrTest, ...)
```

---

## OCR reuse in Phase 5 (Party B flow)

`PartyBInfoScreen` reuses the same parsers without modification:

- `_scanPermis()` calls `parseDriverLicense()`
- `_scanCarteGrise()` calls `parseVehicleDocument()`
- `_scanAssurance()` calls `extractInsurance()`

Same image picker flow, same bottom sheet, same loading indicators.

---

## Part 10 hardening changes

The following changes were made during Part 10 closure:

1. **`ocr_service.dart`**: Carte-grise PII debug output replaced with present/absent markers and non-sensitive confidence metadata.
2. **`party_b_info_screen.dart`**: Insurance capture switched to `insuranceOcrServiceProvider.extractInsurance`, using canonical `InsuranceOcrFields`; added mounted guards and editable-form error handling; contract number falls back to insurance number.

---

## Troubleshooting

| Issue | Solution |
|---|---|
| Dependencies not found | `flutter clean && flutter pub get` |
| Camera not working | Verify `AndroidManifest.xml` and `Info.plist` permissions |
| Text not detected | Use clear, well-lit document images |
| Slow processing | Reduce image resolution before processing |
| Build errors | Check min SDK 21 (Android), iOS 12+ |

---

*Consolidated from: `_presentation_hidden/DELIVERY_SUMMARY.md`, `_presentation_hidden/OCR_SETUP_VERIFICATION.md`*
