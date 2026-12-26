# LineCut Studio review

Combined first pass for roadmap items 2–12. No production purchases or cloud services are enabled.

| Area | In this branch | Remaining work |
| --- | --- | --- |
| 2 Media | Silent sources import and export, 60-minute import ceiling, camera cap 59:55. Long takes are read in sections that end at a quiet moment, and retakes are found across them. Export checks its estimated size against free space. | Benchmark on hardware. |
| 3 Language | Home globe sets requested locale for future analysis. Unsupported models fall back to pauses. SRT sharing, without spaces between Chinese or Japanese words | Only English was tested. Translation, code switching and language-specific filler and retake rules remain open. |
| 4 Sound | Optional music ducking with short fades, and lower room tone between speech | No neural denoising, echo suppression or mastering. |
| 5–6 Presets | Three undoable presets and one reusable style on this device | Multiple brand kits and portable logos. |
| 7 Takes | Ranks complete clips by brief keywords and disfluencies. User chooses a clip | No semantic guarantees or sentence stitching. Review price, negation and meaning. |
| 8 Shorts | Saves an approximate duration group as a new cut, or uses it in place. Locks outside a selection block it. | Semantic highlights, automatic variants and batch rendering. |
| 9 B-roll | One hand-picked full-frame layer at an output time, with editable length and position. Primary audio continues. Unused files are removed at launch. | Automatic matching, multiple layers. The layer keeps its time when the cut before it changes. |
| 10 Assistant | Apple Foundation Models picks from 13 edits. Requests outside them get no suggestion. User confirms. | English only. It can miss one part of a longer request, so the list is shown first. |
| 11 Background | Vision person mask with blur or black replacement. Shots without a person are left alone. | Not yet seen on a real person. Object tracking and inpainting. This is a visual effect, never rely on it for privacy. |
| 12 Store | Debug-only SubscriptionStoreView gated by optional CapAISandboxGroup Info.plist value | Use a local StoreKit configuration with matching group. No shipping paywall, entitlement logic or product setup. |

## Checked

- KeelCore tests on a Mac and in the iOS simulator, Debug and Release builds, and a strict concurrency build.
- 59:59 and 60:02 imports, a 30-minute export, silent video, B-roll edges and color, 4K export, saved style, shorts, SRT, the assistant, and stopping single and batch exports, in the simulator or on a Mac.

## Before merge

- Try it on a real iPhone: filming, speech recognition, memory, heat, 4K, and the background effect on a real person.
- Test a language other than English, with and without its model installed.
- Deny Photos access and share instead. Test a phone that is almost full.
- Do not enable real billing. The subscription preview stays out of Release builds.
