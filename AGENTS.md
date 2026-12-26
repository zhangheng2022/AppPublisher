# Repository Guidelines

## Project Structure

AppPublisher is a Flutter desktop app for Windows and macOS. The current UI explains how to prepare signed packages. Package import, account management, and store uploads are still planned.

- `lib/main.dart` sets up Forui, Chinese localization, and system light and dark themes.
- `lib/home_page.dart` contains the interactive package guide. Its widget tests live in `test/home_page_test.dart`.
- `windows/` and `macos/` contain the native runners. App icons live in `windows/runner/resources/` and `macos/Runner/Assets.xcassets/`. Declare shared Flutter assets in `pubspec.yaml`.
- Consult `docs/store-research.md` for store permissions, review behavior, and validation plans.

## Build, Test, and Development Commands

Use Flutter 3.50.4 with Dart 3.14.4. Windows builds need Visual Studio with Desktop development with C++. macOS builds need Xcode.

Run these commands from the repository root.

- `flutter pub get` resolves dependencies.
- `flutter run -d windows` or `flutter run -d macos` launches the app on the corresponding host.
- `dart format lib test` formats Dart source and tests.
- `flutter analyze` checks the project against `analysis_options.yaml` and `flutter_lints`.
- `flutter test` runs the full suite.
- `flutter build windows` or `flutter build macos` builds a release for the host platform.

## Coding Style and Naming

Use two-space indentation, `lower_snake_case.dart` filenames, `UpperCamelCase` types, and `lowerCamelCase` members. Prefer `const` constructors where possible. Reuse Forui widgets and `context.theme` colors and typography. Keep user-facing copy in Simplified Chinese.

## Testing Guidelines

Use `flutter_test` and mirror source filenames under `test/` with the `_test.dart` suffix. Run a focused test with `flutter test test/home_page_test.dart`. Cover changed interactions and check dark mode and narrow windows for layout changes. No minimum coverage percentage is configured.

## Commits and Pull Requests

The only existing commit uses an imperative subject beginning with “Document AppPublisher scope”. Follow that pattern with a concise summary such as `Add package selection to the home page`.

Describe the change, link relevant issues, and list checks run and platforms tested. Include screenshots for visible UI changes.

## Security and Publishing

Accept pre-signed packages only. Never build or re-sign users’ apps. Keep real packages, keys, tokens, and sensitive logs out of Git and issues. Explicitly flag any upload that also submits an app for review.
