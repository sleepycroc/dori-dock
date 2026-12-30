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
	if _, err := os.Stat(target); errors.Is(err, os.ErrNotExist) {
		if err := p.publishFiles(ctx, missing); err != nil {
			return err
		}
		return os.Link(staged, target)
	} else if err != nil {
		return err
	}

	// No registry.Open or blobs.Open here: their migrations and chmods are
	// independent commits. Existing receiver rows participate in one transaction.
	path, err := filepath.Abs(target)
	if err != nil {
		return err
	}
	u := url.URL{Scheme: "file", Path: path, RawQuery: "mode=rw&_pragma=foreign_keys(1)&_txlock=immediate"}
	db, err := sql.Open("sqlite", u.String())
	if err != nil {
		return err
	}
	defer closeResource(db)
	db.SetMaxOpenConns(1)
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
	if err := p.publishFiles(ctx, missing); err != nil {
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
