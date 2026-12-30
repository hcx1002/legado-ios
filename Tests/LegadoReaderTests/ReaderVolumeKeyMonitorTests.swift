import AVFoundation
import UIKit
import XCTest
@testable import Legado

@MainActor
final class ReaderVolumeKeyMonitorTests: XCTestCase {
    private enum StubError: Error {
        case activationFailed
    }

    @MainActor
    private final class FakeAudioSession: ReaderVolumeAudioSession {
        var outputVolume: Float
        var activateCallCount = 0
        var remainingFailures = 0
        private var observer: (@MainActor (Float) -> Void)?
        private(set) var activeObserverCount = 0

        init(outputVolume: Float = 0.5) {
            self.outputVolume = outputVolume
        }

        func activate() throws {
            activateCallCount += 1
            if remainingFailures > 0 {
                remainingFailures -= 1
                throw StubError.activationFailed
            }
        }

        func observeOutputVolume(_ handler: @escaping @MainActor (Float) -> Void) -> () -> Void {
            observer = handler
            activeObserverCount += 1
            var cancelled = false
            return { [weak self] in
                guard !cancelled else { return }
                cancelled = true
                self?.observer = nil
                self?.activeObserverCount -= 1
            }
        }

        func simulateVolumeChange(_ volume: Float) {
            outputVolume = volume
            observer?(volume)
        }
    }

    func testReturningFromOtherAppRestoresVolumeKeyMonitoringAfterInactiveUpdateUIView() {
        let session = FakeAudioSession(outputVolume: 0.5)
        let center = NotificationCenter()
        var currentTime: CFTimeInterval = 10
        var turns: [Int] = []
        let coordinator = ReaderVolumeKeyMonitor.Coordinator(
            onPageTurn: { turns.append($0) },
            audioSession: session,
            notificationCenter: center,
            initialAppActive: true,
            now: { currentTime },
            volumeSetter: { session.outputVolume = $0 }
        )
        defer { coordinator.teardown() }

        coordinator.setEnabled(true)
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 1)

        // Switching to another app: willResignActive fires, then SwiftUI's scenePhase/saveProgress
        // updates trigger updateUIView(isEnabled: true) while the app is inactive/backgrounded.
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(coordinator.isActive)
        XCTAssertEqual(session.activeObserverCount, 0)

        coordinator.setEnabled(true)
        XCTAssertFalse(coordinator.isActive, "Monitor must not reactivate while the app is inactive")
        XCTAssertEqual(session.activateCallCount, 1)

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        coordinator.setEnabled(true)
        XCTAssertFalse(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 1)

        // User changes volume in another app and returns to the reading interface.
        session.outputVolume = 0.625
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 2)
        XCTAssertEqual(session.activeObserverCount, 1)

        currentTime += 1.0
        session.simulateVolumeChange(0.5625)
        XCTAssertEqual(turns, [1])

        currentTime += 1.0
        session.simulateVolumeChange(0.6875)
        XCTAssertEqual(turns, [1, -1])
    }

    func testDidBecomeActiveAndScenePhaseSyncInEitherOrder() {
        let session = FakeAudioSession(outputVolume: 0.5)
        let center = NotificationCenter()
        var currentTime: CFTimeInterval = 10
        var turns: [Int] = []
        let coordinator = ReaderVolumeKeyMonitor.Coordinator(
            onPageTurn: { turns.append($0) },
            audioSession: session,
            notificationCenter: center,
            initialAppActive: true,
            now: { currentTime },
            volumeSetter: { session.outputVolume = $0 }
        )
        defer { coordinator.teardown() }

        coordinator.setEnabled(true)
        XCTAssertEqual(session.activateCallCount, 1)

        // Order A: willResignActive + scenePhase(.inactive), then didBecomeActive BEFORE scenePhase(.active)
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        coordinator.setEnabled(false)
        XCTAssertFalse(coordinator.isActive)

        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertFalse(coordinator.isActive)
        coordinator.setEnabled(true)
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 2)

        // Order B: scenePhase(.active) BEFORE didBecomeActive
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        coordinator.setEnabled(false)
        coordinator.setEnabled(true)
        XCTAssertFalse(coordinator.isActive)

        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 3)

        currentTime += 1.0
        session.simulateVolumeChange(0.4375)
        XCTAssertEqual(turns, [1])
    }

    func testTransientActivationFailureRetriesAndRecovers() async {
        let session = FakeAudioSession(outputVolume: 0.5)
        session.remainingFailures = 1
        let center = NotificationCenter()
        var currentTime: CFTimeInterval = 10
        var turns: [Int] = []
        let coordinator = ReaderVolumeKeyMonitor.Coordinator(
            onPageTurn: { turns.append($0) },
            audioSession: session,
            notificationCenter: center,
            initialAppActive: true,
            now: { currentTime },
            retryDelaysNanoseconds: [10_000_000, 10_000_000],
            volumeSetter: { session.outputVolume = $0 }
        )
        defer { coordinator.teardown() }

        coordinator.setEnabled(true)
        XCTAssertFalse(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 1)

        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 2)

        currentTime += 1.0
        session.simulateVolumeChange(0.4375)
        XCTAssertEqual(turns, [1])
    }

    func testAudioInterruptionAndMediaResetRecoverMonitoring() {
        let session = FakeAudioSession(outputVolume: 0.5)
        let center = NotificationCenter()
        var currentTime: CFTimeInterval = 10
        var turns: [Int] = []
        let coordinator = ReaderVolumeKeyMonitor.Coordinator(
            onPageTurn: { turns.append($0) },
            audioSession: session,
            notificationCenter: center,
            initialAppActive: true,
            now: { currentTime },
            volumeSetter: { session.outputVolume = $0 }
        )
        defer { coordinator.teardown() }

        coordinator.setEnabled(true)
        XCTAssertEqual(session.activateCallCount, 1)

        // Buffered iOS 15 appWasSuspended (.began, reason == 1) while active must not leave monitor dead.
        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
                AVAudioSessionInterruptionReasonKey: UInt(1)
            ]
        )
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 2)

        // Standard interruption began -> ended
        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
        )
        XCTAssertFalse(coordinator.isActive)

        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue]
        )
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 3)

        // Media services reset
        center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(session.activateCallCount, 4)

        currentTime += 1.0
        session.simulateVolumeChange(0.4375)
        XCTAssertEqual(turns, [1])
    }

    func testRouteChangeResyncsBaselineWithoutSpuriousPageTurn() {
        let session = FakeAudioSession(outputVolume: 0.5)
        let center = NotificationCenter()
        var currentTime: CFTimeInterval = 10
        var turns: [Int] = []
        let coordinator = ReaderVolumeKeyMonitor.Coordinator(
            onPageTurn: { turns.append($0) },
            audioSession: session,
            notificationCenter: center,
            initialAppActive: true,
            now: { currentTime },
            volumeSetter: { session.outputVolume = $0 }
        )
        defer { coordinator.teardown() }

        coordinator.setEnabled(true)
        currentTime += 1.0

        // Headphones connect with a different volume level.
        session.outputVolume = 0.25
        center.post(
            name: AVAudioSession.routeChangeNotification,
            object: nil,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue]
        )
        session.simulateVolumeChange(0.25)
        XCTAssertEqual(turns, [])

        // Subsequent volume press relative to new baseline (0.25) turns page properly.
        currentTime += 1.0
        session.simulateVolumeChange(0.3125)
        XCTAssertEqual(turns, [-1])
    }

    func testStopRestoresOriginalBoundaryVolumeSynchronously() {
        let session = FakeAudioSession(outputVolume: 0.0)
        let center = NotificationCenter()
        var appliedVolumes: [Float] = []
        let coordinator = ReaderVolumeKeyMonitor.Coordinator(
            onPageTurn: { _ in },
            audioSession: session,
            notificationCenter: center,
            initialAppActive: true,
            volumeSetter: { appliedVolumes.append($0) }
        )
        defer { coordinator.teardown() }

        coordinator.setEnabled(true)
        XCTAssertTrue(coordinator.isActive)

        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(coordinator.isActive)
        XCTAssertEqual(appliedVolumes.last, 0.0)
    }
}
