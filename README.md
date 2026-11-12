# School Service Monitoring Mobile

A Flutter client for the School Service Monitoring system. It provides role-based mobile workflows for students, parents, drivers, and administrators.

## Requirements

- Flutter SDK with Dart compatible with the `^3.11.1` constraint in `pubspec.yaml`
- Android Studio and an Android SDK for Android development
- Access to an authorized School Service Laravel mobile API environment
- Local Firebase and Maps configuration for features that require those services; these credentials/configuration files are intentionally not included

## Run locally

```powershell
flutter pub get
flutter run --dart-define=MOBILE_API_BASE_URL=https://YOUR_LARAVEL_HOST/api/mobile
```

Replace the example host with an authorized development API host. The API URL must end in `/api/mobile`. To override the web URL used for links, also pass `--dart-define=MOBILE_WEB_BASE_URL=https://YOUR_LARAVEL_HOST`.

## Architecture and data

The Laravel API backed by MySQL is authoritative for application writes. Firestore is used by the mobile client for live bus-tracking snapshots; this app does not write application data directly to Firestore.

## Verification status

For this checkout, `flutter analyze --no-pub` and `flutter test --no-pub` passed during public preparation (47 tests). This does not verify connectivity to a configured Laravel environment, Firebase/Maps integration, production signing, or real-device behavior.

## Demo and screenshots

Use only authorized demo accounts and fabricated data. Before sharing screenshots, remove or obscure names, contact details, school identifiers, QR codes, device tokens, and live locations or routes. Do not commit credentials, signing files, local Firebase/Maps configuration, production data, or release binaries.
