import Foundation
import XCTest
@testable import AthenalCore

final class ProfileTests: XCTestCase {
    func testDefaultProfileUsesTheLoginShellAndHomeDirectory() {
        let profile = AthenalProfile.defaultLocal()
        XCTAssertEqual(profile.name, "Local")
        XCTAssertTrue(profile.isDefault)
        XCTAssertNil(profile.resolvedShell)
        XCTAssertNil(profile.resolvedStartupCommand)
        XCTAssertEqual(profile.arguments, ["-l"])
        XCTAssertEqual(profile.resolvedWorkingDirectory, NSHomeDirectory())
    }

    func testProfileExpandsTildeWorkingDirectory() {
        let profile = AthenalProfile(name: "Tmp", workingDirectory: "~/")
        XCTAssertEqual(profile.resolvedWorkingDirectory, NSHomeDirectory())
    }

    func testSettingsDefaultsNotificationsOn() {
        XCTAssertTrue(AthenalSettings().notificationsEnabled)
    }

    func testSnapshotRetentionDefaults() {
        let settings = AthenalSettings()
        XCTAssertEqual(settings.sessionSnapshotRetentionDays, 7)
        XCTAssertEqual(settings.sessionSnapshotTotalMegabytes, 256)
    }
}
