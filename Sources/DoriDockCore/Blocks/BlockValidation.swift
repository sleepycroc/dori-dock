import Foundation

public struct BlockValidationError: LocalizedError, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

public enum BlockValidation {
    public static func cleanTokenFreeField(_ raw: String, field: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.allSatisfy(\.isWhitespace), !trimmed.contains(where: \.isNewline) else {
            throw BlockValidationError("Enter a valid \(field).")
        }
        guard !SlackContent.containsToken(trimmed) else {
            throw BlockValidationError("Remove tokens from \(field).")
        }
        return trimmed
    }

    public static func cleanTokens(_ items: [String], field: String) throws -> [String]? {
        var result: [String] = []
        var seen = Set<String>()
        for raw in items {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let cleaned = try cleanTokenFreeField(trimmed, field: field)
            if seen.insert(cleaned).inserted { result.append(cleaned) }
        }
        return result.isEmpty ? nil : result
    }

    public static func validatedStatuses(_ statuses: [String], custom: [CustomStatus]) throws -> [String]? {
        let cleaned = try cleanTokens(statuses, field: "status")
        guard let cleaned else { return nil }
        let allowed = Set(ThreadStatus.allCases.map(\.rawValue) + custom.map { "custom:" + $0.id })
        guard cleaned.allSatisfy(allowed.contains) else {
            throw BlockValidationError("Unknown status filter.")
        }
        return cleaned
    }

    public static func validatedLastDays(_ days: Int?) throws -> Int? {
        guard let days else { return nil }
        guard days > 0 else {
            throw BlockValidationError("Days must be a positive integer.")
        }
        return days
    }

    public static func cleanGroupByPrefix(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == "none" { return nil }
        return try cleanTokenFreeField(trimmed, field: "group-by prefix")
    }
}
