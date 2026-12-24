# Creator Studio verification

Run `bash ios/verify-creator.sh` on macOS 26 with Xcode 26 selected. It runs KeelCore tests and unsigned builds. It does not sign, upload, or buy anything.

## Acceptance checks

1. Open a project from before the update. Verify original playback, then add two overlapping video layers under Studio → Layers and titles. Drag the strips, resize, swap order, undo, close and reopen. Compare preview, exported MP4 and Photos. Test with rotated footage and check memory on an older supported device.
2. Try a short on-device transcript, a locked word, an offline device without Apple Intelligence and a silent clip. Check that Story Studio offers only eligible drafts. Verify the source is unchanged. New drafts intentionally omit overlays, video layers, effects and voiceovers. Music can remain.
3. Check compact captions, per-word highlighting, motion, dark and bright clips. Verify fast caption warnings and placement on a real vertical platform preview. The edge check evaluates centers only. Check clips with no audio and an audio track that starts late. The audio scan reports mono source sample peaks, not LUFS or true peak.
4. Render two separate projects into three parts each. Save all six files, cancel another batch, then retry. Check missing-file handling and low storage. Verify video duration checks on variable frame rates, speed changes and very short parts. Check the 150 ms tolerance against supported devices.
5. Save two creator profiles, apply one, enable default for new imports, relaunch, switch off and delete. Confirm no changes to older projects. A profile can change playback speed and pacing. Adjust time-based layers after applying it.
6. Test Dynamic Type, VoiceOver, reduced motion, camera and Photos denials, offline import and export. Audit privacy manifest, usage descriptions, third-party notices and data disclosures against the shipping binary.

## StoreKit preparation

Leave production values absent during development. The Profile screen reads Info.plist keys `CapAISubscriptionGroup`, `CapAIPrivacyURL` and `CapAITermsURL`. Use HTTPS for both policy links. The existing debug-only `CapAISandboxGroup` is independent.

Before enabling any paid offering, define benefits and the entitlement model, review prices and localized terms, and configure real products in App Store Connect. The current screen displays membership status and management controls. It does not restrict existing editing features. Validate purchase completion and transaction handling, restore, refund, expiration, grace period, cancellation and family sharing in a StoreKit test configuration and sandbox. Verify legal links on device. Do not enable live sales until benefits are delivered and the purchase lifecycle passes review.

Before submission, sign and archive on the release team, validate the archive, capture current screenshots and descriptions, complete privacy, age rating and export compliance questions, then run a TestFlight regression pass with accessibility and storage checks.
