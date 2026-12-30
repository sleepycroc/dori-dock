package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/blobs"
)

func openOldBlob(from string, file oldBlob) (*os.File, error) {
	path := filepath.Join(from, "blobs", "sha256", file.SHA256[:2], file.SHA256)
	// Checked before opening, because opening a FIFO blocks.
	info, err := os.Stat(path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("%s: not a regular file", path)
	}
	return os.Open(path)
}

func verifyBlob(ctx context.Context, from string, file oldBlob) error {
	if !blobs.ValidName(file.Name) {
		return fmt.Errorf("blob %s: %w: %q", file.SHA256, blobs.ErrInvalidName, file.Name)
	}
	content, err := openOldBlob(from, file)
	if err != nil {
		return err
	}
	return checkContent(ctx, content, file.Blob)
}

// checkContent closes content after comparing it with what want records.
func checkContent(ctx context.Context, content io.ReadCloser, want blobs.Blob) error {
	defer content.Close()
	if err := ctx.Err(); err != nil {
		return err
	}
	hash := sha256.New()
	size, err := io.Copy(hash, content)
	if err != nil {
		return fmt.Errorf("read blob %s: %w", want.SHA256, err)
	}
	if sum := hex.EncodeToString(hash.Sum(nil)); sum != want.SHA256 || size != want.Size {
		return fmt.Errorf("blob %s: content has hash %s and %d bytes, want %d", want.SHA256, sum, size, want.Size)
	}
	return nil
}

func (file oldBlob) copyTo(ctx context.Context, store *blobs.Store, from string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	content, err := openOldBlob(from, file)
	if err != nil {
		return err
	}
	defer content.Close()
	stored, err := store.Put(content, file.Name, file.MIME)
	if err != nil {
		return err
	}
	if stored.SHA256 != file.SHA256 || stored.Size != file.Size {
		return fmt.Errorf("blob %s changed during the import", file.SHA256)
	}
	return nil
}
