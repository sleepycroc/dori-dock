package main

import (
	"maps"
	"os"
	"strings"
	"testing"
)

func TestImportPreservesDestination(t *testing.T) {
	for _, scenario := range []string{"retry", "metadata", "distinct", "late conflict"} {
		t.Run(scenario, func(t *testing.T) {
			oldHome(t, "", "DELETE")
			_, err := runImport(t, "--from", "old", "--home", "new")
			check(t, err)
			path := strings.Replace(oldBlobPath("first"), "old", "new", 1)
			db := openNew(t)
			switch scenario {
			case "metadata":
				execute(t, db, "UPDATE blobs SET name='local.txt', created_at='2026-12-30' WHERE sha256=?", shaOf("first"))
			case "distinct":
				check(t, os.WriteFile(path, []byte("distinct"), 0o600))
			case "late conflict":
				execute(t, db, "DELETE FROM message_files WHERE position=1")
				execute(t, db, "DELETE FROM blobs WHERE sha256=?", shaOf("second"))
				check(t, os.Remove(strings.Replace(oldBlobPath("second"), "old", "new", 1)))
				execute(t, db, "UPDATE outbox_files SET thread='local'")
			}
			check(t, db.Close())
			check(t, os.Chmod(path, 0o400))
			info, err := os.Stat(path)
			check(t, err)
			before := tree(t, "new")
			out, err := runImport(t, "--from", "old", "--home", "new")
			if scenario == "retry" {
				check(t, err)
			} else if err == nil || out != "" {
				t.Errorf("expected rejection, got %q, %v", out, err)
			}
			after := tree(t, "new")
			// Binding the temporary admin socket changes only the home directory mtime.
			delete(before, "new")
			delete(after, "new")
			current, err := os.Stat(path)
			check(t, err)
			if !os.SameFile(info, current) || !maps.Equal(before, after) {
				t.Error("import changed destination files or metadata")
			}
		})
	}
}
