extension ThreadStore {
    // Preserve existing links and deduplication when upgrading a mixed-case watch.
    func normalizeGitHubKeys() throws {
        let legacy = try readRows("""
            SELECT 1 FROM source_cursor WHERE source='github' AND key GLOB '*[A-Z]*' LIMIT 1
            """, []) { _ in true }
        guard !legacy.isEmpty else { return }
        try transaction { db in
            for table in ["source_cursor", "source_links", "source_seen"] {
                // Keep event kind, SHA and timestamp after the PR number byte-for-byte.
                let key = table == "source_seen"
                    ? "lower(substr(key,1,instr(key,'#'))) || substr(key,instr(key,'#')+1)"
                    : "lower(key)"
                try db.execute("""
                    UPDATE OR IGNORE \(table) SET key=\(key) WHERE source='github' AND key!=\(key);
                    DELETE FROM \(table) WHERE source='github' AND key!=\(key);
                    """)
            }
            return false
        }
    }
}
