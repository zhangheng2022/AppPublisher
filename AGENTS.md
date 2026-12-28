# Repository Guidelines

## Project Structure

AppPublisher supports real publishing only. Enable store access per account. Preserve real drafts and batches during upgrades. See [architecture](docs/architecture.md) and [store research](docs/store-research.md).

- `lib/main.dart` starts Riverpod’s root `ProviderScope`. `lib/app/` owns localization, Forui themes and go_router configuration.
- `lib/ui/publisher_shell.dart` owns navigation and layout. Group pages under `lib/ui/features/`. Keep transient state local. Share state and dependencies through handwritten Riverpod providers. Keep shared types in `lib/data/models/`. Group `lib/data/repositories/` by accounts, packages, publishing and releases. Group `lib/data/services/` by database, packages, credentials, updates and stores.
- Native runners live in `windows/` and `macos/`. Keep icons in `windows/runner/resources/` and `macos/Runner/Assets.xcassets/`. Declare shared assets in `pubspec.yaml`.

## Local Development

Run Flutter 3.50.4 and Dart 3.14.4 from the root.

- `flutter pub get` resolves dependencies. Commit lockfile changes.
- `flutter run -d windows` or `flutter run -d macos` launches on the matching host.
- `dart format lib test tool` formats project code.
- `dart run tool/check.dart` checks formatting, strict `flutter_lints` analysis and tests. Fix the first failure and rerun.
- `flutter build windows --debug --no-pub` verifies Windows builds. Substitute `macos` on a Mac.

## Style and Tests

Use two spaces, `lower_snake_case.dart` filenames, `UpperCamelCase` types and `lowerCamelCase` members. Prefer `const`, Forui widgets, `context.theme` and Simplified Chinese UI copy.

Mirror source paths under `test/` with `_test.dart`. Run `flutter test test/ui/features/home/home_page_test.dart` for the workbench. Use `flutter_test`, isolated provider scopes and fakes. Use synthetic fixtures under `test/data/fixtures/` and temporary directories. Never open the real library in tests. Cover failure paths. No coverage threshold is configured.

## Agent Tools

Use Dart MCP or CLI checks. Follow `.agents/skills/`. Preserve vendor examples.

Run local Graphify on `lib/` with `--out build/graphify/before` and `--out build/graphify/after` for structural changes. Use Ponytail for simplicity and Impeccable for light, dark, keyboard and narrow-window checks. Otherwise inspect imports, callers, tests and Flutter renders.

## Commits and Pull Requests

每次开发完成并通过相关检查后，自动创建本地 Git 提交，无需再次询问。提交前核对暂存区，只提交本次任务的改动，保留其他未提交内容。仅在用户明确要求时推送到远端。

Git 提交标题和正文使用简体中文。标题用简短的动宾短语，例如 `统一桌面应用图标`。

In pull requests, describe behavior, link issues, list checks and platforms, and attach UI screenshots.

## Publishing Safety

Accept signed packages only. Never build or re-sign users’ apps. Keep secrets in `CredentialVault`. Test with synthetic accounts and mock HTTP. Keep channel protocols in `lib/data/services/stores/`. Never turn legacy simulation data into authorization or live tasks. Protect draft and pending task files. Recheck bindings and hashes on resume. Query uncertain requests without resending. Track reviews separately from uploads. Manual records cannot authorize release. Confirm Apple releases separately, recheck builds and persist intent before sending. Keep real packages, credentials and sensitive logs out of Git, tests and issues. Require explicit confirmation before uploads and flag review submissions.
