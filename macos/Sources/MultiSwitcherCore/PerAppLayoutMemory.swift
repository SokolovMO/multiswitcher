import Foundation

/// Stores input-source selections by application bundle identifier in the profile settings.
public enum PerAppLayoutMemory {
    private static let keyPrefix = "com.multiswitcher.perAppLayout.app."
    private static let pinnedPrefix = "com.multiswitcher.perAppLayout.pinned."

    public static func layouts(in profile: MultiSwitcherProfile) -> [String: String] {
        readMap(prefix: keyPrefix, in: profile)
    }

    public static func remember(_ layoutID: String, for bundleID: String,
                                in profile: inout MultiSwitcherProfile) {
        guard !layoutID.isEmpty, !bundleID.isEmpty else { return }
        profile.settings[keyPrefix + bundleID] = .string(layoutID)
    }

    public static func clearRemembered(in profile: inout MultiSwitcherProfile) {
        let keys = profile.settings.keys.filter { $0.hasPrefix(keyPrefix) }
        for key in keys { profile.settings.removeValue(forKey: key) }
    }

    /// Explicitly pinned default layouts always win over dynamically remembered layouts.
    public static func pinnedLayouts(in profile: MultiSwitcherProfile) -> [String: String] {
        readMap(prefix: pinnedPrefix, in: profile)
    }

    public static func pin(_ layoutID: String, for bundleID: String,
                           in profile: inout MultiSwitcherProfile) {
        guard !layoutID.isEmpty, !bundleID.isEmpty else { return }
        profile.settings[pinnedPrefix + bundleID] = .string(layoutID)
    }

    public static func unpin(bundleID: String, in profile: inout MultiSwitcherProfile) {
        guard !bundleID.isEmpty else { return }
        profile.settings.removeValue(forKey: pinnedPrefix + bundleID)
    }

    public static func clearPinned(in profile: inout MultiSwitcherProfile) {
        let keys = profile.settings.keys.filter { $0.hasPrefix(pinnedPrefix) }
        for key in keys { profile.settings.removeValue(forKey: key) }
    }

    private static func readMap(prefix: String, in profile: MultiSwitcherProfile) -> [String: String] {
        profile.settings.reduce(into: [:]) { result, entry in
            guard entry.key.hasPrefix(prefix),
                  case .string(let layoutID) = entry.value else { return }
            let bundleID = String(entry.key.dropFirst(prefix.count))
            guard !bundleID.isEmpty, !layoutID.isEmpty else { return }
            result[bundleID] = layoutID
        }
    }
}
