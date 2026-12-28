import Darwin
import Foundation
import XCTest
@testable import AthenalCore

final class HostConnectionTests: XCTestCase {
    func testSlowConsumerExceedingPendingBudgetIsDisconnected() {
        var descriptors = [Int32](repeating: 0, count: 2)
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors), 0)
        defer { Darwin.close(descriptors[1]) }
        let connection = HostConnection(fd: descriptors[0], maxPendingBytes: 64)
        let closed = expectation(description: "slow connection closed")
        connection.onClose = { _ in
            closed.fulfill()
        }
        connection.start()
        connection.send(HostEvent(
            event: HostEventName.output,
            session: UUID().uuidString,
            data: Data(repeating: 65, count: 1024),
        ))
        wait(for: [closed], timeout: 2)
    }
}
