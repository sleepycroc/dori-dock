import CoreImage.CIFilterBuiltins
import Foundation

enum PhoneCommand: Equatable {
    case status, pair(dev: Bool), devices, revoke(String), install, uninstall(purge: Bool)

    init(_ arguments: [String]) throws {
        switch arguments {
        case ["status"]: self = .status
        case ["pair"], ["pair", "--dev"]: self = .pair(dev: arguments.count == 2)
        case ["devices"]: self = .devices
        case ["install"]: self = .install
        case ["uninstall"], ["uninstall", "--purge"]: self = .uninstall(purge: arguments.count == 2)
        default:
            guard arguments.count == 2, arguments[0] == "revoke", !arguments[1].hasPrefix("-"),
                  !arguments[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw UsageError(message: "Expected phone status|pair [--dev]|devices|revoke <id-or-prefix>|install|uninstall [--purge]")
            }
            self = .revoke(arguments[1])
        }
    }

    func run(paths: DockPaths, executable: URL?) throws -> String {
        let client = PhoneAdminClient(socket: PhonePaths(paths: paths).socket)
        switch self {
        case .status:
            let info = try client.status()
            let endpoints = info.addresses.map { "\($0):\(info.port)" }.joined(separator: ", ")
            return """
            \(info.status) (version \(info.version))
            Addresses: \(endpoints)
            Fingerprint: \(info.fingerprint)
            Devices: \(info.deviceCount)
            """
        case let .pair(dev):
            let invite = try client.pair(dev: dev)
            return "\(invite.link)\n\(try Self.qr(invite.link))\nExpires: \(invite.expiresAt)"
        case .devices:
            return try client.devices().map { "\($0.id)\t\($0.platform)\t\($0.name)" }.joined(separator: "\n")
        case let .revoke(id):
            return try client.revoke(id: id)
        case .install, .uninstall:
            // Resolve a PATH symlink before walking up from Contents/Resources/bin.
            guard let executable else { throw PhoneAgentError.daemonMissing("unknown bundle") }
            let bundle = (0..<4).reduce(executable.resolvingSymlinksInPath()) { url, _ in url.deletingLastPathComponent() }
            let agent = PhoneAgent(paths: paths, bundle: bundle)
            if case let .uninstall(purge) = self {
                try agent.uninstall(purge: purge)
                return "Phone receiver disabled."
            }
            try agent.install()
            return "Phone receiver installed."
        }
    }

    // Each terminal cell holds two vertically adjacent modules on a white background.
    static func qr(_ link: String) throws -> String {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { throw PhoneAdminError.invalidReply }
        let side = Int(image.extent.width)
        var pixels = [UInt8](repeating: 0, count: side * side)
        CIContext().render(image, toBitmap: &pixels, rowBytes: side, bounds: image.extent,
                           format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        func dark(_ x: Int, _ y: Int) -> Int {
            guard (0..<side).contains(x), (0..<side).contains(y) else { return 0 }
            return pixels[y * side + x] < 128 ? 1 : 0
        }
        let blocks = [" ", "▀", "▄", "█"]
        return stride(from: -4, to: side + 4, by: 2).map { y in
            let row = (-4..<(side + 4)).map { x in blocks[dark(x, y) + 2 * dark(x, y + 1)] }.joined()
            return "\u{1B}[30;107m\(row)\u{1B}[0m"
        }.joined(separator: "\n")
    }
}
