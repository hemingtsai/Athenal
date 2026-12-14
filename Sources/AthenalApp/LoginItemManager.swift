import Foundation
import ServiceManagement

enum LoginItemManager {
    static let helperIdentifier = "app.athenal.desktop.daemon"
    private static let attemptedKey = "app.athenal.loginItem.attempted"

    static var service: SMAppService {
        SMAppService.loginItem(identifier: helperIdentifier)
    }

    static var isEnabled: Bool {
        service.status == .enabled
    }

    static var requiresApproval: Bool {
        service.status == .requiresApproval
    }

    /// Registration is on by default; macOS may still require the user to
    /// approve the background item in System Settings. We only attempt this
    /// automatically once so an explicit opt-out is respected.
    static func registerOnFirstLaunch() {
        if UserDefaults.standard.bool(forKey: attemptedKey) { return }
        let status = service.status
        if status == .enabled || status == .requiresApproval {
            UserDefaults.standard.set(true, forKey: attemptedKey)
            NSLog("Athenal: background login item already available (status \(status.rawValue))")
            return
        }
        do {
            try service.register()
            UserDefaults.standard.set(true, forKey: attemptedKey)
            NSLog("Athenal: background login item registered (status \(service.status.rawValue))")
        } catch {
            NSLog("Athenal: could not register the background login item (status \(service.status.rawValue)): \(error.localizedDescription)")
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            switch service.status {
            case .enabled:
                break
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
            }
        } else {
            try service.unregister()
        }
        UserDefaults.standard.set(true, forKey: attemptedKey)
    }
}
