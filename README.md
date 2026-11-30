# Sasa

A local-first day organiser. It reads the calendars and tasks you already keep in a CalDAV server (such as Radicale, directly or through DAVx⁵ on Android) and helps you use your free time: a morning brief, "I'm free, what now?" suggestions, and more. It is not meant to become another calendar.

## Development

Requirements: Flutter (stable), Android SDK with JDK 21, Linux desktop build
tools (clang, cmake, ninja, GTK 3 and libsecret headers: `libsecret-1-dev` on Debian/Ubuntu, `libsecret-devel` on Fedora), podman and podman-compose.

```bash
flutter pub get
tools/check.sh # format, analyze, all tests
(cd apps/app && flutter run -d linux)
(cd apps/app && flutter run -d android)
dart run sasa_cli:sasa --help
tools/radicale-test/up.sh # test CalDAV server on 127.0.0.1:5232
(cd packages/caldav && dart test -P integration) # needs the test server
```

## Data

- Your calendars and tasks stay where they are; Sasa only reads them.
- Sasa's own data (settings shared between devices, event logs, reports) goes in a `Sasa/` folder inside a folder you already sync (Syncthing or Nextcloud). Each device appends only to its own `Sasa/devices/<device-id>/log-YYYY-MM.jsonl`.
- Passwords never go in the synced folder.

See [How suggestions are picked](packages/core/README.md#how-suggestions-are-picked) for the rules behind "I'm free" and `sasa suggest`.

## Disclaimer

This app has been coded with the help of AI tools and I had no prior knowledge on Flutter and Dart
