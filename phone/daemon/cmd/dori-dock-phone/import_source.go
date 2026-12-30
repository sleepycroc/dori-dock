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

// Directory ancestry does not detect hard links between two separate homes.
func distinctDatabases(from, home string) error {
	source, err := os.Stat(filepath.Join(from, "registry.db"))
	if err != nil {
		return err
	}
	for _, suffix := range []string{"", "-wal", "-shm", "-journal"} {
		path := filepath.Join(home, "registry.db"+suffix)
		info, err := os.Lstat(path)
		if errors.Is(err, fs.ErrNotExist) {
			continue
		}
		if err != nil {
			return err
		}
		if !info.Mode().IsRegular() || os.SameFile(source, info) {
			return fmt.Errorf("unsafe destination: %s is not independent of the source database", path)
		}
	}
	return nil
}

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

// copyDatabase copies a database with the files that hold its latest transactions, and fails if it is written
// to meanwhile, because the copies would not belong together.
func copyDatabase(from, to string) error {
	suffixes := []string{"", "-wal", "-journal"}
	before := make([]os.FileInfo, len(suffixes))
	for i, suffix := range suffixes {
		info, err := os.Stat(from + suffix)
		if suffix != "" && errors.Is(err, fs.ErrNotExist) {
			continue
		}
		if err != nil {
			return err
		}
		before[i] = info
		if err := copyFile(from+suffix, to+suffix); err != nil {
			return err
		}
	}
	for i, suffix := range suffixes {
		after, err := os.Stat(from + suffix)
		if err != nil && !errors.Is(err, fs.ErrNotExist) {
			return err
		}
		was := before[i]
		if (was == nil) != (err != nil) || was != nil &&
			(!os.SameFile(was, after) || was.Size() != after.Size() || !was.ModTime().Equal(after.ModTime())) {
			return fmt.Errorf("%s changed while it was read; stop its receiver first", from)
		}
	}
	return nil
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

// readOldDatabase brings the copied database to the current tables, using dir for scratch, and lists its blobs.
func readOldDatabase(ctx context.Context, path, dir string) (files []oldBlob, err error) {
	db, err := sql.Open("sqlite", (&url.URL{Scheme: "file", Path: path}).String())
	if err != nil {
		return nil, err
	}
	defer func() { err = errors.Join(err, db.Close()) }()
	db.SetMaxOpenConns(1)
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
	if err := db.QueryRowContext(ctx, "SELECT count(*), count(CASE name WHEN 'app' THEN 1 END) FROM pragma_table_info(?)", table).Scan(&columns, &app); err != nil {
		return err
	}
	switch {
	case columns == 0 && table == "outbox_files":
		_, err := blobs.Open(db, filepath.Join(dir, "blobs"))
		return err
	case columns == 0:
		return fmt.Errorf("not a receiver database: no table %s", table)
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
