import AppKit
import CoreImage
@testable import DoriDockApp
import DoriDockCore
import Foundation
import SwiftUI
import Testing

private final class FakePhoneService: PhoneService, @unchecked Sendable {
    let usesDefaultRoot: Bool
    let rootPath: String
    let link = "dori-dock://pair?v=1&h=100.64.0.1&p=7414&fp=c0ffee00112233445566778899aabbccddeeff00112233445566778899aabbcc&c=MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U&n=MacBook+Pro"
    let expiresAt: String
    /// When set, `pair()` waits for it, so a test can close the sheet while the link is still being created.
    let pairGate: DispatchSemaphore?
    private let lock = NSLock()
    private var loaded: Bool
    /// Status calls left that answer as if the receiver were not running yet.
    private var stoppedStatusCalls: Int
    private var list: [PhoneAdminClient.Device]
    private var log: [String] = []
    private var mainThreadCalls = 0

    init(
        usesDefaultRoot: Bool = true, loaded: Bool = true, stoppedStatusCalls: Int = 0, expiresAt: String = "",
        pairGate: DispatchSemaphore? = nil
    ) throws {
        self.usesDefaultRoot = usesDefaultRoot
        rootPath = usesDefaultRoot ? "/Users/me/.dori-dock" : "/tmp/scratch-dock"
        self.loaded = loaded
        self.stoppedStatusCalls = stoppedStatusCalls
        self.expiresAt = expiresAt
        self.pairGate = pairGate
        list = try JSONDecoder().decode([PhoneAdminClient.Device].self, from: Data(Self.devicesJSON.utf8))
    }

    var calls: [String] { lock.withLock { log } }
    var callsOnMain: Int { lock.withLock { mainThreadCalls } }

    func status() throws -> PhoneAdminClient.Status {
        let count = try record("status") { () throws -> Int in
            guard stoppedStatusCalls == 0 else {
                stoppedStatusCalls -= 1
                throw PhoneAdminError.offline
            }
            return list.count
        }
        let json = #"{"status":"running: Mac","version":"0.4.0","fingerprint":"c0ffee","addresses":["100.64.0.1"],"port":7414,"deviceCount":\#(count)}"#
        return try JSONDecoder().decode(PhoneAdminClient.Status.self, from: Data(json.utf8))
    }

    func pair() throws -> PhoneAdminClient.Invitation {
        record("pair") {}
        pairGate?.wait()
        let json = #"{"link":"\#(link)","expiresAt":"\#(expiresAt)"}"#
        return try JSONDecoder().decode(PhoneAdminClient.Invitation.self, from: Data(json.utf8))
    }

    func devices() throws -> [PhoneAdminClient.Device] { record("devices") { list } }
    func revoke(id: String) throws { record("revoke \(id)") { list.removeAll { $0.id == id } } }
    func agentStatus() throws -> PhoneAgent.Status { record("agentStatus") { loaded ? .running(pid: 42) : .notLoaded } }
    func install() throws { record("install") { loaded = true } }
    func uninstall(purge: Bool) throws { record("uninstall purge=\(purge)") { loaded = false } }

    private func record<T>(_ call: String, _ body: () throws -> T) rethrows -> T {
        try lock.withLock {
            log.append(call)
            if Thread.isMainThread { mainThreadCalls += 1 }
            return try body()
        }
    }

    private static let devicesJSON = """
    [
      {"id": "dev_3f9c2a7b1e604d58", "name": "My iPhone", "platform": "ios", "createdAt": "2026-12-20T09:00:00Z",
       "lastSeenAt": "2026-12-25T09:00:00.123456789Z", "retention": {"kind": "idle", "days": 30}, "current": false},
      {"id": "dev_b07e51c49a2d4f36", "name": "Pixel", "platform": "android", "createdAt": "2026-12-21T09:00:00Z",
       "lastSeenAt": "2026-12-24T21:10:00Z", "retention": {"kind": "forever"}, "current": false}
    ]
    """
}

/// Counts pauses and never waits on a clock. With `holds`, each pause stays suspended until `step()`, so a test
/// can look at the section while the receiver is still starting.
private final class SteppedRetryScheduler: PhoneRetryScheduler, @unchecked Sendable {
    let attempts: Int
    private let holds: Bool
    private let lock = NSLock()
    private var count = 0
    private var held: CheckedContinuation<Void, Never>?
    private var watcher: CheckedContinuation<Void, Never>?

    init(attempts: Int = 5, holds: Bool = false) {
        self.attempts = attempts
        self.holds = holds
    }

    var pauses: Int { lock.withLock { count } }

    func pause() async {
        guard lock.withLock({ count += 1; return holds }) else { return }
        await withCheckedContinuation { continuation in
            let watcher = lock.withLock {
                held = continuation
                defer { self.watcher = nil }
                return self.watcher
            }
            watcher?.resume()
        }
    }

    /// Returns once a pause is being held.
    func untilHeld() async {
        await withCheckedContinuation { continuation in
            let ready = lock.withLock {
                if held == nil { watcher = continuation }
                return held != nil
            }
            if ready { continuation.resume() }
        }
    }

    func step() {
        let continuation = lock.withLock {
            defer { held = nil }
            return held
        }
        continuation?.resume()
    }
}

@MainActor
struct PhoneSettingsTests {
    private static let now = try! Date("2026-12-30T09:00:00Z", strategy: .iso8601)

    private func makeState(
        _ service: FakePhoneService, retry: SteppedRetryScheduler = SteppedRetryScheduler()
    ) -> PhoneSettingsState {
        PhoneSettingsState(service: service, now: { Self.now }, retry: retry)
    }

    private func render(_ state: PhoneSettingsState) async -> OffscreenSettingsHost.Hosted<some View> {
        let hosted = OffscreenSettingsHost.render(
            Form { PhoneSection(state: state, countdownTick: nil) }.formStyle(.grouped), width: 600, height: 700
        )
        await settle(state, hosted)
        return hosted
    }

    private func settle<V: View>(_ state: PhoneSettingsState, _ hosted: OffscreenSettingsHost.Hosted<V>) async {
        await state.settle()
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        await state.settle()
    }

    @Test func rowsRenderFromTheDeviceList() async throws {
        let service = try FakePhoneService()
        let state = makeState(service)
        let hosted = await render(state)
        defer { OffscreenSettingsHost.close(hosted) }

        let labels = OffscreenSettingsHost.renderedStrings(in: hosted.view)
        for expected in [
            "Running on port 7414 · version 0.4.0 · 2 devices",
            "My iPhone", "iOS · Last seen 5 days ago", "Removed after 30 days without use · Expires Jan 24, 2027",
            "Pixel", "Android · Last seen 5 days ago", "Kept until you disconnect it · Never expires",
        ] {
            #expect(labels.contains(expected), Comment(rawValue: expected))
        }
        #expect(service.calls.contains("devices"))
        #expect(service.callsOnMain == 0)
    }

    @Test func disconnectConfirmationRevokesThatDeviceAndRefreshes() async throws {
        let service = try FakePhoneService()
        let state = makeState(service)
        let hosted = await render(state)
        defer { OffscreenSettingsHost.close(hosted) }

        // The link-style Disconnect buttons, one per device row in list order.
        let buttons = OffscreenSettingsHost.actionButtons(in: hosted.view)
        try #require(buttons.count == 2)
        buttons[0].performClick(nil)
        let device = try #require(state.pendingRevoke)
        #expect(device.id == "dev_3f9c2a7b1e604d58")
        #expect(!service.calls.contains { $0.hasPrefix("revoke") })

        let listsBefore = service.calls.filter { $0 == "devices" }.count
        state.confirmRevoke(device)
        await settle(state, hosted)

        #expect(service.calls.filter { $0.hasPrefix("revoke") } == ["revoke dev_3f9c2a7b1e604d58"])
        #expect(service.calls.filter { $0 == "devices" }.count == listsBefore + 1)
        #expect(state.devices.map(\.name) == ["Pixel"])
        #expect(!OffscreenSettingsHost.renderedStrings(in: hosted.view).contains("My iPhone"))
        #expect(state.pendingRevoke == nil)
        #expect(service.callsOnMain == 0)
    }

    @Test func turningAccessOffUninstallsWithoutPurging() async throws {
        let service = try FakePhoneService(loaded: true)
        let state = makeState(service)
        let hosted = await render(state)
        defer { OffscreenSettingsHost.close(hosted) }

        let toggle = try #require(OffscreenSettingsHost.switches(in: hosted.view).first)
        #expect(toggle.state == .on)
        #expect(toggle.isEnabled)
        toggle.performClick(nil)
        await settle(state, hosted)

        #expect(service.calls.filter { $0.hasPrefix("uninstall") || $0 == "install" } == ["uninstall purge=false"])
        #expect(!state.isEnabled)
        #expect(OffscreenSettingsHost.switches(in: hosted.view).first?.state == .off)
        #expect(state.errorMessage.isEmpty)
        #expect(service.callsOnMain == 0)
    }

    @Test func turningAccessOnInstalls() async throws {
        let service = try FakePhoneService(loaded: false)
        let state = makeState(service)
        let hosted = await render(state)
        defer { OffscreenSettingsHost.close(hosted) }

        let toggle = try #require(OffscreenSettingsHost.switches(in: hosted.view).first)
        #expect(toggle.state == .off)
        toggle.performClick(nil)
        await settle(state, hosted)

        #expect(service.calls.filter { $0.hasPrefix("uninstall") || $0 == "install" } == ["install"])
        #expect(state.isEnabled)
        #expect(OffscreenSettingsHost.switches(in: hosted.view).first?.state == .on)
    }

    @Test(.timeLimit(.minutes(1))) func turningAccessOnWaitsForTheReceiverToAnswer() async throws {
        // The first stopped answer is the on-appear check before install; the second is the receiver still starting.
        let service = try FakePhoneService(loaded: false, stoppedStatusCalls: 2)
        let retry = SteppedRetryScheduler(holds: true)
        let state = makeState(service, retry: retry)
        let hosted = await render(state)
        defer { OffscreenSettingsHost.close(hosted) }
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains("Stopped"))
        #expect(retry.pauses == 0)

        let toggle = try #require(OffscreenSettingsHost.switches(in: hosted.view).first)
        toggle.performClick(nil)
        await retry.untilHeld()
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains("Starting…"))
        #expect(!state.isReceiverRunning)

        retry.step()
        await settle(state, hosted)

        #expect(service.calls.contains("install"))
        #expect(retry.pauses == 1)
        #expect(state.isReceiverRunning)
        #expect(state.devices.map(\.name) == ["My iPhone", "Pixel"])
        let labels = OffscreenSettingsHost.renderedStrings(in: hosted.view)
        #expect(labels.contains("Running on port 7414 · version 0.4.0 · 2 devices"))
        #expect(labels.contains("My iPhone"))
        #expect(!labels.contains("Stopped"))
        #expect(service.callsOnMain == 0)
    }

    @Test func aReceiverThatNeverAnswersShowsStoppedAfterTheLastAttempt() async throws {
        let service = try FakePhoneService(loaded: false, stoppedStatusCalls: .max)
        let retry = SteppedRetryScheduler(attempts: 3)
        let state = makeState(service, retry: retry)
        let hosted = await render(state)
        defer { OffscreenSettingsHost.close(hosted) }
        let checksBefore = service.calls.filter { $0 == "status" }.count

        state.setEnabled(true)
        await settle(state, hosted)

        #expect(service.calls.filter { $0 == "status" }.count == checksBefore + 3)
        #expect(retry.pauses == 2)
        #expect(state.isEnabled)
        #expect(!state.isReceiverRunning)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains("Stopped"))
    }

    @Test func pairingCodeDecodesToTheLinkAndClosingClearsIt() async throws {
        let service = try FakePhoneService(expiresAt: "2026-12-30T09:05:00Z")
        let state = makeState(service)
        state.startPairing()
        #expect(state.isPairing)
        await state.settle()

        let invitation = try #require(state.invitation)
        #expect(invitation.link == service.link)
        let code = try #require(state.pairingCode)
        let detector = try #require(CIDetector(
            ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ))
        let decoded = detector.features(in: CIImage(cgImage: code)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(decoded == [service.link])

        let sheet = OffscreenSettingsHost.render(PhonePairingSheet(state: state, countdownTick: nil), width: 380, height: 520)
        defer { OffscreenSettingsHost.close(sheet) }
        let shown = OffscreenSettingsHost.renderedStrings(in: sheet.view)
        #expect(shown.contains(service.link))
        #expect(shown.contains("Expires in 5:00"))

        let statusChecks = service.calls.filter { $0 == "status" }.count
        state.closePairing()
        #expect(state.invitation == nil)
        #expect(state.pairingCode == nil)
        #expect(!state.isPairing)
        await state.settle()
        OffscreenSettingsHost.settleLayout(sheet.view, window: sheet.window)
        #expect(!OffscreenSettingsHost.renderedStrings(in: sheet.view).contains(service.link))
        #expect(service.calls.filter { $0 == "status" }.count == statusChecks + 1)
    }

    @Test func closingWhileTheLinkIsBeingCreatedDropsIt() async throws {
        let gate = DispatchSemaphore(value: 0)
        let service = try FakePhoneService(expiresAt: "2026-12-30T09:05:00Z", pairGate: gate)
        let state = makeState(service)
        state.startPairing()
        state.closePairing()
        gate.signal()
        await state.settle()

        #expect(service.calls.contains("pair"))
        #expect(state.invitation == nil)
        #expect(state.pairingCode == nil)
        #expect(!state.isPairing)
    }

    @Test func scratchRootDisablesTheToggle() async throws {
        let service = try FakePhoneService(usesDefaultRoot: false)
        let state = makeState(service)
        let hosted = await render(state)
        defer { OffscreenSettingsHost.close(hosted) }

        let toggle = try #require(OffscreenSettingsHost.switches(in: hosted.view).first)
        #expect(!toggle.isEnabled)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains(
            "Phone access can only be turned on or off for the default dock root. This window uses /tmp/scratch-dock, set by DORI_DOCK_HOME."
        ))
        state.setEnabled(true)
        await settle(state, hosted)
        #expect(!service.calls.contains { $0 == "install" || $0.hasPrefix("uninstall") || $0 == "agentStatus" })
    }
}
