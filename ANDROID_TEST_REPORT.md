# Android APK Analysis & Test Report — InternPulse (SMVMCH)

- **Date:** 2026-12-30
- **Existing APK Inspected:** `InternPulse-main/build/app/outputs/flutter-apk/app-release.apk`
- **Action:** Read-only inspection (existing APK **NOT** modified, overwritten, or deleted)
- **Framework:** Flutter (shared `lib/` codebase for Android & iOS)

## 1. Existing APK Metadata (`aapt dump badging`)

| Property | Value |
|---|---|
| **File Size** | `54 MB` (universal); split APKs also present (`arm64-v8a`: `20M`, `armeabi-v7a`: `17M`, `x86_64`: `21M`, `debug`: `180M`) |
| **Build Date** | `2026-12-01` |
| **SHA-256** | `899098746b0773832d7c03e269d85597f5770d79aad55cd43ad63018aa886f5d` |
| **Package Name** | `com.smvec.internpulse` |
| **Version** | `versionName='1.1.1'`, `versionCode='13'` *(**OUTDATED** vs current source `1.2.5+9`)* |
| **SDK Levels** | `minSdkVersion='24'` (Android 7.0), `targetSdkVersion='36'` (Android 16) |
| **ABIs Bundled** | `arm64-v8a`, `armeabi-v7a`, `x86_64` |
| **App Label** | `InternPulse` |
| **Security Flags (`AndroidManifest.xml`)** | `android:allowBackup="false"`, `android:usesCleartextTraffic="false"` |
| **Deep Link Scheme** | `io.supabase.internpulse://login-callback` (`autoVerify="true"`) |

## 2. Permissions Inspected
- `INTERNET`, `ACCESS_NETWORK_STATE`
- `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`
- `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`
- `POST_NOTIFICATIONS`, `CAMERA`, `WAKE_LOCK`, `RECEIVE_BOOT_COMPLETED`
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` *(note: restricted for Google Play — institutional/managed distribution only)*

## 3. Test Case Results

| Test Case ID | Description | Expected Result | Actual Result | Status | Remarks |
|---|---|---|---|---|---|
| AND-01 | APK integrity & ABI check | Valid ZIP/DEX, ARM64/ARMv7/x86_64 `.so` | 3 ABIs (5 libs each), `classes.dex` & logo assets present | **PASS** | SHA-256 recorded |
| AND-02 | Manifest security flags | `allowBackup="false"`, `usesCleartextTraffic="false"` | Both flags set `false` | **PASS** | HTTPS enforced |
| AND-03 | APK version matches current source | Matches `pubspec.yaml` (`1.2.5+9`) | APK is `1.1.1 (13)` from Dec 1, 2026 | **FAIL** | Pre-Supabase migration build; needs fresh rebuild |
| AND-04 | Flutter static analysis (`flutter analyze`) | 0 errors/warnings | `No issues found! (ran in 4.5s)` | **PASS** | Verified on `v1.2.5` source |
| AND-05 | Flutter unit & widget tests (`flutter test`) | All tests pass | `61 / 61` passed (`All tests passed!`) | **PASS** | Includes GPS, models, notifications, splash |
| AND-06 | Runtime APK install & launch | Installs on Android device/emulator | No Android device/emulator connected (`adb devices` empty) | **BLOCKED** | Connect phone/emulator to run UI E2E |
| AND-07 | Login/Logout & Role Dashboards (APK UI) | Student, Mentor, HOD flows work | No Android device attached | **BLOCKED** | Re-test after rebuilding `v1.2.5` APK |
| AND-08 | Attendance, daily logs, file upload, back button | End-to-end verified on device | No Android device attached | **BLOCKED** | Required on physical Android hardware |

## 4. Summary
The existing `app-release.apk` is structurally valid and has good manifest security (`allowBackup=false`, `usesCleartextTraffic=false`), **but it is outdated (`v1.1.1`, built Dec 1 before the `v1.2.5` Supabase migration)** and cannot be verified interactively here without a connected Android device/emulator. Current `v1.2.5` source passes `flutter analyze` (**0 issues**) and `flutter test` (**61/61 passed**).
