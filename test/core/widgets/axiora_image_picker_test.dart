import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:smart_constat/core/widgets/axiora_image_picker.dart';

void main() {
  const album = MethodChannel('axiora/demo_album');
  const systemPicker = MethodChannel('plugins.flutter.io/image_picker');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    messenger.defaultBinaryMessenger.setMockMethodCallHandler(album, null);
    messenger.defaultBinaryMessenger.setMockMethodCallHandler(
      systemPicker,
      null,
    );
  });

  testWidgets(
    'Android gallery reopens the private album and returns the selected file',
    (tester) async {
      var albumOpens = 0;
      final reads = <String>[];
      messenger.defaultBinaryMessenger.setMockMethodCallHandler(album, (
        call,
      ) async {
        switch (call.method) {
          case 'listPhotos':
            albumOpens++;
            return [
              {'id': '1', 'name': 'Permis.jpg'},
              {'id': '2', 'name': 'Assurance.jpg'},
            ];
          case 'thumbnail':
            return null;
          case 'readPhoto':
            reads.add(call.arguments['id'] as String);
            return '/cache/demo.jpg';
        }
        throw StateError(call.method);
      });
      final selected = <XFile?>[];
      await _pumpPicker(tester, selected);

      await _tap(tester, 'Galerie');
      expect(find.text('Permis.jpg'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('2')));
      await tester.pumpAndSettle();
      expect(reads, ['2']);
      expect(selected.single?.path, '/cache/demo.jpg');

      await _tap(tester, 'Galerie');
      expect(find.text('Permis.jpg'), findsOneWidget);
      expect(albumOpens, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android gallery stays in AXIORA when the folder grant is missing',
    (tester) async {
      final systemCalls = <MethodCall>[];
      messenger.defaultBinaryMessenger.setMockMethodCallHandler(systemPicker, (
        call,
      ) async {
        systemCalls.add(call);
        return null;
      });
      messenger.defaultBinaryMessenger.setMockMethodCallHandler(album, (
        call,
      ) async {
        expect(call.method, 'listPhotos');
        throw PlatformException(code: 'folder_unreadable');
      });
      final selected = <XFile?>[];
      await _pumpPicker(tester, selected);

      await _tap(tester, 'Galerie');
      expect(find.text('Album demo'), findsOneWidget);
      expect(
        find.text('L’accès en lecture à Pictures/demo est indisponible.'),
        findsOneWidget,
      );
      expect(find.byType(FilledButton), findsNothing);
      expect(selected, isEmpty);
      expect(systemCalls, isEmpty);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(selected, [null]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android camera still uses the system picker with the requested quality',
    (tester) async {
      final calls = <MethodCall>[];
      messenger.defaultBinaryMessenger.setMockMethodCallHandler(systemPicker, (
        call,
      ) async {
        calls.add(call);
        return '/cache/camera.jpg';
      });
      final selected = <XFile?>[];
      await _pumpPicker(tester, selected, source: ImageSource.camera);

      await _tap(tester, 'Caméra');
      expect(find.text('Album demo'), findsNothing);
      expect(calls.single.method, 'pickImage');
      expect(calls.single.arguments['source'], ImageSource.camera.index);
      expect(calls.single.arguments['imageQuality'], 82);
      expect(selected.single?.path, '/cache/camera.jpg');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}

Future<void> _pumpPicker(
  WidgetTester tester,
  List<XFile?> selected, {
  ImageSource source = ImageSource.gallery,
}) async {
  final picker = AxioraImagePicker();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected.add(
                await picker.pickImage(
                  context,
                  source: source,
                  imageQuality: 82,
                ),
              );
            },
            child: Text(source == ImageSource.camera ? 'Caméra' : 'Galerie'),
          ),
        ),
      ),
    ),
  );
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}
