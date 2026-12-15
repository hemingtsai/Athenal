import Foundation
import XCTest
@testable import AthenalCore

final class TerminalNotificationScannerTests: XCTestCase {
    func testOSC9MessageWithSplitChunks() {
        let scanner = TerminalNotificationScanner()
        let first = scanner.consume(Data("output\u{1b}]9;Build".utf8))
        XCTAssertTrue(first.isEmpty)
        let second = scanner.consume(Data(" finished\u{07}more output".utf8))
        XCTAssertEqual(second, [TerminalNotificationEvent(body: "Build finished")])
    }

    func testOSC777NotifiesWithTitleAndBody() {
        let scanner = TerminalNotificationScanner()
        let events = scanner.consume(Data("\u{1b}]777;notify;Deploy;Ready to ship\u{1b}\\".utf8))
        XCTAssertEqual(events, [TerminalNotificationEvent(title: "Deploy", body: "Ready to ship")])
    }

    func testProgressSequenceIsNotANotification() {
        let scanner = TerminalNotificationScanner()
        XCTAssertTrue(scanner.consume(Data("\u{1b}]9;4;1;50\u{07}".utf8)).isEmpty)
    }

    func testLongCommandCompletionReportsDuration() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 0)
        }
        let clock = Clock()
        let scanner = TerminalNotificationScanner(commandThreshold: 2, now: { clock.now })
        XCTAssertTrue(scanner.consume(Data("\u{1b}]133;C\u{07}".utf8)).isEmpty)
        clock.now = clock.now.addingTimeInterval(65)
        let events = scanner.consume(Data("\u{1b}]133;D;0\u{07}".utf8))
        let duration = AthenalL10n.fmt("%dm %ds", 1, 5)
        XCTAssertEqual(events, [TerminalNotificationEvent(body: AthenalL10n.fmt("Command finished in %@.", duration))])
    }

    func testShortCommandCompletionIsQuiet() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 0)
        }
        let clock = Clock()
        let scanner = TerminalNotificationScanner(commandThreshold: 2, now: { clock.now })
        _ = scanner.consume(Data("\u{1b}]133;C\u{07}".utf8))
        clock.now = clock.now.addingTimeInterval(0.5)
        XCTAssertTrue(scanner.consume(Data("\u{1b}]133;D;0\u{07}".utf8)).isEmpty)
    }
}
