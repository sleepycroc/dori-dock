import CoreImage.CIFilterBuiltins
import DoriDockCore
import Foundation
import Observation

/// The receiver and launchd job behind the Phone settings section. Calls can block, so they run off the main thread.
protocol PhoneService: Sendable {
    var usesDefaultRoot: Bool { get }
    var rootPath: String { get }
    func status() throws -> PhoneAdminClient.Status
    func pair() throws -> PhoneAdminClient.Invitation
    func devices() throws -> [PhoneAdminClient.Device]
    func revoke(id: String) throws
    func agentStatus() throws -> PhoneAgent.Status
    func install() throws
    func uninstall(purge: Bool) throws
}

struct LivePhoneService: PhoneService {
    private let agent: PhoneAgent
    private let client: PhoneAdminClient
    let rootPath: String

    init(paths: DockPaths, bundle: URL = Bundle.main.bundleURL) {
        agent = PhoneAgent(paths: paths, bundle: bundle)
        client = PhoneAdminClient(socket: PhonePaths(paths: paths).socket)
        rootPath = paths.root.path
    }

    var usesDefaultRoot: Bool { agent.usesDefaultRoot }
    func status() throws -> PhoneAdminClient.Status { try client.status() }
    func pair() throws -> PhoneAdminClient.Invitation { try client.pair() }
    func devices() throws -> [PhoneAdminClient.Device] { try client.devices() }
    func revoke(id: String) throws { _ = try client.revoke(id: id) }
    func agentStatus() throws -> PhoneAgent.Status { try agent.status() }
    func install() throws { try agent.install() }
    func uninstall(purge: Bool) throws { try agent.uninstall(purge: purge) }
}

/// Paces the status checks that wait for a receiver launchd has just started.
protocol PhoneRetryScheduler: Sendable {
    /// Status checks made before a receiver that has not answered is shown as stopped.
    var attempts: Int { get }
    func pause() async
}

struct SleepingRetryScheduler: PhoneRetryScheduler {
    let attempts = 20
    func pause() async { try? await Task.sleep(for: .milliseconds(500)) }
}

@MainActor
@Observable
final class PhoneSettingsState {
    enum Receiver {
        /// launchd has the job, but the receiver has not answered yet.
        case checking, starting, stopped
        case running(PhoneAdminClient.Status)
    }

    private(set) var receiver = Receiver.checking
    private(set) var isEnabled = false
    private(set) var isChangingAccess = false
    private(set) var devices: [PhoneAdminClient.Device] = []
    private(set) var errorMessage = ""
    /// Drives the pairing sheet; closing it must go through `closePairing()`.
    var isPairing = false
    /// Kept only while the sheet is open, never logged.
    private(set) var invitation: PhoneAdminClient.Invitation?
    private(set) var pairingCode: CGImage?
    private(set) var pairingExpiry: Date?
    private(set) var pairingError = ""
    var pendingRevoke: PhoneAdminClient.Device?
    let usesDefaultRoot: Bool
    let rootPath: String
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored private let service: any PhoneService
    @ObservationIgnored private let retry: any PhoneRetryScheduler
    @ObservationIgnored private var work: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var refreshAttempt = 0
    @ObservationIgnored private var pairingAttempt = 0

    init(
        service: any PhoneService, now: @escaping () -> Date = Date.init,
        retry: any PhoneRetryScheduler = SleepingRetryScheduler()
    ) {
        self.service = service
        self.now = now
        self.retry = retry
        usesDefaultRoot = service.usesDefaultRoot
        rootPath = service.rootPath
    }

    var isReceiverRunning: Bool {
        if case .running = receiver { true } else { false }
    }

    func refresh() {
        errorMessage = ""
        start { await self.load(waitForReceiver: true) }
    }

    /// Off keeps pairings, phone data, and shared files: it only stops the receiver until it is turned back on.
    func setEnabled(_ enabled: Bool) {
        guard usesDefaultRoot, !isChangingAccess, enabled != isEnabled else { return }
        isChangingAccess = true
        isEnabled = enabled
        errorMessage = ""
        let service = service
        start {
            var installed = false
            do {
                try await Self.offMain { enabled ? try service.install() : try service.uninstall(purge: false) }
                installed = enabled
            } catch {
                self.errorMessage = BlocksProfileStore.errorMessage(error)
            }
            self.isChangingAccess = false
            await self.load(waitForReceiver: installed)
        }
    }

    func startPairing() {
        pairingAttempt += 1
        let attempt = pairingAttempt
        clearInvitation()
        isPairing = true
        let service = service
        start {
            do {
                let invite = try await Self.offMain { try service.pair() }
                guard attempt == self.pairingAttempt else { return }
                self.invitation = invite
                self.pairingCode = Self.qrCode(invite.link)
                self.pairingExpiry = Self.date(invite.expiresAt)
            } catch {
                guard attempt == self.pairingAttempt else { return }
                self.pairingError = BlocksProfileStore.errorMessage(error)
            }
            await self.load()
        }
    }

    /// Forgets the link at once, including one still being created.
    func closePairing() {
        pairingAttempt += 1
        clearInvitation()
        isPairing = false
        start { await self.load() }
    }

    func requestRevoke(_ device: PhoneAdminClient.Device) {
        pendingRevoke = device
    }

    func confirmRevoke(_ device: PhoneAdminClient.Device) {
        pendingRevoke = nil
        errorMessage = ""
        let service = service
        let id = device.id
        start {
            do {
                try await Self.offMain { try service.revoke(id: id) }
            } catch {
                self.errorMessage = BlocksProfileStore.errorMessage(error)
            }
            await self.load()
        }
    }

    /// Waits for every action started so far, and for any they start in turn.
    func settle() async {
        while let task = work.values.first {
            await task.value
        }
    }

    static func qrCode(_ link: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let scale: CGFloat = 8
        let modules = code.samplingNearest().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        // A four-module quiet zone, so cameras find the code against any background.
        let canvas = modules.extent.insetBy(dx: -4 * scale, dy: -4 * scale)
        let image = modules.composited(over: CIImage(color: .white).cropped(to: canvas))
        return CIContext().createCGImage(image, from: canvas)
    }

    /// Receiver timestamps are RFC 3339, sometimes with fractional seconds.
    static func date(_ text: String) -> Date? {
        try? Date(text.replacing(/\.\d+/, with: ""), strategy: .iso8601)
    }

    private struct Snapshot: Sendable {
        let agent: PhoneAgent.Status?
        let receiver: PhoneAdminClient.Status?
        let devices: [PhoneAdminClient.Device]
    }

    /// With `waitForReceiver`, a receiver whose launchd job is loaded but that does not answer yet is checked
    /// again, up to `retry.attempts` times, because launchd starts it before its admin socket is ready.
    private func load(waitForReceiver: Bool = false) async {
        refreshAttempt += 1
        let attempt = refreshAttempt
        let service = service
        let checksAgent = usesDefaultRoot
        var checks = 0
        while true {
            checks += 1
            do {
                let snapshot = try await Self.offMain { () -> Snapshot in
                    let agent = checksAgent ? try service.agentStatus() : nil
                    do {
                        let receiver = try service.status()
                        return Snapshot(agent: agent, receiver: receiver, devices: try service.devices())
                    } catch PhoneAdminError.offline {
                        return Snapshot(agent: agent, receiver: nil, devices: [])
                    }
                }
                guard attempt == refreshAttempt else { return }
                if !isChangingAccess {
                    isEnabled = snapshot.agent.map { $0 != .notLoaded } ?? false
                }
                let jobLoaded = snapshot.agent.map { $0 != .notLoaded } ?? false
                if snapshot.receiver == nil, waitForReceiver, jobLoaded, checks < retry.attempts {
                    receiver = .starting
                    devices = []
                } else {
                    receiver = snapshot.receiver.map(Receiver.running) ?? .stopped
                    devices = snapshot.devices
                    return
                }
            } catch {
                guard attempt == refreshAttempt else { return }
                if case .starting = receiver { receiver = .stopped }
                errorMessage = BlocksProfileStore.errorMessage(error)
                return
            }
            await retry.pause()
            guard attempt == refreshAttempt else { return }
        }
    }

    private func clearInvitation() {
        invitation = nil
        pairingCode = nil
        pairingExpiry = nil
        pairingError = ""
    }

    private func start(_ body: @escaping @MainActor () async -> Void) {
        let id = UUID()
        work[id] = Task {
            await body()
            self.work[id] = nil
        }
    }

    private nonisolated static func offMain<T: Sendable>(_ call: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try call() }.value
    }
}
