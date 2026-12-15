import Foundation

/// Shared localization entry point. English keys double as the source copy;
/// translations live in the AthenalCore resource bundle so the GUI, Daemon and
/// Host all resolve the same strings even when running as separate processes.
public enum AthenalL10n {
    private final class BundleToken {}

    private static let localizationBundle: Bundle? = {
        let name = "Athenal_AthenalCore.bundle"
        var candidates: [URL?] = [
            Bundle.main.resourceURL,
            Bundle(for: BundleToken.self).resourceURL,
            Bundle.main.bundleURL,
        ]
        if let executable = Bundle.main.executableURL {
            let macos = executable.deletingLastPathComponent()
            let contents = macos.deletingLastPathComponent()
            candidates.append(contents.appendingPathComponent("Resources"))
            candidates.append(macos)
        }
        for directory in candidates {
            guard let directory else { continue }
            if let bundle = Bundle(url: directory.appendingPathComponent(name)) {
                return bundle
            }
        }
        return nil
    }()

    public static func tr(_ key: String, comment: String = "") -> String {
        localizationBundle?.localizedString(forKey: key, value: key, table: "Localizable") ?? key
    }

    public static func fmt(_ key: String, _ arguments: CVarArg..., comment: String = "") -> String {
        let format = tr(key, comment: comment)
        return String(format: format, locale: Locale.current, arguments: arguments)
    }
}
