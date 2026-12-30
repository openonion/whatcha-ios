import XCTest
@testable import Whatcha

final class AudioSessionGateTests: XCTestCase {
    func testInputNeedsAnActiveRouteAndValidClock() throws {
        for (available, inputs, rate) in [(false, 1, 48000.0), (true, 0, 44100), (true, 1, 0), (true, 1, Double.nan)] {
            XCTAssertThrowsError(try AudioSessionGate.validateInput(available: available, inputs: inputs, sampleRate: rate)) {
                XCTAssertEqual($0 as? AudioSessionGate.Failure, .noInput)
            }
        }
        try AudioSessionGate.validateInput(available: true, inputs: 1, sampleRate: 48000)
    }

    func testInputClockRequiresProgressAndRespectsCancellation() throws {
        try AudioSessionGate.waitForInputClock(expired: { false }) { 0.2 }
        for value: Double? in [nil, 0, .nan] {
            XCTAssertThrowsError(try AudioSessionGate.waitForInputClock(timeout: .zero, expired: { false }) { value }) {
                XCTAssertEqual($0 as? AudioSessionGate.Failure, .stalled)
            }
        }
        XCTAssertThrowsError(try AudioSessionGate.waitForInputClock(expired: { true }) { 1 }) {
            XCTAssertTrue($0 is AudioSessionGate.Timeout)
        }
    }

    func testInputClockWaitsForUsableAudioAndStopsOnCancellation() throws {
        var samples = [0.0, 0.05, 0.1].makeIterator()
        try AudioSessionGate.waitForInputClock(expired: { false }) { samples.next() }
        XCTAssertNil(samples.next(), "A partial audio buffer must not report a successful start")

        var cancelled = false
        var polls = 0
        XCTAssertThrowsError(try AudioSessionGate.waitForInputClock(expired: { cancelled }) {
            polls += 1
            cancelled = true
            return 0
        }) { XCTAssertTrue($0 is AudioSessionGate.Timeout) }
        XCTAssertEqual(polls, 1)
    }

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

#if canImport(AVFoundation)
import AVFoundation

extension AudioSessionGateTests {
    func testLiveAACRecordingContainsFrames() async throws {
        guard ProcessInfo.processInfo.environment["WHATCHA_TEST_MICROPHONE"] == "1" else {
            throw XCTSkip("Set WHATCHA_TEST_MICROPHONE=1 with microphone permission pre-granted.")
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = try await AudioSessionGate.startRecorder(at: url)
        defer { AudioSessionGate.release() }
        try? await Task.sleep(for: .seconds(1))
        recorder.stop()
        let file = try AVAudioFile(forReading: url)
        XCTAssertGreaterThan(file.length, 0, "AAC recording contained no frames. Compare with the PCM input probe.")
    }

    // Opt in with microphone permission pre-granted. Exercise the system input
    // independently of ChatMedia, AAC encoding, and the family service.
    func testLivePCMInputBaseline() async throws {
        guard ProcessInfo.processInfo.environment["WHATCHA_TEST_MICROPHONE"] == "1" else {
            throw XCTSkip("Set WHATCHA_TEST_MICROPHONE=1 to probe the audio input.")
        }
        guard AVAudioApplication.shared.recordPermission == .granted else {
            XCTFail("Grant the app microphone access before running the input probe.")
            return
        }
        let frames = try await AudioSessionGate.withTimeout(.seconds(10)) {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record)
            try session.setActive(true)
            defer { try? session.setActive(false) }
            guard session.isInputAvailable, !session.currentRoute.inputs.isEmpty, session.sampleRate > 0 else {
                throw AudioSessionGate.Failure.noInput
            }
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: url) }
            let probe = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: session.sampleRate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16
            ])
            guard probe.record(forDuration: 1) else { throw AudioSessionGate.Failure.start }
            try await Task.sleep(for: .milliseconds(1300))
            probe.stop()
            return try AVAudioFile(forReading: url).length
        }
        XCTAssertGreaterThan(frames, 0, "System PCM input produced no samples. Check the simulator input route.")
    }
}
#endif
