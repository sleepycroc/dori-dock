package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/url"
	"os"
	"path/filepath"
	"regexp"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/blobs"
)

// importedApp is the only app whose files an earlier receiver may bring along.
const importedApp = "dori-dock"

var blobSHA = regexp.MustCompile(`^[0-9a-f]{64}$`)

// refuseInside fails if path is, or would be created, in the directory from, which an import must not change.
func refuseInside(from, path string) error {
	source, err := os.Stat(from)
	if err != nil {
		return err
	}
	dir, err := filepath.Abs(path)
	if err != nil {
		return err
	}
	for {
		real, err := filepath.EvalSymlinks(dir)
		if err == nil {
			dir = real
			break
		}
		if !errors.Is(err, fs.ErrNotExist) {
			return err
		}
		dir = filepath.Dir(dir)
	}
	for {
		info, err := os.Stat(dir)
		if err != nil {
			return err
		}
		if os.SameFile(info, source) {
			return fmt.Errorf("%s is inside the home to import from", path)
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return nil
		}
		dir = parent
	}
}

func copyFile(from, to string) error {
	source, err := os.Open(from)
	if err != nil {
		return err
	}
	defer source.Close()
	target, err := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	_, err = io.Copy(target, source)
	return errors.Join(err, target.Close())
}

// Normalize only private working tables. The verified byte copy is attached immutable.
func readOldDatabase(ctx context.Context, path, dir string) (files []oldBlob, err error) {
	db, err := sql.Open("sqlite", (&url.URL{Scheme: "file", Path: path}).String())
	if err != nil {
		return nil, err
	}
	defer func() { err = errors.Join(err, db.Close()) }()
	db.SetMaxOpenConns(1)
	input := url.URL{Scheme: "file", Path: filepath.Join(dir, "source.db"), RawQuery: "mode=ro&immutable=1"}
	if _, err := db.ExecContext(ctx, "ATTACH DATABASE ? AS original", input.String()); err != nil {
		return nil, err
	}
	for _, table := range []string{"blobs", "message_files", "outbox_files"} {
		if err := prepareOldTable(ctx, db, table, dir); err != nil {
			return nil, err
		}
	}
	// Canonicalization must not silently collapse distinct source rows.
	var original int
	if err := db.QueryRowContext(ctx, "SELECT count(*) FROM outbox_files").Scan(&original); err != nil {
		return nil, err
	}
	if _, err := blobs.Open(db, filepath.Join(dir, "blobs")); err != nil {
		return nil, err
	}
	var canonical int
	if err := db.QueryRowContext(ctx, "SELECT count(*) FROM outbox_files").Scan(&canonical); err != nil {
		return nil, err
	}
	if original != canonical {
		return nil, errors.New("conflicting outbox send keys")
	}
	rows, err := db.QueryContext(ctx, "SELECT sha256, size, name, mime, created_at FROM blobs ORDER BY sha256")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var file oldBlob
		if err := rows.Scan(&file.SHA256, &file.Size, &file.Name, &file.MIME, &file.createdAt); err != nil {
			return nil, err
		}
		// The hash becomes part of a path.
		if !blobSHA.MatchString(file.SHA256) {
			return nil, fmt.Errorf("invalid blob hash %q", file.SHA256)
		}
		files = append(files, file)
	}
	return files, rows.Err()
}

func prepareOldTable(ctx context.Context, db *sql.DB, table, dir string) error {
	var columns, app int
	if err := db.QueryRowContext(ctx, "SELECT count(*), count(CASE name WHEN 'app' THEN 1 END) FROM pragma_table_info(?, 'original')", table).Scan(&columns, &app); err != nil {
		return err
	}
	switch {
	case columns == 0 && table == "outbox_files":
		_, err := blobs.Open(db, filepath.Join(dir, "blobs"))
		return err
	case columns == 0:
		return fmt.Errorf("not a receiver database: no table %s", table)
	}
	if _, err := db.ExecContext(ctx, "CREATE TABLE "+table+" AS SELECT * FROM original."+table); err != nil {
		return err
	}
	switch {
	case table == "blobs" && app == 0:
		return nil
	case app == 0:
		_, err := db.ExecContext(ctx, "ALTER TABLE "+table+" ADD COLUMN app TEXT NOT NULL DEFAULT '"+importedApp+"'")
		return err
	}
	var other string
	err := db.QueryRowContext(ctx, "SELECT quote(app) FROM "+table+" WHERE app IS NOT ? LIMIT 1", importedApp).Scan(&other)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return fmt.Errorf("%s has files of app %s, want only %s", table, other, importedApp)
}
