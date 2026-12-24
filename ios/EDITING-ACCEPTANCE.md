# Editing release checks

Run `bash ios/verify-release.sh` on macOS with Xcode 26. It runs the creator suite and verifies the unsigned device bundle. Record the build number, phone, storage and pass or fail for each check.

1. Import a long recording in Manual edit with no speech model installed. Check that the timeline opens without a speech download and keeps the full duration. Repeat with two combined clips and with a clip appended later. Compare elapsed time and peak memory to main using the same media.
2. Relaunch that project. Tap Captions. Verify that reading speech keeps all footage. Split and trim before requesting words on another project. Decline the reset, check that edits remain, then accept and undo. Try an offline phone and silent input.
3. Auto cut a recording with long pauses and a locked word. Compare Natural, Balanced and Quick, switch rapidly and cancel. Verify the original edit and export status did not change. Apply Quick, undo once, then compare a fresh export with playback.
4. In TrendFrame pick extra photos, short videos and a long video. Try Pick for me, Restore order, photo corrections, custom text and sound. Preview twice, dismiss while preparing, then make the video. Check for matching timing and audio, one saved project and no retained preview files.
5. Request a reel, add animated captions, then request square framing. Remove a suggestion and apply the rest. Check Undo. Disable Apple Intelligence and repeat with Quick choices. Verify that captions set to Off remain off during Compare.
6. Test VoiceOver, large text, camera interruption, denied Photos access, low storage, backgrounding, long exports and cancellation on hardware. Check the signed archive, model notices, privacy disclosures, signing and App Store metadata separately before distribution.
