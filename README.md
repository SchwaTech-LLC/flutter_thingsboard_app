## [ThingsBoard Mobile Application](https://thingsboard.io/products/mobile/) is an open-source project based on [Flutter](https://flutter.dev/)
Powered by [ThingsBoard](https://thingsboard.io) IoT Platform

Build your own IoT mobile application **with minimum coding efforts**

## Please be informed the Web platform is not supported, because it's a part of our main platform!

## Resources

- [Getting started](https://thingsboard.io/docs/mobile/getting-started/) - learn how to set up and run your first IoT mobile app
- [Customize your app](https://thingsboard.io/docs/mobile/customization/) - learn how to customize the app
- [Publish your app](https://thingsboard.io/docs/mobile/release/) - learn how to publish app to Google Play or App Store

## Live demo app

To be familiar with common app features try out our ThingsBoard Live mobile application available on Google Play and App Store
- [Get it on Google Play](https://play.google.com/store/apps/details?id=org.thingsboard.demo.app&pcampaignid=pcampaignidMKT-Other-global-all-co-prtnr-py-PartBadge-Mar2515-1)
- [Download on the App Store](https://apps.apple.com/us/app/thingsboard-live/id1594355695?itsct=apps_box_badge&amp;itscg=30200)

## Local instance setup

The Android/iOS [BLE Terminal](docs/ble-terminal.md) is available from **More**
after completing login. It includes a full-height transcript and persistent
command buttons. See its implementation notes and device validation checklist.

Fresh installations default to MonoHub Production (`https://monohub.schwatech.com`). Use the connection settings icon on the login screen to select MonoHub Development (`https://monohub-dev.schwatech.com`) or ThingsBoard Oracle (`https://thingsboard-oracle.schwatech.com`). Log out to change servers. The app clears the session and login form when switching and remembers the selected server. Production and Development have QR app-link configuration. Oracle supports selection from the login screen and would need server-side association files for verified QR app links.

The existing Android application ID is retained for in-place updates with the same signing key. Username/password login needs no mobile OAuth secret. Use the credentials and mobile OAuth configuration for the selected server.

### Android tester updates

Use [Firebase App Distribution](https://console.firebase.google.com/project/monohub-d0a6c/appdistribution)
for the registered Android app `com.schwatech.monohub.dev`. Enable the
[Firebase App Testers API](https://console.cloud.google.com/apis/library/firebaseapptesters.googleapis.com?project=monohub-d0a6c)
for that project and distribute signed APKs to invited testers.

```powershell
flutter build apk --release --no-tree-shake-icons --dart-define-from-file=config/thingsboard.local.json --dart-define=firebaseTesterBuild=true
```

Upload `build/app/outputs/flutter-apk/app-release.apk` to App Distribution.
Testers accept the invitation, install the first tester build, then tap
**Check for updates** on Login or **More** to enable updates with their invited
Google account. Signed-in testers also get a check when the app opens.
Firebase downloads the APK and Android asks the tester to confirm installation.
Each new release needs a higher build number and the same application ID and
signing certificate as the installed app. For a live test, distribute two
successive builds to the same tester and update from the first to the second.

Use the tester build flag for APKs distributed through Firebase. Standard
builds leave out the full self-update SDK. The selected ThingsBoard server
does not control these tester updates.

This repository is pinned to Flutter 3.29.0 and Dart 3.7 or newer. On Windows, install Flutter 3.29.0, Java 17, and the Android SDK with platform 35 and build-tools 35.0.0. Then verify the toolchain with:

```powershell
flutter doctor
```

Create a local, ignored instance configuration:

```powershell
Copy-Item config\thingsboard.local.example.json config\thingsboard.local.json
```

Edit `config\thingsboard.local.json`. The minimum value is `thingsboardApiEndpoint`, for example `https://tb.example.com` (do not append `/api`). The helper also uses the app name, Android/iOS application IDs, and app-link host to configure the native shells.

Prepare the local iOS xcconfig and run or build Android with:

```powershell
.\tool\prepare-thingsboard.ps1
.\tool\run-thingsboard.ps1 -Device <android-device-id>
.\tool\run-thingsboard.ps1 -BuildApk -Mode release
```

The app reads the same JSON through Flutter's `--dart-define-from-file`; the local file is ignored so OAuth app secrets are not committed. `thingsboardAndroidAppSecret` and `thingsboardIosAppSecret` are only needed when the instance uses the mobile OAuth/SSO flow. The example uses the existing Android package ID `com.schwatech.monohub.dev`, which matches the checked-in public Firebase client configuration. Changing that ID requires a matching Firebase registration.

Android push notifications are configured for production and were verified on a phone. Development push remains disabled; iOS Firebase is not configured. Automatic alarm notifications require Mobile app delivery in the corresponding ThingsBoard notification rules. Firebase administrator private keys belong only on the server, never in Git or the APK.

The APK helper disables icon tree shaking because the app uses dynamic icons. Release builds currently use the local debug signing key for testing; store distribution requires proper release signing. QR app-link domain association and iOS setup still require separate verification.
