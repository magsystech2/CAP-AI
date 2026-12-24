# CapAI Studio review

Combined first pass for roadmap items 2–12. No production purchases or cloud services are enabled.

| Area | In this branch | Remaining work |
| --- | --- | --- |
| 2 Media | Silent sources, 60-minute import ceiling, camera cap 59:55, five-minute PCM/recognition sections, low-space check before export | Benchmark on hardware. Fixed boundaries may split phrases. The 32 MB check does not predict final size. |
| 3 Language | Home globe sets requested locale for future analysis. Unsupported models fall back to pauses. SRT sharing | Verify device support. Translation, code switching and language-specific filler dictionaries remain open. |
| 4 Sound | Optional music ducking and lower room tone between speech windows within one piece | No neural denoising, echo suppression or mastering. |
| 5–6 Presets | Three undoable presets and one reusable style on this device | Multiple brand kits and portable logos. |
| 7 Takes | Ranks complete clips by brief keywords and disfluencies. User chooses a clip | No semantic guarantees or sentence stitching. Review price, negation and meaning. |
| 8 Shorts | Select one approximate duration group at a time from the existing cut. Duplicate first. Locks outside a selection block it. | Semantic highlights, automatic variants and batch rendering. |
| 9 B-roll | One hand-picked full-frame layer at an output time. Primary audio continues. | Automatic matching, multiple layers, asset garbage collection. Replaced assets remain for undo. |
| 10 Assistant | Apple Foundation Models suggests commands from an allowlist. User confirms. | More commands and conflict resolution. |
| 11 Background | Vision person mask with blur or black replacement. Fallback is original frame on request failure. | Object tracking and inpainting. This is a visual effect, never rely on it for privacy. |
| 12 Store | Debug-only SubscriptionStoreView gated by optional CapAISandboxGroup Info.plist value | Use a local StoreKit configuration with matching group. No shipping paywall, entitlement logic or product setup. |

## Before merge

- Run `cd ios/KeelCore && swift test` on a compatible Mac. Build Debug and Release with Xcode 26. Check strict concurrency.
- Open an old project. Edit, undo, relaunch and verify recovery and duplication. Use disposable copies for compatibility checks.
- Test silent video alone, with music, before and after speech, and with a delayed or short audio track. Compare Photos and shared MP4 with preview.
- Import 4:59, 5:01, 10:01, 59:59 and 60:01. Check section seams, transcript accuracy, memory, responsiveness and cancellation. Test a language with and without installed models.
- Exercise all presets, a saved style, SRT timings after reorder and speed changes, a locked selection, comparing alternate takes, unsupported prompts and devices without Apple Intelligence.
- Check portrait and landscape B-roll across cuts and on a trimmed final frame. Compare Cut and Original. Check music levels, speech gaps, mask quality and 4K thermal behavior.
- Deny Photos access, share, cancel then restart single and batch exports. Test low storage and a real iPhone.
- Verify the subscription preview is absent without configuration and in Release. Do not enable real billing.
