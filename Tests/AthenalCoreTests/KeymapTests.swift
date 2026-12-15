import XCTest
@testable import AthenalCore

final class KeymapTests: XCTestCase {
    func testDefaultCommandBindingsAreUnique() {
        let settings = AthenalSettings()
        var seen: [AthenalKeyCombo: AthenalCommandID] = [:]
        for command in AthenalCommands.all {
            let combo = AthenalCommands.binding(for: command.id, in: settings)
            guard !combo.isUnbound else { continue }
            XCTAssertNil(seen[combo], "Duplicate default binding \(combo.display)")
            seen[combo] = command.id
        }
    }

    func testKeyComboDisplayUsesMacModifierOrder() {
        let combo = AthenalKeyCombo(key: "p", modifiers: [.command, .shift])
        XCTAssertEqual(combo.display, "⇧⌘P")
        let left = AthenalKeyCombo(key: "left", modifiers: [.command, .option])
        XCTAssertEqual(left.display, "⌥⌘←")
        XCTAssertEqual(AthenalKeyCombo.unbound.display, AthenalL10n.tr("Unbound"))
    }

    func testOverrideAndUnbind() {
        var settings = AthenalSettings()
        settings.keybindings[AthenalCommandID.newSession.rawValue] = AthenalKeyCombo(key: "n", modifiers: [.command, .option])
        XCTAssertEqual(
            AthenalCommands.binding(for: .newSession, in: settings),
            AthenalKeyCombo(key: "n", modifiers: [.command, .option]),
        )
        settings.keybindings[AthenalCommandID.newSession.rawValue] = .unbound
        let binding = AthenalCommands.binding(for: .newSession, in: settings)
        XCTAssertTrue(binding.isUnbound)
    }

    func testConflictLookupExcludesTheEditedCommand() {
        let combo = AthenalCommands.binding(for: .splitRight, in: AthenalSettings())
        XCTAssertEqual(
            AthenalCommands.command(for: combo, in: AthenalSettings(), excluding: .splitDown),
            .splitRight,
        )
        XCTAssertEqual(
            AthenalCommands.command(for: combo, in: AthenalSettings(), excluding: .splitRight),
            nil,
        )
    }
}
