# Cross-Platform Comparison Report (Updated) — Android vs iOS (`v1.2.5`)

- **Date:** 2026-12-30
- **Shared Codebase:** Flutter (`InternPulse-main/lib/`, `pubspec.yaml`: `1.2.5+9`)
- **Shared Backend:** Supabase `https://ydigmtvjmutskcfnjxhh.supabase.co` (`28/28` tables RLS ON, `87/87` users in `auth.users`)

## Old APK vs New APK vs iOS Build Comparison

| Property | Original Android APK (Untouched) | New Android APK (`v1.2.5`) | iOS Unsigned IPA (`v1.2.5`) |
|---|---|---|---|
| **File** | `InternPulse-main/build/app/outputs/flutter-apk/app-release.apk` | `InternPulse-v1.2.5-release.apk` | `InternPulse-v1.2.5-unsigned.ipa` |
| **Package / Bundle ID** | `com.smvec.internpulse` | `com.smvec.internpulse` | `com.smvec.internpulse` |
| **Version Name** | `1.1.1` *(old)* | `1.2.5` | `1.2.5` |
| **Version / Build Code** | **`13`** | **`9`** *(⚠️ lower than `13` — bump to `14`!)* | `9` |
| **Size** | `54 MB` | `56 MB` | `9.0 MB` (`23.1 MB` `.app`) |
| **SHA-256** | `89909874...886f5d` | `e9595462...fb00d` | `5d04ef18...729e` |
| **Min / Target OS** | API `24` / API `36` | API `24` / API `36` | iOS `15.0` |
| **Backend** | Legacy pre-Supabase | Supabase `ydigmtvjmutskcfnjxhh` | Supabase `ydigmtvjmutskcfnjxhh` |
| **Signing** | Signed (existing) | Gradle release | **Unsigned** (needs Xcode team) |
| **Static Analysis / Tests** | N/A | `flutter analyze`: 0 issues; `flutter test`: 61/61 | `flutter analyze`: 0 issues; `flutter test`: 61/61 |
| **Device UI E2E** | **BLOCKED** (no device) | **BLOCKED** (no device) | **BLOCKED** (`Will's iPhone` unavailable) |
