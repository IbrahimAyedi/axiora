# Smart Constat — Phases 2–5 Feature Reference

**Completed**: 2026-05-08
**Status**: All phases verified (flutter analyze: no issues)

---

## Phase 2: UI Redesign and Dark Mode

**Files changed**: `lib/features/home/presentation/screens/home_screen.dart`, various widget files.

### What was added

- Material 3 theming with full light/dark mode support
- Consistent `SectionCard` widget used across detail screens
- `withValues(alpha: ...)` pattern for adaptive color opacity (replaces deprecated `withOpacity`)
- Gradient backgrounds and updated typography

### Dark mode support pattern

All color usage follows this pattern for dark-mode safety:

```dart
theme.colorScheme.onSurface.withValues(alpha: 0.7)
```

---

## Phase 3: In-App Notifications

**Date**: 2026-05-08
**Files changed**: 6 files modified or created

### New components

| Component | Location |
|---|---|
| `AppNotification` model | `lib/core/models/app_notification.dart` |
| `NotificationsProvider` | `lib/core/providers/notifications_provider.dart` |
| `NotificationsScreen` | `lib/features/notifications/presentation/screens/notifications_screen.dart` |

**`AppNotification` fields**: `id`, `userId`, `type`, `title`, `body`, `constatId`, `read`, `createdAt`

**`NotificationsProvider` methods**: `loadNotifications()`, `markAsRead(id)`, `markAllAsRead()`, `createTestNotification(constatId)`

### Modified files

- `lib/features/home/presentation/screens/home_screen.dart` - Bell icon with unread badge (shows "9+" for 10+)
- `lib/app/router/app_router.dart` - Notifications route
- `lib/app/router/route_names.dart` - `notificationsPath` constant

### Firestore structure

```
users/{uid}/notifications/{notificationId}
```

```json
{
  "id": "notification_abc123",
  "userId": "user_xyz789",
  "type": "info",
  "title": "...",
  "body": "...",
  "constatId": "constat_123",
  "read": false,
  "createdAt": "<timestamp>"
}
```

**Notification types**: `info`, `success`, `warning`, `error`, `constat`, `constat_request`

### Navigation

```dart
context.push(RouteNames.notificationsPath);
// Tapping a notification with constatId:
context.push(RouteNames.constatDetailPath(notification.constatId!));
```

### Firestore security rules (required)

```javascript
match /users/{userId}/notifications/{notificationId} {
  allow read: if request.auth != null && request.auth.uid == userId;
  allow update: if request.auth != null
                && request.auth.uid == userId
                && request.resource.data.diff(resource.data).affectedKeys().hasOnly(['read']);
  allow create: if request.auth != null && request.auth.uid == userId;
  allow delete: if request.auth != null && request.auth.uid == userId;
}
```

### Known limitations

- No real-time updates (Firestore listeners not implemented)
- No pagination (all notifications loaded at once)
- No FCM push notifications
- No offline support

---

## Phase 4: Basic Approval Workflow

**Date**: 2026-05-08
**Files changed**: 4 files

### Data model additions to `Constat`

```dart
final String approvalStatus; // 'none' | 'pending' | 'accepted' | 'rejected'
final String? approvalRequestedToUid;
final String? approvalRequestedToInsuranceNumber;
final DateTime? approvalRequestedAt;
final DateTime? approvalRespondedAt;
final String? approvalResponse; // 'accepted' | 'rejected'
```

Default `approvalStatus` is `'none'`; all fields optional for backward compatibility.

### Provider methods added to `AppSessionProvider`

**`createApprovalRequestIfPossible(Constat constat)`**

Called by `submitConstat()` after successful submission. Logic:

1. Extracts insurance number from `constat.insuranceSnapshot['insuranceNumber']`
2. Skips if empty or belongs to current user
3. Looks up `insurance_users/{insuranceNumber}` in Firestore
4. If found: updates constat with approval fields (status = `pending`), creates `constat_request` notification for target user

Silent on all edge cases (no crash, no UI error).

**`respondToConstatApproval({required String constatId, required bool accepted})`**

Returns `Future<bool>`. Validates: constat exists, current user is `approvalRequestedToUid`, status is `pending`. Updates Firestore at `users/{constat.userId}/constats/{constatId}`.

### UI additions to `ConstatDetailScreen`

- `_ApprovalStatusBanner` widget: color-coded (orange=pending, green=accepted, red=rejected), dark-mode safe
- Accept/Reject buttons — shown only when `approvalStatus == 'pending' && approvalRequestedToUid == currentUser.id`
- `_handleApprovalResponse()` function with loading/success/error SnackBars

### Firestore structures

**Constat document** (`users/{userId}/constats/{constatId}`):

```json
{
  "approvalStatus": "pending",
  "approvalRequestedToUid": "user_123",
  "approvalRequestedToInsuranceNumber": "INS-2026-0002",
  "approvalRequestedAt": "<timestamp>",
  "approvalRespondedAt": null,
  "approvalResponse": null
}
```

**Notification document** (`users/{targetUid}/notifications/{notificationId}`):

```json
{
  "id": "notification_...",
  "type": "constat_request",
  "title": "New constat request",
  "body": "A constat is waiting for your review.",
  "constatId": "constat_...",
  "read": false,
  "createdAt": "<timestamp>"
}
```

**Insurance lookup** (`insurance_users/{insuranceNumber}`):

```json
{ "uid": "...", "fullName": "...", "email": "...", "phone": "...", "createdAt": "<timestamp>" }
```

### Known limitations

- No FCM push notifications
- No real-time approval status updates
- Single approver only; no expiry

---

## Phase 5: Two-Party Completion Before Approval

**Date**: 2026-05-08
**Files changed**: 4 modified, 1 created

### Business rule

Party B (the approval target) must complete their own driver, vehicle, and insurance information — via OCR — before the Accept button becomes functional. Reject has no such requirement.

### Data model additions to `Constat`

```dart
final Map<String, dynamic>? partyBDriverSnapshot;
final Map<String, dynamic>? partyBVehicleSnapshot;
final Map<String, dynamic>? partyBInsuranceSnapshot;
final DateTime? partyBCompletedAt;
final String? partyBCompletedByUid;
```

All fields optional; backward compatible with existing constats.

### Provider methods added to `AppSessionProvider`

| Method | Description |
|---|---|
| `isPartyBInfoComplete(Constat)` | Validates fullName+licenseNumber, plateNumber+brand, insuranceNumber+companyName |
| `savePartyBDriverInfo({constatId, fullName, licenseNumber, nationalId, phoneNumber})` | Saves driver snapshot |
| `savePartyBVehicleInfo({constatId, plateNumber, brand, model, vin})` | Saves vehicle snapshot |
| `savePartyBInsuranceInfo({constatId, insuranceNumber, companyName, policyHolderName, policyType})` | Saves insurance snapshot and sets `partyBCompletedAt` |

`respondToConstatApproval()` (Phase 4) now checks `isPartyBInfoComplete()` before accepting.

### New screen: `PartyBInfoScreen`

**Route**: `/history/constat/{id}/party-b-info`

Three sections — Driver (Permis OCR), Vehicle (Carte Grise OCR), Insurance (Assurance OCR) — each reusing the existing `ocrServiceProvider` parsers without modification.

OCR methods: `_scanPermis()` reuses `parseDriverLicense()`, `_scanCarteGrise()` reuses `parseVehicleDocument()`, `_scanAssurance()` reuses `parseInsuranceDocument()`.

Save flow: saves driver → vehicle → insurance (last sets `partyBCompletedAt`), shows success SnackBar, pops to `ConstatDetailScreen`.

### UI additions to `ConstatDetailScreen`

- Party B Completion Section (visible when `approvalStatus == 'pending' && approvalRequestedToUid == currentUser.id`):
  - Blue info banner
  - `_PartyBCompletionStatus` widget (checkmarks per section)
  - "Complete my information" button navigating to `PartyBInfoScreen`
- Party B Information Display (visible when `partyBCompletedAt != null`): shows driver/vehicle/insurance summaries

### Firestore: Party B snapshots in constat document

```json
{
  "partyBDriverSnapshot": { "fullName": "...", "licenseNumber": "...", "nationalId": "...", "phoneNumber": "..." },
  "partyBVehicleSnapshot": { "plateNumber": "...", "brand": "...", "model": "...", "vin": "..." },
  "partyBInsuranceSnapshot": { "insuranceNumber": "...", "companyName": "...", "policyHolderName": "...", "policyType": "..." },
  "partyBCompletedAt": "<timestamp>",
  "partyBCompletedByUid": "user_456"
}
```

### Known limitations

- No real-time completion status updates
- Party B cannot edit information after completion
- No partial save (must complete all three sections in one session)
- Party A receives no notification when Party B completes

---

## Constraints Respected Across All Phases

- OCR parsers: completely reused, not modified
- ML Kit Entity Extraction: untouched
- Custom damage model/API: untouched
- Firebase Storage/photo persistence: untouched
- dart format: applied after each phase
- flutter analyze: no issues after each phase

---

*Consolidated from: `_presentation_hidden/PHASE_2_IMPLEMENTATION_REPORT.md`, `PHASE_2_QUICK_REFERENCE.md`, `PHASE_3_FREEZE_FIX_REPORT.md`, `PHASE_3_IMPLEMENTATION_REPORT.md`, `PHASE_3_LAYOUT_FIX_REPORT.md`, `PHASE_3_QUICK_REFERENCE.md`, `PHASE_4_IMPLEMENTATION_REPORT.md`, `PHASE_4_QUICK_REFERENCE.md`, `PHASE_5_IMPLEMENTATION_REPORT.md`, `PHASE_5_QUICK_REFERENCE.md`*
