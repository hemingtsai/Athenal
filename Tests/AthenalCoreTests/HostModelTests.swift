import Foundation
import XCTest
@testable import AthenalCore

final class HostProtocolTests: XCTestCase {
    func testRequestRoundTripAndFragmentedFrames() throws {
        let request = HostRequest(
            id: "request-1",
            op: HostOperation.input,
            session: "session-1",
            data: Data("hello".utf8),
        )
        let frame = try HostWire.encode(request)

        var reader = HostFrameReader()
        reader.append(frame.prefix(2))
        XCTAssertNil(try reader.nextFrame())

        reader.append(frame.dropFirst(2))
        let body = try XCTUnwrap(try reader.nextFrame())
        let decoded = try HostWire.decode(HostRequest.self, from: body)
        XCTAssertEqual(decoded.id, "request-1")
        XCTAssertEqual(decoded.op, HostOperation.input)
        XCTAssertEqual(decoded.session, "session-1")
        XCTAssertEqual(decoded.data, Data("hello".utf8))
    }

    func testMultipleFramesInOneRead() throws {
        let first = try HostWire.encode(HostRequest(op: HostOperation.list))
        let second = try HostWire.encode(HostRequest(op: HostOperation.detach, view: "view-1"))
        var reader = HostFrameReader()
        reader.append(first + second)

        let firstBody = try XCTUnwrap(try reader.nextFrame())
        let secondBody = try XCTUnwrap(try reader.nextFrame())
        XCTAssertEqual(try HostWire.decode(HostRequest.self, from: firstBody).op, HostOperation.list)
        XCTAssertEqual(try HostWire.decode(HostRequest.self, from: secondBody).view, "view-1")
        XCTAssertNil(try reader.nextFrame())
    }

    func testSummaryRoundTrip() throws {
        let summary = HostSessionSummary(
            id: UUID().uuidString,
            title: "Projects",
            cwd: "/Users/test/Projects",
            shell: "/bin/zsh",
            cols: 100,
            rows: 32,
            isRunning: true,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            journalBytes: 42,
            journalTruncated: true,
        )
        let frame = try HostWire.encode(HostEvent(event: HostEventName.reply, id: "x", summary: summary))
        var reader = HostFrameReader()
        reader.append(frame)
        let body = try XCTUnwrap(try reader.nextFrame())
        let event = try HostWire.decode(HostEvent.self, from: body)
        XCTAssertEqual(event.id, "x")
        XCTAssertEqual(event.summary, summary)
        XCTAssertEqual(event.summary?.journalTruncated, true)
    }

    func testFrameReaderRejectsOversizedLength() {
        var length = UInt32(HostWire.maxFrameBytes + 1).bigEndian
        var bytes = Data()
        withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
        var reader = HostFrameReader()
        reader.append(bytes)
        XCTAssertThrowsError(try reader.nextFrame())
    }

    func testShutdownRequestCarriesRemoteDecision() throws {
        let request = HostRequest(op: HostOperation.shutdown, killRemoteSessions: true)
        let frame = try HostWire.encode(request)
        var reader = HostFrameReader()
        reader.append(frame)
        let body = try XCTUnwrap(try reader.nextFrame())
        let decoded = try HostWire.decode(HostRequest.self, from: body)
        XCTAssertEqual(decoded.op, HostOperation.shutdown)
        XCTAssertEqual(decoded.killRemoteSessions, true)
    }

    func testTitleEventRoundTrip() throws {
        let event = HostEvent(
            event: HostEventName.title,
            session: "session-1",
            title: "sleep",
        )
        let frame = try HostWire.encode(event)
        var reader = HostFrameReader()
        reader.append(frame)
        let body = try XCTUnwrap(try reader.nextFrame())
        let decoded = try HostWire.decode(HostEvent.self, from: body)
        XCTAssertEqual(decoded.event, HostEventName.title)
        XCTAssertEqual(decoded.session, "session-1")
        XCTAssertEqual(decoded.title, "sleep")
    }
}
