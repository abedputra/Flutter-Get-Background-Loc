# Development & releasing

## Development

```bash
flutter pub get
flutter analyze
flutter test                       # EKF, gating, indoor/held/anchor, motion, barometer, mock, upload
dart format --line-length 100 lib test example/lib example/test
cd example && flutter run          # example app
cd example && flutter build apk --debug
cd example && flutter build ios --no-codesign --debug
```

## Releasing

Published versions cannot be deleted from pub.dev (they can only be retracted within 7 days), so check
`pubspec.yaml` and `CHANGELOG.md` before every release.

**First release (manual, done).** The first version (0.11.0) was published from a local checkout; pub.dev
requires this once before automated publishing can be enabled:

```bash
dart pub publish --dry-run   # must report 0 warnings
dart pub publish
```

**Enable automated publishing (once, on pub.dev).** On pub.dev open the package page, **Admin** tab,
**Automated publishing**, enable **Publishing from GitHub Actions** with repository
`abedputra/Flutter-Get-Background-Loc` and tag pattern `v{{version}}`.

**Every next release.** `.github/workflows/publish.yml` runs on a pushed tag `vX.Y.Z`: it checks that
the tag matches the `pubspec.yaml` version, then runs `flutter analyze`, `flutter test` and
`dart pub publish --force` with a GitHub OIDC token (no secrets needed).

1. Bump `version:` in `pubspec.yaml` (for example `0.11.2`) and add a `## 0.11.2` entry to `CHANGELOG.md`.
2. Commit and push to `main` (`.github/workflows/ci.yml` runs the format check, analyze, tests and a
   publish dry run on every push and pull request).
3. Tag and push the tag; the tag must equal the pubspec version with a `v` prefix:

   ```bash
   git tag v0.11.2 && git push origin v0.11.2
   ```
