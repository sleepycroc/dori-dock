import DoriDockCore
import SwiftUI

struct PhoneSection: View {
    @Bindable var state: PhoneSettingsState
    /// Seconds between countdown updates in the pairing sheet; nil draws it once.
    var countdownTick: TimeInterval? = 1

    var body: some View {
        Section("Phone") {
            LabeledContent("Receiver") {
                Text(verbatim: Self.receiverLine(state.receiver))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .onAppear { state.refresh() }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Phone access", isOn: Binding(get: { state.isEnabled }, set: { state.setEnabled($0) }))
                    .toggleStyle(.switch)
                    .disabled(!state.usesDefaultRoot || state.isChangingAccess)
                Text(verbatim: accessCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            ForEach(state.devices, id: \.id) { device in
                deviceRow(device)
            }
            if state.isReceiverRunning, state.devices.isEmpty {
                Text("No phones are paired.")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Button("Pair a phone…", systemImage: "qrcode") { state.startPairing() }
                .disabled(!state.isReceiverRunning)
                .sheet(isPresented: $state.isPairing, onDismiss: { state.closePairing() }) {
                    PhonePairingSheet(state: state, countdownTick: countdownTick)
                }
            if !state.errorMessage.isEmpty {
                Text(verbatim: state.errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private var accessCaption: String {
        if state.usesDefaultRoot {
            "Turning this off stops the phone receiver. Paired phones, their data, and shared files stay on this Mac."
        } else {
            "Phone access can only be turned on or off for the default dock root. This window uses \(state.rootPath), set by DORI_DOCK_HOME."
        }
    }

    private func deviceRow(_ device: PhoneAdminClient.Device) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.name)
                Text(verbatim: Self.seenLine(device, now: state.now()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: Self.retentionLine(device))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            Spacer(minLength: 8)
            Button("Disconnect…", role: .destructive) { state.requestRevoke(device) }
                .buttonStyle(.link)
                .confirmationDialog(
                    "Disconnect \(device.name)?",
                    isPresented: Binding(
                        get: { state.pendingRevoke?.id == device.id },
                        set: { if !$0, state.pendingRevoke?.id == device.id { state.pendingRevoke = nil } }
                    ),
                    presenting: device
                ) { device in
                    Button("Disconnect", role: .destructive) { state.confirmRevoke(device) }
                    Button("Cancel", role: .cancel) {}
                } message: { device in
                    Text(verbatim: "\(device.name) loses access to dori-dock right away. Pair it again to reconnect.")
                }
        }
        .padding(.vertical, 2)
    }

    static let english = Locale(identifier: "en_US")

    static func receiverLine(_ receiver: PhoneSettingsState.Receiver) -> String {
        switch receiver {
        case .checking: "Checking…"
        case .starting: "Starting…"
        case .stopped: "Stopped"
        case .running(let status):
            "Running on port \(status.port) · version \(status.version) · "
                + (status.deviceCount == 1 ? "1 device" : "\(status.deviceCount) devices")
        }
    }

    static func seenLine(_ device: PhoneAdminClient.Device, now: Date) -> String {
        let platform = switch device.platform {
        case "ios": "iOS"
        case "android": "Android"
        default: device.platform
        }
        guard let seen = PhoneSettingsState.date(device.lastSeenAt) else {
            return "\(platform) · Last seen \(device.lastSeenAt)"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = english
        formatter.unitsStyle = .full
        return "\(platform) · Last seen \(formatter.localizedString(for: min(seen, now), relativeTo: now))"
    }

    static func retentionLine(_ device: PhoneAdminClient.Device) -> String {
        switch (device.retention.kind, device.retention.days) {
        case ("forever", _):
            return "Kept until you disconnect it · Never expires"
        case ("idle", let days?):
            let unused = "Removed after \(days) days without use"
            guard let seen = PhoneSettingsState.date(device.lastSeenAt) else { return unused }
            let expiry = seen.addingTimeInterval(TimeInterval(days) * 86_400)
            return "\(unused) · Expires \(expiry.formatted(.dateTime.month(.abbreviated).day().year().locale(english)))"
        case (let kind, _):
            return "Retention: \(kind)"
        }
    }

    static func countdown(until expiry: Date, now: Date) -> String? {
        let seconds = Int(expiry.timeIntervalSince(now).rounded(.down))
        guard seconds > 0 else { return nil }
        return String(format: "Expires in %d:%02d", seconds / 60, seconds % 60)
    }
}

struct PhonePairingSheet: View {
    @Bindable var state: PhoneSettingsState
    var countdownTick: TimeInterval?

    var body: some View {
        VStack(spacing: 14) {
            Text("Pair a phone").font(.headline)
            if let invitation = state.invitation {
                if let code = state.pairingCode {
                    Image(decorative: code, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 240, height: 240)
                        .accessibilityLabel("Pairing QR code")
                }
                Text("Scan the code with the dori-dock app on your phone, or open this link on the phone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: invitation.link)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                expiry(invitation)
            } else if !state.pairingError.isEmpty {
                Text(verbatim: state.pairingError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Button("Try again") { state.startPairing() }
            } else {
                ProgressView("Creating a pairing link…")
            }
            HStack {
                Spacer()
                Button("Done") { state.isPairing = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    @ViewBuilder
    private func expiry(_ invitation: PhoneAdminClient.Invitation) -> some View {
        if let expiry = state.pairingExpiry {
            if let countdownTick {
                TimelineView(.periodic(from: .now, by: countdownTick)) { context in
                    countdown(until: expiry, now: context.date)
                }
            } else {
                countdown(until: expiry, now: state.now())
            }
        } else {
            Text(verbatim: "Expires \(invitation.expiresAt)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func countdown(until expiry: Date, now: Date) -> some View {
        if let text = PhoneSection.countdown(until: expiry, now: now) {
            Text(verbatim: text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        } else {
            HStack(spacing: 8) {
                Text("This link expired.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("New link") { state.startPairing() }
            }
        }
    }
}
