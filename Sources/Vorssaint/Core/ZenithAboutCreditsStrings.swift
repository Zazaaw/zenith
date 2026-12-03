// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// Zenith fork: the words of About's "Made with" list, which names who made
/// each part of Zenith that came from someone else's work. English in every
/// language, as Zenith's own pages are.
enum ZenithAboutCreditsText {
    static let title = "Made with"
    static let caption = "Zenith isn’t built from scratch. These are the people whose work it stands on."
    static let madeBy = "Made by"

    struct Credit: Identifiable {
        let feature: String
        let maker: String
        let project: String
        let license: String
        let symbol: String
        let link: String
        var id: String { feature }
    }

    /// The upstream first, then the features adapted from others, then Zenith itself.
    static let credits: [Credit] = [
        Credit(feature: "The toolkit", maker: "Vorssaint and contributors",
               project: "Vorssaint Utils, which Zenith is developed from", license: "GPL-3.0",
               symbol: "wrench.and.screwdriver", link: "https://github.com/vorssaint/vorssaint-utils"),
        Credit(feature: "Face Unlock", maker: "Jonathan Zhou",
               project: "Glance", license: "MIT",
               symbol: "faceid", link: "https://github.com/jonnyoo/glance"),
        Credit(feature: "Face recognition model", maker: "InsightFace",
               project: "ArcFace", license: "Non-commercial research",
               symbol: "person.crop.square", link: "https://github.com/deepinsight/insightface"),
        Credit(feature: "Batteries", maker: "Akhil Chandran",
               project: "The Batteries droplet", license: "MIT",
               symbol: "battery.75percent", link: "https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/batteries"),
        Credit(feature: "Lid Fold", maker: "Reff Wu, with Hinge by Noveum.ai",
               project: "Softfold", license: "MIT",
               symbol: "laptopcomputer", link: "https://github.com/ReffWu/softfold"),
        Credit(feature: "Lid Fold’s display rules", maker: "Jhey",
               project: "Lid Plane", license: "GPL-3.0",
               symbol: "rectangle.on.rectangle", link: "https://github.com/jh3y/lid-plane"),
        Credit(feature: "Mechakey sounds", maker: "Hải Nguyễn",
               project: "Mechvibes", license: "MIT",
               symbol: "keyboard", link: "https://github.com/hainguyents13/mechvibes"),
        Credit(feature: "LocalSend", maker: "The LocalSend project",
               project: "The LocalSend protocol", license: "Open protocol",
               symbol: "paperplane", link: "https://localsend.org"),
        Credit(feature: "Dynamic Island, Lock Screen and the rest of Zenith", maker: "Faiz, at Satu Visual",
               project: "Zenith", license: "GPL-3.0",
               symbol: "sparkles", link: "https://github.com/satuvisual/zenith"),
    ]
}
