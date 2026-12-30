import Foundation
import XCTest
@testable import AthenalCore

final class TerminalJournalTailTests: XCTestCase {
    func testTrimNeverCutsThroughUTF8Scalars() {
        let prefix = TerminalJournalTail.resetPrefix
        let text = String(repeating: "A", count: 80) + "héllo 😊\n" + "世界\n"
        let data = Data(text.utf8)
        for extra in 1 ... 30 {
            let result = TerminalJournalTail.trim(data, maxBytes: prefix.count + extra)
            XCTAssertTrue(result.truncated)
            XCTAssertTrue(result.data.starts(with: prefix))
            XCTAssertLessThanOrEqual(result.data.count, prefix.count + extra)
            let tail = result.data.dropFirst(prefix.count)
            XCTAssertNotNil(String(data: Data(tail), encoding: .utf8))
        }
    }

    func testTrimSkipsCutPointsInsideAnOSCSequence() {
        let prefix = TerminalJournalTail.resetPrefix
        let head = String(repeating: "A", count: 50)
        let osc = "\u{001B}]0;" + String(repeating: "X", count: 50) + "\u{0007}"
        let tail = "safe\n"
        let data = Data((head + osc + tail).utf8)
        let budget = prefix.count + tail.utf8.count + 5
        let result = TerminalJournalTail.trim(data, maxBytes: budget)

        XCTAssertTrue(result.truncated)
        XCTAssertEqual(result.data, prefix + Data(tail.utf8))
    }

    func testShortJournalIsNotModified() {
        let data = Data("short history".utf8)
        let result = TerminalJournalTail.trim(data, maxBytes: 1024)
        XCTAssertFalse(result.truncated)
        XCTAssertEqual(result.data, data)
    }

    func testTrimPreservesUTF8OnlyTailInsteadOfDiscardingIt() {
        let prefix = TerminalJournalTail.resetPrefix
        let data = Data(String(repeating: "界", count: 200).utf8)
        let result = TerminalJournalTail.trim(data, maxBytes: prefix.count + 30)

        XCTAssertTrue(result.truncated)
        XCTAssertGreaterThan(result.data.count, prefix.count)
        let tail = result.data.dropFirst(prefix.count)
        XCTAssertNotNil(String(data: Data(tail), encoding: .utf8))
        XCTAssertLessThanOrEqual(result.data.count, prefix.count + 30)
    }

    func testTrimPreservesTailOfUnterminatedControlString() {
        let prefix = TerminalJournalTail.resetPrefix
        let data = Data(("\u{001B}]0;" + String(repeating: "X", count: 200)).utf8)
        let result = TerminalJournalTail.trim(data, maxBytes: prefix.count + 20)

        XCTAssertTrue(result.truncated)
        XCTAssertEqual(result.data.count, prefix.count + 20)
        XCTAssertEqual(result.data.dropFirst(prefix.count), Data(repeating: UInt8(ascii: "X"), count: 20))
    }

    func testTrimHandlesNonZeroStartIndexDataSlice() {
        let prefix = TerminalJournalTail.resetPrefix
        let full = Data(("A" + String(repeating: "B", count: 200)).utf8)
        let slice = full[50...]
        XCTAssertGreaterThan(slice.startIndex, 0)
        let result = TerminalJournalTail.trim(slice, maxBytes: prefix.count + 10)

        XCTAssertTrue(result.truncated)
        XCTAssertEqual(result.data.count, prefix.count + 10)
        XCTAssertTrue(result.data.dropFirst(prefix.count).allSatisfy { $0 == UInt8(ascii: "B") })
    }
}
