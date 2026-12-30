# LineCut speech and cut pipeline

Decision recorded 2026-12-30. This is the product path until we have real-user evidence that something else is better.

## Default transcription

Use Apple's SpeechAnalyzer (`SpeechTranscriber`) on iOS 26 / macOS 26.

- Fully on-device. Audio does not leave the device.
- System-managed models via Asset Inventory. Zero impact on app size.
- Word-level timestamps are what "delete a word, the video cuts" needs.
- Accuracy is good enough for typical close-mic talking-head video on supported languages.
- Languages depend on what the device has. Say so in the App Store text.

Do not move transcription to the cloud. That would break the privacy claim and the "Data Not Collected" answer.

## What SpeechAnalyzer is not for

- Reliable filler preservation. Most ASR systems, including this one, clean the text. Detect safe fillers (um, uh) with a light post-pass, not by trusting the model to keep them.
- Context-dependent words ("like", "you know"). Mark them. Do not auto-cut them.
- Unsupported languages or weak domain terms. No custom vocabulary on the long-form path. The review step covers this.
- Perfect long-form accuracy. It is not perfect. That is why review exists.

## Cut proposal rules

After transcription, propose cuts only for:

1. Safe fillers (clear um / uh).
2. Long pauses (using the current tightness thresholds in `KeelCore.Cut`).
3. Clear retakes (said the same line again later).

Everything else stays in. The person can still cut any word by hand.

## Required review before export

This is the differentiator. Do not remove it.

1. Auto-propose the cuts above.
2. Force the review step (`CutReviewBar`). The person steps through cuts, puts any back, or confirms.
3. Export is allowed only after they confirm ("Looks right" or the equivalent skip for long videos).
4. Long videos may confirm without opening every cut, but the confirmation must still happen.

The review step is what sets LineCut apart from a pure auto-cut tool. Keep it visible in the first screenshot and in the App Store description.

## When to add another model

Add an optional on-device model (WhisperKit or similar) only if real users show:

- Frequent failures on their languages, or
- Strong demand for better filler preservation, or
- Need for languages SpeechAnalyzer does not support.

Until then, SpeechAnalyzer + required review is the simplest, most privacy-aligned, and most shippable path.
