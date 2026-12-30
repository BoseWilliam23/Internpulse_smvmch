# Mobile Bug & Verification Report (Updated) — InternPulse (SMVMCH)

- **Date:** 2026-12-30
- **Scope:** Flutter `1.2.5+9` (`lib/`, `ios/`, `android/`) + Original APK (`v1.1.1`, untouched) + New APK (`v1.2.5`, separate file)
- **Zero Git commits/pushes, zero DB writes, zero credentials exposed.**

| Bug ID | Platform | Severity | Issue | Investigation / Action | Status |
|---|---|---|---|---|---|
| **MOB-001** | Android | **High** | Original `app-release.apk` (`v1.1.1`) was outdated (pre-Supabase) | Built fresh **`InternPulse-v1.2.5-release.apk`** (`56M`, `235.9s`); **original `app-release.apk` restored untouched** (SHA-256 verified) | **FIXED** *(separate new build created)* |
| **MOB-002** | iOS | **High** | Missing `ios/Runner/GoogleService-Info.plist` | Requires Firebase Console download (cannot invent credentials) | **BLOCKED** *(external Firebase file)* |
| **MOB-003** | iOS | **High** | `DEVELOPMENT_TEAM` unset in `origin-latest` `project.pbxproj` | Requires Apple Developer Team selection in Xcode (cannot invent credentials) | **BLOCKED** *(external Apple signing)* |
| **MOB-004** | iOS | **Medium** | `workmanager` `0.6.0` lacks Swift Package Manager support | Upstream plugin limitation; CocoaPods (`20` pods) builds cleanly | **OPEN** *(upstream plugin)* |
| **MOB-005** | iOS | **Medium** | Flutter `UIScene` lifecycle migration warning | Left untouched to avoid risking plugin registration without physical device test | **OPEN** *(future deprecation)* |
| **MOB-006** | iOS | **Medium** | Host Xcode `27.3` `CoreSimulator` mismatch (`1174.21.0` vs `1215.3.0`) | Requires Xcode Simulator runtime update in macOS Settings | **BLOCKED** *(host environment)* |
| **MOB-007** | Both | **Medium** | `SharedPreferences` used in `mobile_workmanager_service.dart` | Verified: stores only queued check coordinates (zero passwords/tokens) and **already clears on logout/session end** (`clearOfflineQueue()`) | **ACCEPTED / LOW RISK** |
| **MOB-008** | Both | **Low** | `SupabaseConfig` default fallback URL/publishable key | Documented `--dart-define` override in `BUILD_INSTRUCTIONS.md` | **OPEN** *(CI hygiene)* |
| **MOB-009** | Android | **Low** | `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` permission | Required for institutional/sideloaded background checks | **OPEN** *(remove only for Play Store)* |
| **MOB-010** | iOS | **Low** | CocoaPods `Pods-Runner.profile.xcconfig` warning | Added `ios/Flutter/Profile.xcconfig` including `Pods-Runner.profile.xcconfig` + `Generated.xcconfig` | **FIXED** |
| **MOB-011** | Android | **High** | **Version code downgrade caught in APK comparison:** Old `v1.1.1` has `versionCode='13'`, new `v1.2.5` has `versionCode='9'` | Installing `v1.2.5` over `v1.1.1` on an Android device will fail with `INSTALL_FAILED_VERSION_DOWNGRADE`. Bump `pubspec.yaml` to **`1.2.5+14`** before rebuilding for rollout. | **OPEN** *(new catch)* |

## Verified Outputs (SHA-256)
- **Original APK (untouched):** `InternPulse-main/build/app/outputs/flutter-apk/app-release.apk` (`54M`, `v1.1.1 (13)`) — `899098746b0773832d7c03e269d85597f5770d79aad55cd43ad63018aa886f5d`
- **Original APK Backup:** `backups/android-v1.1.1/app-release.apk` (`54M`) — `899098746b0773832d7c03e269d85597f5770d79aad55cd43ad63018aa886f5d`
- **New Android APK:** `InternPulse-v1.2.5-release.apk` (`56M`, `v1.2.5 (9)`) — `e95954621d2ae48d9add1d675a9d833f490f465c6487de2bf44903ec3c0fb00d`
- **iOS Unsigned IPA:** `InternPulse-v1.2.5-unsigned.ipa` (`9.0M`, `v1.2.5 (9)`) — `5d04ef1806098c088d9956536307b1e9ba3b95eebcd1980a3f4fd31c22a8729e`

## Test Summary (Actual Executed Results)
| Check | Status | Result |
|---|---|---|
| `flutter analyze` | **PASS** | `No issues found! (ran in 3.5s)` |
| `flutter test` | **PASS** | `61 / 61` tests passed |
| Android `v1.2.5` Release APK build | **PASS** | Built cleanly in `235.9s` (`56M`) |
| iOS `v1.2.5` Release unsigned build | **PASS** | Built cleanly in `43.0s` (`23.1MB` `Runner.app` → `9.0M` `.ipa`) |
| Supabase Backend / RLS E2E (Shared) | **PASS** | Mentor (`venkat`) sees `85` students; Student (`23UCCT001`) sees only `1` own row; `28/28` tables RLS ON |
| Android & iOS physical device UI tests | **BLOCKED** | No Android device/emulator or physical iPhone currently connected |
| Signed iOS IPA export | **BLOCKED** | Requires Apple Developer Team / provisioning profile in Xcode |
