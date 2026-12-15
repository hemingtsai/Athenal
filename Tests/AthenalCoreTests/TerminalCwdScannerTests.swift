import Foundation
import XCTest
@testable import AthenalCore

final class TerminalCwdScannerTests: XCTestCase {
    func testParsesRemoteFileURIAndDecodesPath() {
        let scanner = TerminalCwdScanner()
        let sequence = Data("\u{1B}]7;file://opensuse/tmp/with%20space\u{1B}\\".utf8)
        XCTAssertEqual(scanner.consume(sequence), ["/tmp/with space"])
    }

    func testParsesSequenceSplitAcrossChunks() {
        let scanner = TerminalCwdScanner()
        let sequence = Data("\u{1B}]7;file://host/home/dev\u{07}".utf8)
        XCTAssertEqual(scanner.consume(sequence.prefix(5)), [])
        XCTAssertEqual(scanner.consume(sequence.dropFirst(5)), ["/home/dev"])
    }

    func testIgnoresNonFileAndPathlessURIs() {
        let scanner = TerminalCwdScanner()
        let sequences = Data("""
        \u{1B}]7;https://example.com/tmp\u{07}\u{1B}]7;file://host\u{07}\u{1B}]9;hello\u{07}
        """.utf8)
        XCTAssertEqual(scanner.consume(sequences), [])
    }
}
