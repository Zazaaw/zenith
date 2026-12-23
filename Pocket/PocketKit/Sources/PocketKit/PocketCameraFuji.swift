// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Looks after Fujifilm's film simulations. Fujifilm doesn't publish them for
// photos, so these are made by eye from how each one is known to render
// (contrast, where colours lean, how saturated): close in spirit, not the
// same pictures a Fujifilm camera makes.

extension PocketCameraLook {
    /// Provia / Standard: Fujifilm's everyday look, a touch of contrast and colour.
    public static let provia: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.provia", name: "Provia")
        look.contrast = 10
        look.highlights = -6
        look.vibrance = 8
        look.saturation = 4
        look.mix[Band.blue.rawValue] = Shift(saturation: 6)
        return look
    }()

    /// Velvia / Vivid: deep blues and greens, rich reds, hard contrast.
    public static let velvia: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.velvia", name: "Velvia")
        look.contrast = 24
        look.blacks = -10
        look.highlights = -8
        look.vibrance = 14
        look.saturation = 26
        look.mix[Band.red.rawValue] = Shift(hue: -6, saturation: 8)
        look.mix[Band.green.rawValue] = Shift(hue: 8, saturation: 12, luminance: -8)
        look.mix[Band.blue.rawValue] = Shift(hue: -4, saturation: 14, luminance: -14)
        look.mix[Band.aqua.rawValue] = Shift(saturation: 10, luminance: -6)
        return look
    }()

    /// Astia / Soft: gentle highlights, kind to skin, colour kept bright.
    public static let astia: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.astia", name: "Astia")
        look.contrast = 4
        look.highlights = -22
        look.shadows = 10
        look.vibrance = 10
        look.saturation = 8
        look.mix[Band.orange.rawValue] = Shift(saturation: -6, luminance: 8)
        look.mix[Band.blue.rawValue] = Shift(saturation: 10)
        look.gradeHighlights = Wheel(hue: 45, saturation: 6)
        return look
    }()

    /// Classic Chrome: documentary colour; muted, hard in the shadows, soft
    /// up top, blues gone slate, greens olive, reds dark.
    public static let classicChrome: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.classicChrome", name: "Classic Chrome")
        look.temperature = 4
        look.contrast = 16
        look.highlights = -22
        look.shadows = -14
        look.saturation = -22
        look.mix[Band.red.rawValue] = Shift(saturation: -14, luminance: -10)
        look.mix[Band.orange.rawValue] = Shift(saturation: -6)
        look.mix[Band.yellow.rawValue] = Shift(hue: -16, saturation: -26)
        look.mix[Band.green.rawValue] = Shift(hue: -22, saturation: -30)
        look.mix[Band.aqua.rawValue] = Shift(saturation: -30)
        look.mix[Band.blue.rawValue] = Shift(hue: -8, saturation: -32, luminance: -10)
        look.gradeShadows = Wheel(hue: 205, saturation: 8)
        look.gradeHighlights = Wheel(hue: 45, saturation: 10)
        return look
    }()

    /// Classic Neg: a snapshot colour negative; hard, cyan in the shadows,
    /// warm-magenta in the highlights, greens turned teal.
    public static let classicNeg: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.classicNeg", name: "Classic Neg")
        look.tint = 4
        look.contrast = 26
        look.highlights = -12
        look.shadows = -18
        look.saturation = -12
        look.mix[Band.red.rawValue] = Shift(hue: 10, saturation: -10)
        look.mix[Band.orange.rawValue] = Shift(saturation: -8)
        look.mix[Band.yellow.rawValue] = Shift(hue: -20, saturation: -22)
        look.mix[Band.green.rawValue] = Shift(hue: 26, saturation: -24)
        look.mix[Band.blue.rawValue] = Shift(hue: -10, saturation: -10, luminance: -10)
        look.gradeShadows = Wheel(hue: 185, saturation: 22)
        look.gradeHighlights = Wheel(hue: 22, saturation: 14)
        return look
    }()

    /// Nostalgic Neg: amber highlights and soft, open shadows, like 1970s colour prints.
    public static let nostalgicNeg: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.nostalgicNeg", name: "Nostalgic Neg")
        look.temperature = 12
        look.contrast = 6
        look.highlights = -22
        look.shadows = 14
        look.saturation = 4
        look.mix[Band.orange.rawValue] = Shift(saturation: 8)
        look.mix[Band.green.rawValue] = Shift(hue: -12, saturation: -10)
        look.mix[Band.blue.rawValue] = Shift(saturation: -12)
        look.gradeHighlights = Wheel(hue: 38, saturation: 30)
        look.gradeShadows = Wheel(hue: 25, saturation: 8)
        return look
    }()

    /// Reala Ace: true-to-life colour with a firm contrast.
    public static let realaAce: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.realaAce", name: "Reala Ace")
        look.contrast = 18
        look.blacks = -4
        look.highlights = -8
        look.vibrance = 4
        look.saturation = 6
        look.mix[Band.orange.rawValue] = Shift(luminance: 4)
        look.mix[Band.green.rawValue] = Shift(hue: 4)
        return look
    }()

    /// Eterna / Cinema: flat and quiet, like a film print; shadows open and
    /// a little teal, colour held right down.
    public static let eterna: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.eterna", name: "Eterna")
        look.contrast = -22
        look.highlights = -26
        look.shadows = 24
        look.blacks = 10
        look.saturation = -36
        look.mix[Band.orange.rawValue] = Shift(saturation: 12)
        look.mix[Band.green.rawValue] = Shift(hue: 8, saturation: -14)
        look.gradeShadows = Wheel(hue: 190, saturation: 12)
        look.gradeHighlights = Wheel(hue: 40, saturation: 6)
        return look
    }()

    /// Acros: black and white with deep blacks, smooth tones and fine grain.
    public static let acros: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.acros", name: "Acros")
        look.monochrome = true
        look.contrast = 22
        look.blacks = -12
        look.highlights = -6
        look.clarity = 8
        look.grain = 24
        look.grainSize = 15
        return look
    }()

    /// Pro Neg Hi: a portrait negative; soft colour, a little contrast, skin first.
    public static let proNegHi: PocketCameraLook = {
        var look = PocketCameraLook(id: "fuji.proNegHi", name: "Pro Neg Hi")
        look.contrast = 8
        look.highlights = -14
        look.shadows = 6
        look.saturation = -8
        look.mix[Band.red.rawValue] = Shift(saturation: -8)
        look.mix[Band.orange.rawValue] = Shift(saturation: -6, luminance: 6)
        look.gradeHighlights = Wheel(hue: 40, saturation: 6)
        look.gradeShadows = Wheel(hue: 210, saturation: 6)
        return look
    }()

    /// The Fujifilm looks, in the order Fujifilm's cameras list them (roughly).
    public static let fujifilm: [PocketCameraLook] = [
        provia, velvia, astia, classicChrome, realaAce, proNegHi, classicNeg, nostalgicNeg, eterna, acros,
    ]
}
