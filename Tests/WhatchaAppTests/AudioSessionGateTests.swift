import XCTest
@testable import Whatcha

final class AudioSessionGateTests: XCTestCase {
    func testTimeoutReturnsWithoutWaitingForHungWork() async {
        let started = Date()
        do {
            try await AudioSessionGate.withTimeout(.milliseconds(200)) {
                try await Task.sleep(for: .seconds(8))
            }
            XCTFail("Hung work should time out")
        } catch is AudioSessionGate.Timeout {
            XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testSuccessfulWorkWinsTheTimeoutRace() async throws {
        let value = try await AudioSessionGate.withTimeout(.seconds(2)) { "ready" }
        XCTAssertEqual(value, "ready")
    }
}
