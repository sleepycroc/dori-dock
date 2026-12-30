package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/clock"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/registry"
)

// The tables of an earlier receiver, with APP where some versions had an app column.
const oldTables = `
CREATE TABLE blobs (sha256 TEXT PRIMARY KEY, size INTEGER NOT NULL, name TEXT NOT NULL, mime TEXT NOT NULL,
	created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')));
CREATE TABLE message_files (APP space TEXT NOT NULL, thread TEXT NOT NULL, message_id TEXT NOT NULL,
	position INTEGER NOT NULL, sha256 TEXT NOT NULL REFERENCES blobs (sha256), name TEXT NOT NULL,
	PRIMARY KEY (space, thread, message_id, position));
CREATE TABLE outbox_files (APP space TEXT NOT NULL, send_key TEXT NOT NULL, position INTEGER NOT NULL,
	sha256 TEXT NOT NULL REFERENCES blobs (sha256), name TEXT NOT NULL, thread TEXT, message_id TEXT,
	PRIMARY KEY (space, send_key, position));`

const (
	oldCreated  = "2025-01-02T03:04:05.678Z"
	importedAll = `{"blobs":2,"messageFiles":2,"outboxFiles":1}` + "\n"
)

func shaOf(content string) string {
	sum := sha256.Sum256([]byte(content))
	return hex.EncodeToString(sum[:])
}

func oldBlobPath(content string) string {
	sha := shaOf(content)
	return filepath.Join("old", "blobs", "sha256", sha[:2], sha)
}

// oldHome fills ./old in a new working directory, which keeps socket paths short. The database stays open.
func oldHome(t *testing.T, appColumn, journal string) *sql.DB {
	t.Helper()
	t.Chdir(t.TempDir())
	check(t, os.Mkdir("old", 0o700))
	db, err := sql.Open("sqlite", filepath.Join("old", "registry.db"))
	check(t, err)
	db.SetMaxOpenConns(1)
	t.Cleanup(func() { check(t, db.Close()) })
	execute(t, db, "PRAGMA journal_mode="+journal)
	execute(t, db, strings.ReplaceAll(oldTables, "APP", appColumn))
	for content, name := range map[string]string{"first": "one.txt", "second": "two.bin"} {
		path := oldBlobPath(content)
		check(t, os.MkdirAll(filepath.Dir(path), 0o700))
		check(t, os.WriteFile(path, []byte(content), 0o600))
		execute(t, db, "INSERT INTO blobs VALUES (?, ?, ?, 'application/x-old', ?)", shaOf(content), len(content), name, oldCreated)
	}
	execute(t, db, "INSERT INTO message_files (space, thread, message_id, position, sha256, name) VALUES ('work', 'T1', 'm1', 0, ?, 'sent.txt'), ('work', 'T1', 'm1', 1, ?, 'two.bin')",
		shaOf("first"), shaOf("second"))
	execute(t, db, "INSERT INTO outbox_files (space, send_key, position, sha256, name, thread, message_id) VALUES ('work', 'k1', 0, ?, 'sent.txt', 'T1', 'm1')",
		shaOf("first"))
	return db
}

func execute(t *testing.T, db *sql.DB, query string, args ...any) {
	t.Helper()
	_, err := db.ExecContext(t.Context(), query, args...)
	check(t, err)
}

func runImport(t *testing.T, args ...string) (string, error) {
	t.Helper()
	out, err := os.Create(filepath.Join(t.TempDir(), "stdout"))
	check(t, err)
	defer out.Close()
	stdout := os.Stdout
	os.Stdout = out
	defer func() { os.Stdout = stdout }()
	importErr := importCommand(args)
	printed, err := os.ReadFile(out.Name())
	check(t, err)
	return string(printed), importErr
}

// tree describes everything under root that an import could change.
func tree(t *testing.T, root string) map[string]string {
	t.Helper()
	files := map[string]string{}
	check(t, filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		files[path] = info.Mode().String() + " " + info.ModTime().String()
		if info.Mode().IsRegular() {
			content, err := os.ReadFile(path)
			if err != nil {
				return err
			}
			files[path] += " " + shaOf(string(content))
		}
		return nil
	}))
	return files
}

func openNew(t *testing.T) *sql.DB {
	t.Helper()
	db, err := registry.Open(t.Context(), "new", clock.Real{})
	check(t, err)
	return db.DB()
}

func rowsOf(t *testing.T, db *sql.DB, query string) []string {
	t.Helper()
	rows, err := db.QueryContext(t.Context(), query)
	check(t, err)
	defer rows.Close()
	var all []string
	for rows.Next() {
		var row string
		check(t, rows.Scan(&row))
		all = append(all, row)
	}
	check(t, rows.Err())
	return all
}
