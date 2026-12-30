# iOS Build & Test Report — InternPulse (SMVMCH)

- **Date:** 2026-12-30
- **Branch / Version:** `origin-latest` (`1.2.5+9`, native `supabase_flutter: ^2.8.0`)
- **Bundle Identifier:** `com.smvec.internpulse`
- **Minimum iOS Version:** `15.0`
- **Xcode Used:** Xcode `27.3` (`27C47`), CocoaPods (`20` pods installed)
- **Built Artifact:** `InternPulse-main/build/ios/iphoneos/Runner.app` (**`23.1 MB`**, **UNSIGNED** release build)
- **Packaged Unsigned IPA:** `InternPulse-v1.2.5-unsigned.ipa` *(requires Apple signing before installing on an iPhone)*
- **Project Snapshot:** `IOS_APPLICATION/` *(local copy without `Pods/` or `.symlinks/`)*

## 1. Configuration Audit (`ios/Runner/Info.plist` & Xcode Project)

| Setting | Value | Status |
|---|---|---|
| Display Name | `InternPulse` | **PASS** |
| Bundle ID | `com.smvec.internpulse` | **PASS** |
| Min iOS Deployment Target | `15.0` | **PASS** |
| Location Usage Descriptions | WhenInUse, AlwaysAndWhenInUse, Temporary Full Accuracy | **PASS** |
| Background Modes | `location`, `fetch`, `remote-notification` | **PASS** |
| `BGTaskSchedulerPermittedIdentifiers` | `in.ac.smvmch.internpulse.geofence_check`, `window_sync` | **PASS** |
| Camera & Photo Library | `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription` | **PASS** |
| Export Compliance | `ITSAppUsesNonExemptEncryption = false` | **PASS** |
| Deep Link Scheme | `io.supabase.internpulse` | **PASS** |
| `DEVELOPMENT_TEAM` (on `origin-latest`) | Not set | **BLOCKED** |
| `GoogleService-Info.plist` (Firebase Push) | Missing in `ios/Runner/` | **BLOCKED** |

## 2. Test Case Results

| Test Case ID | Description | Expected Result | Actual Result | Status | Remarks |
|---|---|---|---|---|---|
| IOS-01 | `flutter pub get` (`v1.2.5`) | Resolves `supabase_flutter` & plugins | Succeeded (12s) | **PASS** | 16 deps updated |
| IOS-02 | `pod install` (`ios/`) | Installs all iOS CocoaPods | **`20` total pods installed** | **PASS** | Includes `app_links` & Firebase SDK |
| IOS-03 | `flutter analyze` | 0 errors/warnings | `No issues found! (ran in 4.5s)` | **PASS** | Clean Dart analysis |
| IOS-04 | `flutter test` | All mobile unit/widget tests pass | **`61 / 61` passed** | **PASS** | Shared `lib/` tests |
| IOS-05 | Unsigned Release build (`--release --no-codesign`) | Compiles `Runner.app` cleanly | **`Built build/ios/iphoneos/Runner.app (23.1MB)` in `43.0s`** | **PASS** | Xcode warnings: `UIScene`, `workmanager` SPM |
| IOS-06 | Signed IPA (`flutter build ipa`) | Signed `.ipa` ready for device/TestFlight | `DEVELOPMENT_TEAM` unset & no distribution profile on `origin-latest` | **BLOCKED** | Select Team in Xcode & re-run `flutter build ipa` |
| IOS-07 | iOS Simulator build & UI test | Runs on iOS Simulator | Xcode `27.3` `CoreSimulator` mismatch (`1174.21.0` vs `1215.3.0`) | **BLOCKED** | Update Simulator runtime in Xcode |
| IOS-08 | Physical iPhone launch & E2E (`v1.2.5`) | Installs & tests Student/Mentor/HOD | `Will's iPhone` currently `unavailable` (disconnected) | **BLOCKED** | Reconnect iPhone via USB, sign in Xcode, press Run |

## 3. Summary
The **iOS `v1.2.5` application builds cleanly in Release mode (`23.1 MB`, `43.0s`)** with `0` analyzer issues and `61/61` Flutter unit tests passing. **A signed IPA was NOT generated** because `DEVELOPMENT_TEAM` and a provisioning profile for `origin-latest` (`com.smvec.internpulse`) must be selected in Xcode, and `Will's iPhone` is currently disconnected. Follow `BUILD_INSTRUCTIONS.md` to sign and install.
