import Foundation

/// Resolves the App Group actually granted by the signing certificate at
/// runtime, instead of assuming the group baked in at build time.
///
/// Re-signing tools inject their own provisioning profile (and entitlements)
/// into both the app and the widget extension. The group that really works
/// is one present in *both* embedded profiles, so we read both
/// `embedded.mobileprovision` files, intersect their
/// `com.apple.security.application-groups`, and validate the candidate by
/// asking the system for its container. When no profile can be read (Xcode
/// debug / simulator), we fall back to the default group from Info.plist.
///
/// This only *finds* a group the certificate already authorized; it cannot
/// grant a group the signing tool did not give to both sides.
enum AppGroupResolver {
    /// Default group declared in Info.plist (`CheryWidgetAppGroup`).
    static var defaultGroup: String {
        Bundle.main.object(forInfoDictionaryKey: "CheryWidgetAppGroup") as? String
            ?? "group.cn.local.CheryControl.w"
    }

    private struct Profile {
        var appGroups: [String] = []
        var keychainGroups: [String] = []
        var teamPrefix: String?
    }

    private static var cachedGroup: String??
    private static var cachedKeychainGroup: String??

    /// The shared App Group identifier, or nil when no usable group exists.
    static var sharedGroup: String? {
        if let cachedGroup { return cachedGroup }
        let resolved = resolveGroup()
        cachedGroup = resolved
        return resolved
    }

    /// Shared container directory for `sharedGroup`.
    static var sharedContainerURL: URL? {
        guard let group = sharedGroup else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    /// Keychain access group granted to both sides, expanded with the team
    /// prefix, or nil when the profiles declare none in common. Callers must
    /// tolerate nil (system default group) and keep a no-group fallback for
    /// items written before a group was specified.
    static var sharedKeychainAccessGroup: String? {
        if let cachedKeychainGroup { return cachedKeychainGroup }
        let resolved = resolveKeychainGroup()
        cachedKeychainGroup = resolved
        return resolved
    }

    // MARK: - Resolution

    private static func resolveGroup() -> String? {
        let profiles = counterpartProfiles()
        let fallback = defaultGroup
        guard !profiles.isEmpty else {
            return containerExists(fallback) ? fallback : fallback
        }
        var candidates = profiles[0].appGroups
        for profile in profiles.dropFirst() {
            candidates = candidates.filter(profile.appGroups.contains)
        }
        // Prefer the declared default when the certificate kept it, then the
        // first intersected group whose container the system will open.
        let ordered = candidates.contains(fallback)
            ? [fallback] + candidates.filter { $0 != fallback }
            : candidates
        if let usable = ordered.first(where: containerExists) { return usable }
        if let first = ordered.first { return first }
        // No intersection: a single readable profile may still name a group
        // the other side was granted without an embedded profile we can see.
        for profile in profiles {
            if let usable = profile.appGroups.first(where: containerExists) { return usable }
        }
        return fallback
    }

    private static func resolveKeychainGroup() -> String? {
        let profiles = counterpartProfiles()
        guard !profiles.isEmpty else { return nil }
        var candidates = profiles[0].keychainGroups
        for profile in profiles.dropFirst() {
            candidates = candidates.filter(profile.keychainGroups.contains)
        }
        let prefix = profiles.compactMap(\.teamPrefix).first
        for raw in candidates {
            var value = raw
            if let prefix {
                value = value.replacingOccurrences(of: "$(AppIdentifierPrefix)", with: prefix + ".")
            }
            // A wildcard group cannot be named in a query; skip it and let
            // the system default apply.
            if value.contains("*") || value.contains("$(") { continue }
            return value
        }
        return nil
    }

    private static func containerExists(_ group: String) -> Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil
    }

    // MARK: - Profile reading

    /// Profiles of this process's bundle and its counterpart (the widget
    /// extension when running in the app, the host app when running in the
    /// extension), for whichever of them embed a readable profile.
    private static func counterpartProfiles() -> [Profile] {
        var bundles = [Bundle.main]
        if let counterpart = counterpartBundle() { bundles.append(counterpart) }
        return bundles.compactMap(profile)
    }

    private static func counterpartBundle() -> Bundle? {
        let main = Bundle.main
        if main.bundleURL.pathExtension == "appex" {
            // …/Host.app/PlugIns/Widget.appex → …/Host.app
            let host = main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            return Bundle(url: host)
        }
        return WidgetSigningCheck.embeddedWidgetBundle
    }

    private static func profile(of bundle: Bundle) -> Profile? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url), data.count <= 2 * 1024 * 1024,
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return nil }
        var profile = Profile()
        profile.appGroups = entitlements["com.apple.security.application-groups"] as? [String] ?? []
        profile.keychainGroups = entitlements["keychain-access-groups"] as? [String] ?? []
        profile.teamPrefix = (plist["ApplicationIdentifierPrefix"] as? [String])?.first
            ?? (plist["TeamIdentifier"] as? [String])?.first
        return profile
    }
}
