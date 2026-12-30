package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/admin"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/blobs"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/clock"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/registry"
)

// imported counts what the earlier home has, all of which the new home has after an import.
type imported struct {
	Blobs        int `json:"blobs"`
	MessageFiles int `json:"messageFiles"`
	OutboxFiles  int `json:"outboxFiles"`
}

type oldBlob struct {
	blobs.Blob
	createdAt string
}

// importCommand copies the stored files of an earlier receiver home, and what they belong to, into a new one.
// It can be repeated: what the new home already has stays.
func importCommand(args []string) error {
	flags := flag.NewFlagSet("import", flag.ContinueOnError)
	from := flags.String("from", "", "receiver directory to import from (required)")
	home := flags.String("home", "", "private daemon directory to import into (required)")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if *from == "" || *home == "" || flags.NArg() != 0 {
		return errors.New("usage: import --from <old home> --home <new home>")
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	counts, err := importHome(ctx, *from, *home)
	if err != nil {
		return fmt.Errorf("import: %w", err)
	}
	return json.NewEncoder(os.Stdout).Encode(counts)
}

func importHome(ctx context.Context, from, home string) (result imported, err error) {
	for _, path := range []string{home, filepath.Join(home, "registry.db"), filepath.Join(home, "blobs", "sha256")} {
		if err := refuseInside(from, path); err != nil {
			return imported{}, err
		}
	}
	source, err := snapshotRegistry(from)
	if err != nil {
		return imported{}, err
	}
	defer func() { err = errors.Join(err, source.unchanged(from)) }()
	ids := sourceFiles{}
	if err := filepath.WalkDir(from, func(path string, entry os.DirEntry, err error) error {
		if err != nil || entry.IsDir() {
			return err
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		ids[identity(info)] = true
		return nil
	}); err != nil {
		return imported{}, err
	}
	if err := ids.checkDestination(home); err != nil {
		return imported{}, err
	}
	temp, err := os.MkdirTemp("", "dori-dock-phone-import-")
	if err != nil {
		return imported{}, err
	}
	defer os.RemoveAll(temp)
	// Even a read-only connection can create or change the files next to a database, so SQLite only sees a copy.
	database := filepath.Join(temp, "normalized.db")
	if err := source.copyMain(from, filepath.Join(temp, "source.db")); err != nil {
		return imported{}, err
	}
	files, err := readOldDatabase(ctx, database, temp)
	if err != nil {
		return imported{}, err
	}
	// Checked before the new home is touched.
	for _, file := range files {
		if err := refuseInside(from, filepath.Join(home, "blobs", "sha256", file.SHA256[:2])); err != nil {
			return imported{}, err
		}
		if err := verifyBlob(ctx, from, file); err != nil {
			return imported{}, err
		}
	}

	_, statErr := os.Stat(home)
	if err := os.MkdirAll(home, 0o700); err != nil {
		return imported{}, err
	}
	if errors.Is(statErr, os.ErrNotExist) {
		defer os.Remove(home) // Only removes an empty home after a rejected import.
	}
	// Holding the socket also keeps a daemon from starting during the import.
	sock, err := admin.Listen(home)
	if err != nil {
		return imported{}, err
	}
	defer closeResource(sock)
	stage, err := os.MkdirTemp(home, ".import-")
	if err != nil {
		return imported{}, err
	}
	defer os.RemoveAll(stage)
	plan := publication{home: home, stage: stage, files: files, ids: ids, from: from, source: source}
	counts, err := plan.prepare(ctx, from, database)
	if err != nil {
		return imported{}, err
	}
	if err := plan.publish(ctx); err != nil {
		return imported{}, err
	}
	return counts, nil
}

// Only the private staging registry runs migrations and the normal blob writer.
func (p *publication) prepare(ctx context.Context, from, database string) (counts imported, err error) {
	db, err := registry.Open(ctx, p.stage, clock.Real{})
	if err != nil {
		return imported{}, err
	}
	defer func() { err = errors.Join(err, db.DB().Close()) }()
	store, err := blobs.Open(db.DB(), filepath.Join(p.stage, "blobs"))
	if err != nil {
		return imported{}, err
	}
	for _, file := range p.files {
		if err := file.copyTo(ctx, store, from); err != nil {
			return imported{}, err
		}
		if _, err := db.DB().ExecContext(ctx, "UPDATE blobs SET created_at = ? WHERE sha256 = ?", file.createdAt, file.SHA256); err != nil {
			return imported{}, err
		}
	}
	if _, err := db.DB().ExecContext(ctx, "ATTACH DATABASE ? AS old", database); err != nil {
		return imported{}, err
	}
	if err := db.Transaction(ctx, func(tx *sql.Tx) error {
		return counts.merge(ctx, tx)
	}); err != nil {
		return imported{}, err
	}
	for _, file := range p.files {
		_, content, err := store.Get(file.SHA256)
		if err != nil {
			return imported{}, fmt.Errorf("imported blob %s: %w", file.SHA256, err)
		}
		if err := checkContent(ctx, content, file.Blob); err != nil {
			return imported{}, fmt.Errorf("imported %w", err)
		}
	}
	return counts, nil
}

func (counts *imported) merge(ctx context.Context, tx *sql.Tx) error {
	for _, table := range []struct {
		name, columns string
		count         *int
	}{
		{"blobs", "sha256, size, name, mime, created_at", &counts.Blobs},
		{"message_files", "app, space, thread, message_id, position, sha256, name", &counts.MessageFiles},
		{"outbox_files", "app, space, send_key, position, sha256, name, thread, message_id", &counts.OutboxFiles},
	} {
		source := "SELECT " + table.columns + " FROM old." + table.name
		if _, err := tx.ExecContext(ctx, "INSERT OR IGNORE INTO main."+table.name+" ("+table.columns+") "+source); err != nil {
			return fmt.Errorf("import %s: %w", table.name, err)
		}
		var total, missing int
		query := "SELECT (SELECT count(*) FROM old." + table.name + "), (SELECT count(*) FROM main." + table.name +
			"), EXISTS(" + source + " EXCEPT SELECT " + table.columns + " FROM main." + table.name + ")"
		if err := tx.QueryRowContext(ctx, query).Scan(table.count, &total, &missing); err != nil {
			return err
		}
		if total != *table.count || missing != 0 {
			return fmt.Errorf("%s differs from source (%d destination rows, %d source rows)", table.name, total, *table.count)
		}
	}
	var broken int
	if err := tx.QueryRowContext(ctx, "SELECT count(*) FROM pragma_foreign_key_check(NULL, 'main')").Scan(&broken); err != nil {
		return err
	}
	if broken != 0 {
		return fmt.Errorf("%d rows break a foreign key", broken)
	}
	var integrity string
	if err := tx.QueryRowContext(ctx, "PRAGMA main.integrity_check").Scan(&integrity); err != nil {
		return err
	}
	if integrity != "ok" {
		return fmt.Errorf("integrity_check: %s", integrity)
	}
	return nil
}
