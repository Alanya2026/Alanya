# Talky Chat Application

A modern, beautifully designed chat application built with Flutter.

## Features
- **Authentication**: Seamless Login and Sign Up.
- **Home Navigation**: Bottom Navigation connecting Chats, Calls, Meets, and Profile.
- **Chats**: View recent conversations and send messages with a clean UI.
- **Calls**: View call history.
- **Meets**: Secure video meetings.
- **Profile**: Manage your account and settings.

## Getting Started
To run this project locally, ensure you have Flutter installed.

1. Clone this repository
2. Run `flutter pub get`
3. Run `flutter run --flavor apk` on Android (`flutter run` on iOS)

## Versions Android (01/01/2027)

Deux variantes, à nommer à chaque build Android (android/app/build.gradle.kts) :

- `apk` : l'APK du site alanyabox.com/android, identifiant `com.alanya237.alanya`
  (`flutter build apk --flavor apk`, android-release.yml à chaque push sur main) ;
- `play` : la version Google Play, identifiant `com.alanyabox.com`, sans prix ni
  achat dans l'application (`flutter build appbundle --flavor play`,
  play-release.yml, lancé à la main).

La version iOS est celle de l'App Store : elle non plus ne montre ni prix ni
achat (lib/core/config/canal_app.dart).
