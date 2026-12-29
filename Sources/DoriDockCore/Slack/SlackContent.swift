import Foundation

enum SlackContent {
    static func containsToken(_ value: String) -> Bool {
        value.contains(/xox[a-z]-|xapp-/) || GitHubCredentialStore.prefixes.contains { value.contains($0) }
    }

    // Drop the whole field: an echoed credential need not be one of the stored tokens
    // and punctuation or whitespace is not a reliable indication of where it ends.
    static func redacted(_ value: String) -> String {
        containsToken(value) ? "[redacted]" : value
    }
}
