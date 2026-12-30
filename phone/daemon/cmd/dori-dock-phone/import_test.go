package main

import (
	"database/sql"
	"maps"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/admin"
)

func TestImportTwice(t *testing.T) {
	for name, old := range map[string]struct{ appColumn, journal string }{
		"no app column":                   {"", "DELETE"},
		"app column, checkpointed WAL":    {"app TEXT NOT NULL DEFAULT 'dori-dock',", "WAL"},
		"no app column, checkpointed WAL": {"", "WAL"},
	} {
		t.Run(name, func(t *testing.T) {
			source := oldHome(t, old.appColumn, old.journal)
			if old.journal == "WAL" {
				before := tree(t, ".")
				out, err := runImport(t, "--from", "old", "--home", "new")
				if err == nil || !strings.Contains(err.Error(), "WAL") || out != "" || !maps.Equal(before, tree(t, ".")) {
					t.Fatalf("nonempty WAL not safely refused: %q, %v", out, err)
				}
				execute(t, source, "PRAGMA wal_checkpoint(TRUNCATE)")
			}
			before := tree(t, "old")

			for run := range 2 {
				printed, err := runImport(t, "--from", "old", "--home", "new")
				check(t, err)
				if printed != importedAll {
					t.Errorf("run %d printed %q, want %q", run+1, printed, importedAll)
				}
				if after := tree(t, "old"); !maps.Equal(after, before) {
					t.Errorf("run %d changed the old home:\n%v\nwant\n%v", run+1, after, before)
				}

				db := openNew(t)
				for query, want := range map[string][]string{
					"SELECT concat_ws('|', sha256, size, name, mime, created_at) FROM blobs ORDER BY name": {
						shaOf("first") + "|5|one.txt|application/x-old|" + oldCreated,
						shaOf("second") + "|6|two.bin|application/x-old|" + oldCreated,
					},
					"SELECT concat_ws('|', app, space, thread, message_id, position, sha256, name) FROM message_files ORDER BY position": {
						"dori-dock|work|T1|m1|0|" + shaOf("first") + "|sent.txt",
						"dori-dock|work|T1|m1|1|" + shaOf("second") + "|two.bin",
					},
					"SELECT concat_ws('|', app, space, send_key, position, sha256, name, thread, message_id) FROM outbox_files": {
						"dori-dock|work|k1|0|" + shaOf("first") + "|sent.txt|T1|m1",
					},
				} {
					if got := rowsOf(t, db, query); !reflect.DeepEqual(got, want) {
						t.Errorf("run %d, %s:\n%q\nwant\n%q", run+1, query, got, want)
					}
				}
				check(t, db.Close())
				for _, content := range []string{"first", "second"} {
					got, err := os.ReadFile(strings.Replace(oldBlobPath(content), "old", "new", 1))
					if err != nil || string(got) != content {
						t.Errorf("run %d copied %q, %v, want %q", run+1, got, err, content)
					}
				}
			}
		})
	}
}

func TestImportRefuses(t *testing.T) {
	const appColumn = "app TEXT NOT NULL DEFAULT 'dori-dock',"
	for name, c := range map[string]struct {
		prepare func(t *testing.T, old *sql.DB)
		home    string
		want    string
	}{
		"a running destination": {func(t *testing.T, _ *sql.DB) {
			check(t, os.Mkdir("new", 0o700))
			sock, err := admin.Listen("new")
			check(t, err)
			t.Cleanup(func() { check(t, sock.Close()) })
		}, "new", "already running"},
		"files of another app": {func(t *testing.T, old *sql.DB) {
			execute(t, old, "UPDATE outbox_files SET app = 'other'")
		}, "new", "other"},
		"damaged content": {func(t *testing.T, _ *sql.DB) {
			check(t, os.WriteFile(oldBlobPath("first"), []byte("fjrst"), 0o600))
		}, "new", shaOf("first")},
		"a wrong size": {func(t *testing.T, old *sql.DB) {
			execute(t, old, "UPDATE blobs SET size = 7 WHERE name = 'one.txt'")
		}, "new", shaOf("first")},
		"a missing file": {func(t *testing.T, _ *sql.DB) {
			check(t, os.Remove(oldBlobPath("first")))
		}, "new", shaOf("first")},
		"the same home":             {nil, "old", "inside"},
		"a home inside the old one": {nil, filepath.Join("old", "new"), "inside"},
		"a link into the old one": {func(t *testing.T, _ *sql.DB) {
			check(t, os.Symlink("old", "link"))
		}, filepath.Join("link", "new"), "inside"},
	} {
		t.Run(name, func(t *testing.T) {
			old := oldHome(t, appColumn, "DELETE")
			if c.prepare != nil {
				c.prepare(t, old)
			}
			before := tree(t, ".")

			printed, err := runImport(t, "--from", "old", "--home", c.home)

			if err == nil || !strings.Contains(err.Error(), c.want) || printed != "" {
				t.Errorf("import: %v, printed %q, want an error with %q", err, printed, c.want)
			}
			if after := tree(t, "."); !maps.Equal(after, before) {
				t.Errorf("a refused import changed\n%v\nto\n%v", before, after)
			}
		})
	}
}

// INSERT OR IGNORE alone would drop the old mapping and still report it as imported.
func TestImportKeepsAConflictingMapping(t *testing.T) {
	oldHome(t, "", "DELETE")
	_, err := runImport(t, "--from", "old", "--home", "new")
	check(t, err)
	db := openNew(t)
	execute(t, db, "DELETE FROM message_files WHERE position = 0")
	execute(t, db, "UPDATE message_files SET sha256 = ?", shaOf("first"))
	check(t, db.Close())

	printed, err := runImport(t, "--from", "old", "--home", "new")

	if err == nil || !strings.Contains(err.Error(), "message_files") || printed != "" {
		t.Errorf("import: %v, printed %q, want an error about message_files", err, printed)
	}
	db = openNew(t)
	defer db.Close()
	want := []string{"1|" + shaOf("first")}
	if got := rowsOf(t, db, "SELECT concat_ws('|', position, sha256) FROM message_files"); !reflect.DeepEqual(got, want) {
		t.Errorf("mappings after the failed import: %q, want %q", got, want)
	}
}

func TestImportNeedsBothHomes(t *testing.T) {
	oldHome(t, "", "DELETE")
	for _, args := range [][]string{{}, {"--from", "old"}, {"--home", "new"}, {"--from", "old", "--home", "new", "extra"}, {"--from", "missing", "--home", "new"}} {
		if printed, err := runImport(t, args...); err == nil || printed != "" {
			t.Errorf("import %q: %v, printed %q, want an error", args, err, printed)
		}
		if _, err := os.Lstat("new"); err == nil {
			t.Errorf("import %q created the new home", args)
		}
	}
}

func TestImportRejectsExtraRowsOrChangedBindings(t *testing.T) {
	for _, query := range []string{
		"UPDATE outbox_files SET thread = NULL",
		"INSERT INTO message_files SELECT app, space, thread, 'extra', position, sha256, name FROM message_files",
	} {
		t.Run(query, func(t *testing.T) {
			oldHome(t, "", "DELETE")
			_, err := runImport(t, "--from", "old", "--home", "new")
			check(t, err)
			db := openNew(t)
			execute(t, db, query)
			check(t, db.Close())
			if _, err := runImport(t, "--from", "old", "--home", "new"); err == nil {
				t.Fatal("reported success despite different file mappings")
			}
		})
	}
}
