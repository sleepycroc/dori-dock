package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/blobs"
)

type publication struct {
	home, stage string
	files       []oldBlob
	created     []string
	from        string
	source      registrySnapshot
	ids         sourceFiles
}

// The admin socket excludes the receiver and other imports. Publish the database
// last; until then every filesystem entry we add can be unlinked in reverse order.
func (p *publication) publish(ctx context.Context) (err error) {
	defer func() {
		if err != nil {
			for i := len(p.created) - 1; i >= 0; i-- {
				err = errors.Join(err, os.Remove(p.created[i]))
			}
		}
	}()
	target := filepath.Join(p.home, "registry.db")
	staged := filepath.Join(p.stage, "registry.db")
	var missing []oldBlob
	for _, file := range p.files {
		path := filepath.Join(p.home, "blobs", "sha256", file.SHA256[:2], file.SHA256)
		info, err := os.Lstat(path)
		if errors.Is(err, os.ErrNotExist) {
			missing = append(missing, file)
			continue
		}
		if err != nil || !info.Mode().IsRegular() {
			return fmt.Errorf("invalid existing blob %s", path)
		}
		if err := verifyBlob(ctx, p.home, file); err != nil {
			return fmt.Errorf("existing destination %w", err)
		}
	}
	before, err := snapshotRegistry(p.home)
	if err != nil {
		return err
	}
	candidate := staged
	original, exists := before[""]
	changed := true
	if exists {
		candidate = filepath.Join(p.stage, "merged.db")
		if err := before.copyMain(p.home, candidate); err != nil {
			return err
		}
		if err := mergeCandidate(ctx, candidate, staged); err != nil {
			return err
		}
		merged, err := stamp(candidate)
		if err != nil {
			return err
		}
		changed = merged.hash != original.hash
	} else if len(before) != 0 {
		return errors.New("orphaned SQLite companions in destination")
	}
	if err := p.ids.checkDestination(p.home); err != nil {
		return err
	}
	if err := before.unchanged(p.home); err != nil {
		return err
	}
	if err := p.source.unchanged(p.from); err != nil {
		return err
	}
	if err := p.publishFiles(ctx, missing); err != nil {
		return err
	}
	if !changed {
		return nil
	}
	if !exists {
		return os.Link(candidate, target)
	}
	// Move inactive companions out of the way before swapping the main file.
	// On failure the original database is still in place; put its companions back.
	for suffix := range before {
		if suffix == "" {
			continue
		}
		saved := filepath.Join(p.stage, "previous"+suffix)
		if err := os.Rename(target+suffix, saved); err != nil {
			return err
		}
		defer func() {
			if err != nil {
				err = errors.Join(err, os.Rename(saved, target+suffix))
			}
		}()
	}
	return os.Rename(candidate, target)
}

// All writable SQLite handles and their sidecars live inside the private stage.
func mergeCandidate(ctx context.Context, candidate, staged string) (err error) {
	path, err := filepath.Abs(candidate)
	if err != nil {
		return err
	}
	u := url.URL{Scheme: "file", Path: path, RawQuery: "mode=rw&_pragma=foreign_keys(1)&_txlock=immediate"}
	db, err := sql.Open("sqlite", u.String())
	if err != nil {
		return err
	}
	defer func() { err = errors.Join(err, db.Close()) }()
	db.SetMaxOpenConns(1)
	// The published image must contain every committed page, never a private WAL.
	var mode string
	if err := db.QueryRowContext(ctx, "PRAGMA journal_mode=DELETE").Scan(&mode); err != nil {
		return err
	}
	if mode != "delete" {
		return fmt.Errorf("unexpected staged journal mode: %s", mode)
	}
	if _, err := db.ExecContext(ctx, "ATTACH DATABASE ? AS old", staged); err != nil {
		return err
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := blobs.EnsureTables(tx); err != nil {
		return err
	}
	var counts imported
	if err := counts.merge(ctx, tx); err != nil {
		return err
	}
	return tx.Commit()
}

func (p *publication) publishFiles(ctx context.Context, missing []oldBlob) error {
	for _, file := range missing {
		if err := ctx.Err(); err != nil {
			return err
		}
		dir := p.home
		for _, component := range []string{"blobs", "sha256", file.SHA256[:2]} {
			dir = filepath.Join(dir, component)
			if err := os.Mkdir(dir, 0o700); err == nil {
				p.created = append(p.created, dir)
			} else if !errors.Is(err, os.ErrExist) {
				return err
			} else if info, err := os.Lstat(dir); err != nil || !info.IsDir() {
				return fmt.Errorf("invalid blob directory %s", dir)
			}
		}
		target := filepath.Join(dir, file.SHA256)
		staged := filepath.Join(p.stage, "blobs", "sha256", file.SHA256[:2], file.SHA256)
		if err := os.Link(staged, target); err != nil {
			return err
		}
		p.created = append(p.created, target)
	}
	return nil
}
