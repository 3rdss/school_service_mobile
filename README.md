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

## Screenshots

<table>
  <tr>
    <th>Mobile App Login</th>
    <th>Super Admin Dashboard</th>
    <th>Student Dashboard &amp; Timer</th>
  </tr>
  <tr>
    <td><img width="720" height="1612" alt="d538e31f-ce36-4102-84f9-12c8a6c84033" src="https://github.com/user-attachments/assets/103c793a-9431-42f3-b2ca-7b0ae1bc3c39" />
</td>
    <td><img width="720" height="1612" alt="6d42e8bc-a2fb-4c0f-9abf-1d563df071eb" src="https://github.com/user-attachments/assets/2c2c0761-1d51-4583-bac1-90279113c62c" />

</td>
    <td><img width="720" height="1612" alt="f9c9385d-8783-4a39-a603-e209055b3770" src="https://github.com/user-attachments/assets/6f4867d5-e71e-4661-a951-1125bbe768d4" />
</td>
  </tr>
</table>

<table>
  <tr>
    <th>Driver Pickup Requests</th>
    <th>Student Live Tracking</th>
    <th>Parent Live Tracking</th>
  </tr>
  <tr>
    <td><img width="1376" height="3080" alt="Gemini_Generated_Image_h7zbbyh7zbbyh7zb" src="https://github.com/user-attachments/assets/b39bd65f-ca81-4d78-902d-e3ad70d2b5e7" />

</td>
    <td><img width="1376" height="3080" alt="Gemini_Generated_Image_2xs10d2xs10d2xs1" src="https://github.com/user-attachments/assets/c4943099-4da0-40b8-b9e7-8dea4e1dd3a3" />
</td>
    <td><img width="720" height="1612" alt="57e24a7a-fb6a-43c8-b5f8-1275285c73c3" src="https://github.com/user-attachments/assets/f1212ecc-ecbd-482e-9984-493233310e64" />
</td>
  </tr>
</table>
