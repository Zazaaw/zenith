// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

/// When this install of Pocket stops opening. An app built with a free Apple
/// ID's Personal Team carries `embedded.mobileprovision` in its bundle, a
/// CMS-signed envelope around an XML property list whose `ExpirationDate`
/// is 7 days after the install. The plist is read straight out of the
/// envelope's bytes: no signature check is needed to learn a date the app
/// only reports, and Security's CMS decoder isn't on iOS.
public enum PocketProvision {
    /// The XML property list inside a profile, from `<?xml` (or `<plist`
    /// when the prolog is missing) through `</plist>`; nil without one.
    public static func plist(inProfile profile: Data) -> Data? {
        guard let start = profile.range(of: Data("<?xml".utf8)) ?? profile.range(of: Data("<plist".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex)
        else { return nil }
        return profile.subdata(in: start.lowerBound..<end.upperBound)
    }

    /// The profile's `ExpirationDate`; nil when the bytes hold no profile.
    public static func expirationDate(inProfile profile: Data) -> Date? {
        guard let xml = plist(inProfile: profile),
              let values = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        else { return nil }
        return values["ExpirationDate"] as? Date
    }

    /// The expiry of the app whose bundle is `bundle`; nil for an App Store
    /// or TestFlight install and in the simulator, which have no profile.
    public static func expirationDate(of bundle: Bundle) -> Date? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return expirationDate(inProfile: data)
    }
}
