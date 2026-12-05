import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/official_constat_form.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/widgets/app_button.dart';
import 'package:smart_constat/features/constat/presentation/screens/signature_capture_screen.dart';
import 'package:smart_constat/features/constat/presentation/widgets/form_drawing_pad.dart';
import 'package:smart_constat/features/history/presentation/screens/party_b_info_screen.dart';

class _PartyBSession extends AppSessionNotifier {
  @override
  AppSessionState build() {
    final date = DateTime(2026, 11, 1);
    return AppSessionState(
      currentUser: UserProfile(
        id: 'test-b',
        email: '',
        isEmailVerified: true,
        createdAt: date,
        updatedAt: date,
      ),
      crossUserReviewOwnerUid: 'test-a',
      crossUserReviewConstat: Constat(
        id: 'test-report',
        referenceNumber: 'TEST',
        userId: 'test-a',
        status: ConstatStatus.submitted,
        approvalRequestedToUid: 'test-b',
        approvalStatus: 'pending',
        photoScanIds: [],
        supportingDocumentScanIds: [],
        isAutoFilled: false,
        createdAt: date,
        updatedAt: date,
      ),
    );
  }
}

void main() {
  testWidgets(
    'Party B captures and modifies a signature separately from saving the report',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const PartyBInfoScreen(
              constatId: 'test-report',
              ownerUid: 'test-a',
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSessionProvider.overrideWith(_PartyBSession.new)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      Future<void> tap(String label) async {
        final text = find.text(label);
        await tester.ensureVisible(text);
        await tester.pumpAndSettle();
        await tester.tap(text);
        await tester.pumpAndSettle();
      }

      expect(find.byType(FormDrawingPad), findsNothing);
      await tap('Ajouter ma signature');
      expect(find.byType(SignatureCaptureScreen), findsOneWidget);
      final validate = find.widgetWithText(AppButton, 'Valider ma signature');
      expect(tester.widget<AppButton>(validate).onPressed, isNull);
      final canvas = find
          .descendant(
            of: find.byType(FormDrawingPad),
            matching: find.byType(CustomPaint),
          )
          .first;
      await tester.drag(canvas, const Offset(55, 17));
      await tester.pumpAndSettle();
      expect(tester.widget<AppButton>(validate).onPressed, isNotNull);
      await tap('Effacer');
      expect(tester.widget<AppButton>(validate).onPressed, isNull);
      await tester.drag(canvas, const Offset(48, -16));
      await tester.pumpAndSettle();
      await tap('Valider ma signature');
      expect(find.byType(PartyBInfoScreen), findsOneWidget);
      expect(find.byType(FormDrawingPad), findsNothing);
      final signed = tester
          .widget<SignaturePreview>(find.byType(SignaturePreview))
          .points;
      expect(signed, isA<List<FormPoint>>());
      await tap('Modifier ma signature');
      await tap('Effacer');
      await tap('Annuler');
      expect(
        tester.widget<SignaturePreview>(find.byType(SignaturePreview)).points,
        signed,
      );
    },
  );

  test(
    'Party B info save reports success only when all three saves succeed',
    () async {
      final calls = <String>[];

      final result = await savePartyBInfoSequentially(
        saveDriver: () async {
          calls.add('driver');
          return true;
        },
        saveVehicle: () async {
          calls.add('vehicle');
          return true;
        },
        saveInsurance: () async {
          calls.add('insurance');
          return true;
        },
      );

      expect(result, isTrue);
      expect(calls, ['driver', 'vehicle', 'insurance']);
    },
  );

  test('Party B info save stops after a driver failure', () async {
    final calls = <String>[];

    final result = await savePartyBInfoSequentially(
      saveDriver: () async {
        calls.add('driver');
        return false;
      },
      saveVehicle: () async {
        calls.add('vehicle');
        return true;
      },
      saveInsurance: () async {
        calls.add('insurance');
        return true;
      },
    );

    expect(result, isFalse);
    expect(calls, ['driver']);
  });

  test('Party B info save stops after a vehicle failure', () async {
    final calls = <String>[];

    final result = await savePartyBInfoSequentially(
      saveDriver: () async {
        calls.add('driver');
        return true;
      },
      saveVehicle: () async {
        calls.add('vehicle');
        return false;
      },
      saveInsurance: () async {
        calls.add('insurance');
        return true;
      },
    );

    expect(result, isFalse);
    expect(calls, ['driver', 'vehicle']);
  });

  test('Party B info save reports an insurance failure as failure', () async {
    final calls = <String>[];

    final result = await savePartyBInfoSequentially(
      saveDriver: () async {
        calls.add('driver');
        return true;
      },
      saveVehicle: () async {
        calls.add('vehicle');
        return true;
      },
      saveInsurance: () async {
        calls.add('insurance');
        return false;
      },
    );

    expect(result, isFalse);
    expect(calls, ['driver', 'vehicle', 'insurance']);
  });
}
