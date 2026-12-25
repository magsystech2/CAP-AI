# Editing release checks

Run `bash ios/verify-release.sh` on macOS with Xcode 26. It runs the creator suite and verifies the unsigned device bundle. Record the build number, phone, storage and pass or fail for each check.

1. Import a long recording in Manual edit with no speech model installed. Check that the timeline opens without a speech download and keeps the full duration. Repeat with two combined clips and with a clip appended later. Compare elapsed time and peak memory to main using the same media.
2. Relaunch that project. Tap Captions. Verify that reading speech keeps all footage. Split and trim before requesting words on another project. Decline the reset, check that edits remain, then accept and undo. Try an offline phone and silent input.
3. Auto cut a recording with long pauses and a locked word. Compare Natural, Balanced and Quick, switch rapidly and cancel. Verify the original edit and export status did not change. Apply Quick, undo once, then compare a fresh export with playback.
4. In TrendFrame pick extra photos, short videos and a long video. Try Pick for me, Restore order, photo corrections, custom text and sound. Preview twice, dismiss while preparing, then make the video. Check for matching timing and audio, one saved project and no retained preview files.
5. Request a reel, add animated captions, then request square framing. Remove a suggestion and apply the rest. Check Undo. Disable Apple Intelligence and repeat with Quick choices. Verify that captions set to Off remain off during Compare.
6. Test VoiceOver, large text, camera interruption, denied Photos access, low storage, backgrounding, long exports and cancellation on hardware. Check the signed archive, model notices, privacy disclosures, signing and App Store metadata separately before distribution.

## Import and editor controls

- Open Auto cut and Manual edit. Cancel Photos, then reopen it. One selection opens the editor directly. Two or ten selections open the arrangement screen in selection order. Try both combined and separate projects. Verify Files and Film still work.
- Open Describe and a new Captions project. Both the import sheet and the camera's Photos shortcut must limit selection to one video. Open the camera from Home and confirm it accepts multiple videos again.
- Find Multi from the tab bar and All tools. Search for “Multi”, “Batch” and “Bulk”. Select projects and open Multi export. Verify the selected projects are present.
- In light and dark appearance, try Reduce Transparency, Increase Contrast and Reduce Motion independently. Verify the dock, sheet, cards and player controls stay legible. Check VoiceOver labels and the playback time value.
- On the narrowest supported iPhone with large text, scrub past 10 and 100 minutes. Verify elapsed time and duration remain visible alongside Play. Test full screen, play, pause, undo and redo with the edges of the buttons.
