# Changelog

All notable changes to **OpenJump Studio for iOS** are documented in this file.

## 1.2 (build 18)

- **Fine timeline scrubbing:** Zoom into a 1-second window while paused to pinpoint exact frames in long 240 fps videos.
- **Editable training date:** Edit the training date in Jumps and Encoder, prefilled automatically from the video capture date.
- **Drop Jump improvements:** Early box-height validation, inline editing during analysis without losing marks, and improved unit-conversion precision.
- **Result clarity & accessibility:** Added ±1-frame sensitivity context on jump results, averages using the actual trial count, and VoiceOver improvements.
- **Onboarding & bundle optimization:** Redesigned 4-step welcome guide with animated previews, Strength Encoder demo shortcut, and a smaller app bundle.
- **Reliability & UX fixes:**
  - Unified personal records beyond 40 measurements.
  - Reliable history pagination and search beyond 200 records.
  - Athlete-scoped drafts to prevent saving an evaluation under the wrong athlete.
  - Recovery handling if archiving a video fails.
  - Dark mode contrast fixes across sheets and forms.
  - Streamlined post-save flow by removing the save-and-measure-another shortcut.

## 1.1 (build 16)

- **Native iPad support:** Adaptive layouts for portrait and landscape on iPadOS, plus iPad-friendly alerts and share popovers.
- **Faster, more reliable video import:** Improved Photos and AirDrop import reliability, with an optional Fast Import setup step during onboarding.
- **Encoder cinema video player:** Full-screen cinema review mode for the Velocity Encoder with a phase-colored bar path trail, smooth zoom, and unified exports in the Share menu.
- **Live Encoder upgrades:** Redesigned Quick Setup with editable plate diameter, clearer audio and velocity-loss limit settings, stronger tracking, and recording storage checks.
- **Revamped 2-video comparator:** Synchronized dual filmstrip timelines with thumbnails, swipe wipe overlay, horizontal mirror, quick A vs B angles, phase timing and normalization, loading from OpenJump history, automatic keyframe sequences, and GPU-accelerated MP4 export.
- **External CSV import:** Import jump history from MyJump 2 CSV exports.
- **General fixes:** Improved navigation, stability, and tab bar visibility after saving jumps.

## 1.0 (builds 11–15)

- **Initial public release** of OpenJump Studio for iOS (iOS 16+, free and open source under GPL-3.0-or-later).
- **Vertical & horizontal jumps:** Frame-accurate CMJ, SJ, DJ, ABK, RJ, and standing long jump analysis with built-in animated protocol guides and optional high-speed capture (120/240 fps depending on hardware).
- **Barbell velocity (VBT Encoder, experimental):** Video and live camera barbell tracking using pyramidal KLT, plate diameter calibration, velocity loss, ROM, and load-velocity profiles.
- **Mobility & Guided Angles:** Joint angle goniometry, pose-assisted landmark suggestions, custom angle templates, and trend tracking.
- **Force-Velocity Profile (F-V):** Samozino profiling with automatic quality checks.
- **Coach Mode & testing sessions:** Athlete roster, groups, batch testing workflows, and historical comparisons.
- **Reports & share cards:** PDF reports, shareable result cards, and annotated video exports.
- **Open data & interoperability:** JSON/ZIP backup and restore supporting both Apple and OpenJump Android backup formats.
- **14 languages:** `en`, `es`, `es-419`, `de`, `fr`, `it`, `pt-BR`, `pt-PT`, `pl`, `tr`, `ja`, `ko`, `hi`, and `zh-Hans`.
- **100% offline & private:** No accounts, subscriptions, ads, analytics, or telemetry.
