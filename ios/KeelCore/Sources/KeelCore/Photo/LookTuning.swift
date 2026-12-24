import Foundation

/// How a look adapts to the template under it, so it doesn't stack with effects the master
/// already has: Old photo's grain over a grainy template, its edge falloff over a vignetted one,
/// its print curve over a faded one.
///
/// It comes from the template's `model_config.effects`, which `Clip.templateID` still names
/// for a master made by a cloud model, so every master gets the same tuning. B&W uses none
/// of it; Original draws nothing.
struct LookTuning: Hashable, Sendable {
    /// Multiplies Old photo's grain strength g = 0.20 × grain (`film_grain` 0.10, `subtle_grain`
    /// 0.15; 0 means no grain).
    var grain = 1.0
    /// Old photo's corner falloff in the paper field, 0.30 × vignette (`soft_vignette` and
    /// `edge_darken` give 0.18). Part of the paper field's cache key.
    var vignette = 1.0
    /// Unused by Old photo v2 (a still print: the look adds no luminance modulation). Kept for
    /// B&W and future looks; flash templates still set 0.5.
    var flicker = 1.0
    /// The master already has a faded print (`faded_film`), so Old photo uses its steeper
    /// contrast-4.8 print curve instead of 4.0, and Memory Glow's faded master isn't flattened
    /// twice.
    var fadedMaster = false

    /// No adjustment: for a template this build doesn't know.
    init() {}
}
