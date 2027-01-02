<p align="right">
  🌐 <strong>English</strong> · <a href="README.es.md">Español (ES)</a> · <a href="README.es-419.md">Español (LatAm)</a> · <a href="README.pt-BR.md">Português (BR)</a> · <a href="README.pt-PT.md">Português (PT)</a><br>
  <a href="README.fr.md">Français</a> · <a href="README.it.md">Italiano</a> · <a href="README.de.md">Deutsch</a> · <a href="README.pl.md">Polski</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.hi.md">हिन्दी</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.zh-Hans.md">简体中文</a>
</p>

<div align="center">

# OpenJump Studio

**Measure jump height, bar speed and joint angles with your iPhone.**

Record a video or pick one from Photos. Review each attempt frame by frame<br>
and track progress across sessions, even when you’re offline.

**[Download on the App Store](https://apps.apple.com/app/id6850424731)** · [OpenJump for Android](https://github.com/cortig00/OpenJump)

iOS 16+ · Free and open source · [GPL-3.0-or-later](LICENSE)

</div>

<p align="center">
  <img src="docs/screenshots/en-US/01_performance_lab.png" width="31%" alt="Replay a jump alongside jump height and bar speed results">
  <img src="docs/screenshots/en-US/02_jump_analysis.png" width="31%" alt="A 47.97 cm countermovement jump with takeoff and landing frames">
  <img src="docs/screenshots/en-US/03_velocity_training.png" width="31%" alt="Compare bar speed across five bench press repetitions">
</p>

<details>
<summary>More screenshots</summary>

<p align="center">
  <img src="docs/screenshots/en-US/04_video_analysis.png" width="31%" alt="Step through the video to mark takeoff and landing">
  <img src="docs/screenshots/en-US/05_rep_analysis.png" width="31%" alt="Calibrate the video using the weight plate diameter">
  <img src="docs/screenshots/en-US/06_philosophy.png" width="31%" alt="Choose a jump, strength, mobility or video analysis from the home screen">
</p>

</details>

## What you can measure

- **Jumps.** Mark takeoff and landing to estimate jump height from flight time. For drop jumps, also mark the first ground contact to see contact time and reactive strength index (RSI). You can also measure standing long jumps.
- **Bar speed (experimental).** Calibrate the video using a known distance, such as the diameter of a weight plate. The video Encoder tracks the bar so you can compare velocity, range of motion and velocity loss across reps.
- **Mobility and technique.** Mark joint angles on a frame, compare left and right sides or play two videos side by side to see how technique changes between attempts.

## Track progress

Save attempts by athlete, organise athletes into groups and compare results across sessions. Share a result card or PDF report, export measurements as CSV or import a backup from OpenJump for Android.

For more consistent results, keep the camera steady and use the same angle and test protocol each time. Frame selection and calibration affect the estimates. OpenJump is designed for sports performance and has no diagnostic purpose.

## Privacy

OpenJump runs on your device without an account, subscription, ads or analytics. You decide what to share. Manual backups are unencrypted, and iCloud device backups exclude videos archived in the app. Keep the originals or include the videos in a ZIP backup. See the [privacy policy](PRIVACY.md).

## Build from Linux

The iOS app uses SwiftUI and AVFoundation. Its measurement and storage code lives in the portable Swift package target `OpenJumpCore`.

The development setup uses Swift 6.4+, [xtool](https://xtool.sh) 1.25+ configured with the iOS SDK, SQLite development headers and `pkg-config`. The compatibility check also needs `llvm-objdump` and `llvm-nm`.

```bash
git clone https://github.com/cortig00/OpenJump-iOS.git
cd OpenJump-iOS
./scripts/check.sh
```

The script runs the portable tests, builds the iOS app and checks SwiftUI compatibility with iOS 16. Use `swift test` for the portable tests alone or `xtool dev run` to install on a connected iPhone after setting up signing.

## Support

[Report an issue](https://github.com/cortig00/OpenJump-iOS/issues/new) · [Email support](mailto:openjump.app@gmail.com) · [Support development](https://buymeacoffee.com/cortig00)

Please include the app version, iPhone model, iOS version and steps to reproduce the issue. Leave out personal information and private training videos.
