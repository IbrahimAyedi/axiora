import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/features/auth/presentation/screens/login_screen.dart';
import 'package:smart_constat/features/auth/presentation/screens/register_screen.dart';
import 'package:smart_constat/features/auth/presentation/widgets/auth_form.dart';
import 'package:smart_constat/features/auth/presentation/widgets/auth_glass_surface.dart';

const _captureDirectory = String.fromEnvironment('AXIORA_AUTH_CAPTURE_DIR');
const _frameKey = ValueKey('auth-frame');
const _createLink = 'Créer un compte';
const _createCta = 'Créer mon compte';
const _loginCta = 'Se connecter';
const _forgotPassword = 'Mot de passe oublié ?';

void main() {
  for (final (width, scale) in [
    (320.0, 1.0),
    (360.0, 1.0),
    (393.0, 1.0),
    (412.0, 1.0),
    (320.0, 1.4),
    (360.0, 1.4),
    (393.0, 1.4),
    (412.0, 1.4),
    (320.0, 2.0),
  ]) {
    testWidgets(
      'Auth actions stay reachable at ${width.toInt()} dp and ${scale}x text',
      (tester) async {
        final router = await _openAuth(tester, width: width, textScale: scale);
        final fields = find.byType(TextFormField);
        expect(fields, findsNWidgets(2));
        await tester.ensureVisible(fields.first);
        await tester.enterText(fields.first, 'essai@example.invalid');
        await tester.ensureVisible(fields.last);
        await tester.enterText(fields.last, 'mot-de-passe-synthetique');
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        await _reach(tester, find.byTooltip('Afficher le mot de passe'));
        await tester.tap(find.byTooltip('Afficher le mot de passe'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).last)
              .obscureText,
          isFalse,
        );
        await _reach(tester, find.text(_loginCta));
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();

        await _reach(tester, find.text(_createLink));
        await tester.tap(find.text(_createLink));
        await tester.pumpAndSettle();
        expect(router.canPop(), isTrue);
        final back = find.widgetWithText(OutlinedButton, 'Retour');
        _expectSafeTarget(tester, back);
        expect(
          fields,
          findsNWidgets(
            LocalBackendConfig.enabled && LocalBackendConfig.isE2E ? 3 : 7,
          ),
        );

        await tester.ensureVisible(fields.last);
        await tester.enterText(fields.last, 'confirmation-synthetique');
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        await _reach(tester, find.byTooltip('Afficher la confirmation'));
        await tester.tap(find.byTooltip('Afficher la confirmation'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).last)
              .obscureText,
          isFalse,
        );
        await _reach(tester, find.text(_createCta));
        await tester.tap(find.text(_createCta));
        await tester.pumpAndSettle();
        expect(find.text('Passwords do not match'), findsOneWidget);
        expect(find.byType(RegisterScreen), findsOneWidget);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();

        final loginLink = find.widgetWithText(TextButton, _loginCta);
        await _reach(tester, loginLink);
        _expectSafeTarget(tester, loginLink);
        await tester.tap(loginLink);
        await tester.pumpAndSettle();
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(
          tester.widget<TextFormField>(fields.first).controller!.text,
          'essai@example.invalid',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Registration can return to Login with and without a stack', (
    tester,
  ) async {
    final router = await _openAuth(
      tester,
      width: 320,
      initialLocation: RouteNames.registerPath,
    );
    final back = find.widgetWithText(OutlinedButton, 'Retour');
    expect(router.canPop(), isFalse);
    _expectSafeTarget(tester, back);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);

    await _reach(tester, find.text(_createLink));
    await tester.tap(find.text(_createLink));
    await tester.pumpAndSettle();
    expect(router.canPop(), isTrue);
    _expectSafeTarget(tester, back);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);

    router.go(RouteNames.registerPath);
    await tester.pumpAndSettle();
    expect(router.canPop(), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Login associates visible labels with editable controls', (
    tester,
  ) async {
    await _openAuth(tester, width: 393);
    final fields = find.byType(EditableText);
    expect(
      tester.getSemantics(fields.first).label.split('\n').first,
      'Adresse e-mail',
    );
    expect(
      tester.getSemantics(fields.last).label.split('\n').first,
      'Mot de passe',
    );
  });

  testWidgets('Login glass is clipped and field focus remains visible', (
    tester,
  ) async {
    await _openAuth(tester, width: 393);
    final filter = find.byType(BackdropFilter);
    expect(filter, findsOneWidget);
    final clip = find.ancestor(of: filter, matching: find.byType(ClipRRect));
    expect(clip, findsOneWidget);
    expect(tester.getRect(clip), tester.getRect(filter));
    expect(
      tester.getTopLeft(find.byType(SingleChildScrollView)).dy,
      tester.view.padding.top,
    );
    expect(
      tester.getSize(clip).width,
      lessThan(tester.view.physicalSize.width),
    );
    expect(
      tester.widget<BackdropFilter>(filter).enabled,
      AuthGlassSurface.blurEnabled,
    );

    final field = find.byType(TextFormField).first;
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    final decoration = tester.widget<InputDecorator>(
      find.descendant(of: field, matching: find.byType(InputDecorator)),
    );
    final idle = decoration.decoration.enabledBorder! as OutlineInputBorder;
    final focused = decoration.decoration.focusedBorder! as OutlineInputBorder;
    expect(decoration.isFocused, isTrue);
    expect(focused.borderSide.width, greaterThan(idle.borderSide.width));
  });

  testWidgets('Auth submit remains disabled during loading', (tester) async {
    var presses = 0;
    Widget button({required bool submitting, required bool reduceMotion}) =>
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData().copyWith(
                disableAnimations: reduceMotion,
              ),
              child: AuthSubmitButton(
                label: _loginCta,
                progressLabel: 'Connexion…',
                submitting: submitting,
                onPressed: () => presses++,
              ),
            ),
          ),
        );
    final first = find.byType(FilledButton);
    await tester.pumpWidget(button(submitting: false, reduceMotion: false));
    await tester.tap(first);
    expect(presses, 1);
    await tester.pumpWidget(button(submitting: true, reduceMotion: false));
    expect(tester.widget<FilledButton>(first).onPressed, isNull);
    expect(find.text('Connexion…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(first);
    expect(presses, 1);
    await tester.pumpWidget(button(submitting: true, reduceMotion: true));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.hourglass_top_rounded), findsOneWidget);
  });

  testWidgets(
    'Password recovery fits with the keyboard or retains local feedback',
    (tester) async {
      await _openAuth(tester, width: 320, textScale: 1.4);
      final email = find.byType(TextFormField).first;
      await tester.ensureVisible(email);
      await tester.enterText(email, 'essai@example.invalid');
      await _reach(tester, find.text(_forgotPassword));
      await tester.tap(find.text(_forgotPassword));
      await tester.pumpAndSettle();
      if (LocalBackendConfig.enabled) {
        expect(
          find.text('Réinitialisation indisponible en mode local.'),
          findsOneWidget,
        );
      } else {
        final dialog = find.byType(Dialog);
        expect(dialog, findsOneWidget);
        final filters = find.byType(BackdropFilter, skipOffstage: false);
        expect(filters, findsNWidgets(2));
        final modalFilter = find.descendant(of: dialog, matching: filters);
        expect(
          tester.widget<BackdropFilter>(modalFilter).enabled,
          AuthGlassSurface.blurEnabled,
        );
        expect(
          tester
              .widgetList<BackdropFilter>(filters)
              .where((filter) => filter.enabled),
          hasLength(AuthGlassSurface.blurEnabled ? 1 : 0),
        );
        final field = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        expect(
          tester.widget<TextField>(field).controller!.text,
          'essai@example.invalid',
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        final cancel = find.text('Annuler');
        await _reach(tester, find.text('Envoyer'));
        await _reach(tester, cancel);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(
          tester.widget<BackdropFilter>(filters).enabled,
          AuthGlassSurface.blurEnabled,
        );
      }
    },
  );

  testWidgets('Capture Auth with bundled fonts and hero', (tester) async {
    await tester.runAsync(() async {
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      final inter = FontLoader('Inter');
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
      }
      await inter.load();
    });

    final router = await _openAuth(tester, width: 393);
    final hero = find.byWidgetPredicate(
      (widget) => widget is RawImage && widget.image?.width == 1200,
    );
    for (var attempt = 0; attempt < 20 && hero.evaluate().isEmpty; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(hero, findsOneWidget);
    await _capture(tester, 'connexion-393');
    if (!LocalBackendConfig.enabled) {
      await tester.tap(find.text(_forgotPassword));
      await tester.pumpAndSettle();
      await _capture(tester, 'mot-de-passe-oublie-393');
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
    }
    router.go(RouteNames.registerPath);
    await tester.pumpAndSettle();
    await _capture(tester, 'inscription-393');
    await _reach(tester, find.widgetWithText(TextButton, _loginCta));
    await _capture(tester, 'inscription-393-bas');
    for (final size in const [Size(320, 680), Size(360, 800), Size(412, 892)]) {
      tester.view.physicalSize = size;
      router.go(RouteNames.loginPath);
      await tester.pumpAndSettle();
      expect(find.text(_createLink).hitTestable(), findsOneWidget);
      await _capture(tester, 'connexion-${size.width.toInt()}');
      router.go(RouteNames.registerPath);
      await tester.pumpAndSettle();
      await _capture(tester, 'inscription-${size.width.toInt()}');
    }
    expect(tester.takeException(), isNull);
  }, skip: _captureDirectory.isEmpty);
}

Future<GoRouter> _openAuth(
  WidgetTester tester, {
  required double width,
  double textScale = 1,
  String initialLocation = RouteNames.loginPath,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, width == 320 ? 680 : 851);
  tester.view.padding = const FakeViewPadding(top: 28, bottom: 24);
  tester.view.viewPadding = tester.view.padding;
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: RouteNames.loginPath,
        builder: (_, _) => const LoginScreen(),
      ),
      GoRoute(
        path: RouteNames.registerPath,
        builder: (_, _) => const RegisterScreen(),
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    tester.view.reset();
  });
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => RepaintBoundary(
          key: _frameKey,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: true,
            ),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _reach(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void _expectSafeTarget(WidgetTester tester, Finder finder) {
  final bounds = tester.getRect(finder);
  final size = tester.view.physicalSize;
  expect(bounds.height, greaterThanOrEqualTo(48));
  expect(bounds.width, greaterThanOrEqualTo(48));
  expect(bounds.left, greaterThanOrEqualTo(16));
  expect(bounds.right, lessThanOrEqualTo(size.width - 16));
  expect(bounds.top, greaterThanOrEqualTo(tester.view.padding.top));
  expect(
    bounds.bottom,
    lessThanOrEqualTo(size.height - tester.view.padding.bottom),
  );
  expect(finder.hitTestable(), findsOneWidget);
}

Future<void> _capture(WidgetTester tester, String name) async {
  final frame = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_frameKey),
  );
  await tester.runAsync(() async {
    final picture = await frame.toImage(pixelRatio: 2);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    final target = Directory(_captureDirectory)..createSync(recursive: true);
    await File('${target.path}/$name.png').writeAsBytes(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    picture.dispose();
  });
}
