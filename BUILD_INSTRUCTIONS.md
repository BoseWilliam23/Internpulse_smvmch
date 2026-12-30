# Build Instructions — iOS (IPA) & Android (APK)

All builds reuse the shared Flutter **`1.2.5+9`** codebase in `InternPulse-main/`.

> **Do NOT push, commit, or publish** until signing, Firebase config, and device testing are complete.

## 1. Prerequisites
- **Flutter SDK** (`flutter --version`)
- **macOS + Xcode** (for iOS builds) + **CocoaPods** (`pod --version`)
- **Android SDK** + JDK (for Android APK/AAB builds)
- Apple Developer account (paid team for Push Notifications / TestFlight / App Store; free Personal Team works for 7-day local install without Push Notifications)

## 2. Install Dependencies
```bash
cd /Users/wills/Downloads/Intern_smvmch/Intern_smvmch/InternPulse-main
flutter pub get
cd ios && pod install && cd ..
```

## 3. Build Signed iOS IPA (for iPhone / TestFlight / Ad-Hoc)
1. *(Optional for push notifications)* Place your Firebase **`GoogleService-Info.plist`** into `InternPulse-main/ios/Runner/`.
2. Open the Xcode **workspace** (NOT `.xcodeproj`):
   ```bash
   open /Users/wills/Downloads/Intern_smvmch/Intern_smvmch/InternPulse-main/ios/Runner.xcworkspace
   ```
3. Select **Runner** project → **TARGETS → Runner → Signing & Capabilities**:
   - Check **Automatically manage signing**.
   - Select your **Apple Developer Team**.
   - *If using a free Personal Team:* remove **Push Notifications** capability and uncheck **Remote Notifications** in **Background Modes**.
4. Build the signed IPA:
   ```bash
   cd /Users/wills/Downloads/Intern_smvmch/Intern_smvmch/InternPulse-main
   flutter build ipa --release \
     --dart-define=SUPABASE_URL=https://ydigmtvjmutskcfnjxhh.supabase.co \
     --dart-define=SUPABASE_ANON_KEY=<YOUR_PUBLISHABLE_KEY>
   ```
   Output: `build/ios/ipa/internpulse.ipa`

### Alternative: Unsigned Release Build (for verification without signing identity)
```bash
flutter build ios --release --no-codesign
```
*(Cannot be installed on a physical iPhone until signed via Xcode or Apple Developer provisioning profile.)*

## 4. Install Directly to Connected iPhone via Xcode / `devicectl`
- Plug in your iPhone via USB (unlock + tap **Trust**).
- Press **Play (`⌘R`)** in Xcode with **Release** scheme (debug builds cannot launch standalone from the home screen on iOS 14+).
- First time on iPhone: **Settings → General → VPN & Device Management → Trust** your developer profile.

## 5. Build Updated Android APK (`v1.2.5`, separate from old backup)
```bash
cd /Users/wills/Downloads/Intern_smvmch/Intern_smvmch/InternPulse-main
flutter build apk --release --split-per-abi \
  --dart-define=SUPABASE_URL=https://ydigmtvjmutskcfnjxhh.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<YOUR_PUBLISHABLE_KEY>
```
*(Back up `build/app/outputs/flutter-apk/app-release.apk` first if you want to keep the old `v1.1.1` APK.)*
