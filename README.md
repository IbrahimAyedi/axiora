# Smart Constat Mobile App

Lightweight Flutter mobile foundation for an automotive and insurance inspection product.

## Start the local projects on Windows

From `Axiora_Project_Snapshots`, run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Start-Axiora.ps1
```

The launcher is also available directly in `smart_constat\Start-Axiora.ps1`.
It starts the OCR API, damage API, admin dashboard, Android emulator, and mobile
app. The mobile app is rebuilt so the saved `.env` is bundled, then installed
with `adb install -r` to retain the existing account and data. The admin uses
the production Angular configuration to connect to the same cloud Firebase
project as mobile; Firebase test emulators are not started.

- OCR: `http://10.0.2.2:5050`
- Damage: `http://10.0.2.2:5051`
- Admin: `http://localhost:4201`
- Logs: `smart_constat\build\launcher\`

Saved backend `.env` files supply credentials and settings without prompts.
Healthy services from these project folders are reused; changed backend
configuration is reloaded. Unidentified processes are never stopped.
`ocr_v2_poc` contains offline benchmarks, and the old admin Flask code is a
legacy reference, so neither is started as a service.

Useful options:

```powershell
.\Start-Axiora.ps1 -CheckOnly
.\Start-Axiora.ps1 -SkipMobile
.\Start-Axiora.ps1 -RestartBackends
.\Start-Axiora.ps1 -DeviceId emulator-5554
.\Start-Axiora.ps1 -AvdName Pixel_5
```

Python virtual environments and the trained damage weights must already be
installed. Missing admin dependencies are installed with `npm ci` from the
existing lockfile. Closing the launcher console leaves the services running.

## Current scope

- Mobile-only architecture
- Riverpod-ready state management foundation
- GoRouter-ready navigation foundation
- Dio-ready networking foundation
- Feature-first structure with clear `data`, `domain`, and `presentation` separation where needed
- Minimal placeholder screens and services only

## Folder philosophy

- `app/`: application shell, routing, theming, localization, and environment config
- `core/`: reusable cross-feature utilities, network, storage, services, widgets, and error primitives
- `features/`: feature-first modules, expanded into `data`, `domain`, and `presentation` only when the feature warrants it
- `generated/`: reserved for future code generation output

## Recommended dependencies for `pubspec.yaml`

```yaml
dependencies:
  flutter:
    sdk: flutter
  flutter_localizations:
    sdk: flutter
  cupertino_icons: ^1.0.8
  flutter_riverpod: ^2.6.1
  go_router: ^14.8.1
  dio: ^5.9.0
  intl: ^0.20.2

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0
```

## Suggested next steps

1. Install the recommended dependencies.
2. Add generated localization support if and when copy starts to grow.
3. Wire storage, permissions, camera, notifications, and ML Kit only when those workstreams begin.
4. Keep business logic inside feature modules, not inside `app/` or `core/`.

## Version de démonstration du 5 décembre 2026

Voir le [guide de livraison](docs/RELEASE_AXIORA_FINAL.md) pour l’arborescence, les configurations locales et le démarrage des composants.
