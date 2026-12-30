package main

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"maps"
	"os"
	"path/filepath"
	"syscall"
)

type fileID struct {
	device uint64
	inode  uint64
}

func identity(info os.FileInfo) fileID {
	stat := info.Sys().(*syscall.Stat_t)
	return fileID{uint64(stat.Dev), stat.Ino}
}

type fileStamp struct {
	id   fileID
	hash [sha256.Size]byte
}

type registrySnapshot map[string]fileStamp

func stamp(path string) (fileStamp, error) {
	f, err := os.Open(path)
	if err != nil {
		return fileStamp{}, err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return fileStamp{}, err
	}
	hash := sha256.New()
	if _, err := io.Copy(hash, f); err != nil {
		return fileStamp{}, err
	}
	return fileStamp{identity(info), [sha256.Size]byte(hash.Sum(nil))}, nil
}

func snapshotRegistry(home string) (registrySnapshot, error) {
	result := registrySnapshot{}
	for _, suffix := range []string{"", "-journal", "-wal", "-shm"} {
		path := filepath.Join(home, "registry.db"+suffix)
		info, err := os.Lstat(path)
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return nil, err
		}
		if !info.Mode().IsRegular() {
			return nil, fmt.Errorf("not a regular registry file: %s", path)
		}
		value, err := stamp(path)
		if err != nil {
			return nil, err
		}
		result[suffix] = value
	}
	return result, nil
}

func (s registrySnapshot) unchanged(home string) error {
	now, err := snapshotRegistry(home)
	if err != nil {
		return fmt.Errorf("rechecking %s: %w", home, err)
	}
	if !maps.Equal(s, now) {
		return fmt.Errorf("registry or SQLite companions changed during import: %s", home)
	}
	return nil
}

// SQLite must never recover or checkpoint the original store on our behalf.
func (s registrySnapshot) copyMain(home, target string) error {
	path := filepath.Join(home, "registry.db")
	if wal, ok := s["-wal"]; ok && wal.hash != sha256.Sum256(nil) {
		return fmt.Errorf("nonempty WAL: stop the receiver and checkpoint %s before importing", path)
	}
	if journal, ok := s["-journal"]; ok && journal.hash != sha256.Sum256(nil) {
		f, err := os.Open(path + "-journal")
		if err != nil {
			return err
		}
		defer f.Close()
		var header [28]byte
		if _, err := io.ReadFull(f, header[:]); err != nil || header != [28]byte{} {
			return fmt.Errorf("rollback journal may need recovery: %s", path)
		}
	}
	if err := copyFile(path, target); err != nil {
		return err
	}
	copy, err := stamp(target)
	if err != nil {
		return err
	}
	if copy.hash != s[""].hash || copy.id == s[""].id {
		return fmt.Errorf("independent registry snapshot verification failed: %s", path)
	}
	return s.unchanged(home)
}

type sourceFiles map[fileID]bool

func (ids sourceFiles) checkDestination(home string) error {
	for _, name := range []string{"registry.db", "registry.db-journal", "registry.db-wal", "registry.db-shm", "blobs"} {
		root := filepath.Join(home, name)
		err := filepath.WalkDir(root, func(path string, entry os.DirEntry, err error) error {
			if path == root && errors.Is(err, os.ErrNotExist) {
				return nil
			}
			if err != nil {
				return err
			}
			if entry.IsDir() && name == "blobs" {
				return nil
			}
			info, err := entry.Info()
			if err != nil {
				return err
			}
			if !info.Mode().IsRegular() || info.Sys().(*syscall.Stat_t).Nlink != 1 || ids[identity(info)] {
				return fmt.Errorf("unsafe linked or non-regular destination file: %s", path)
			}
			return nil
		})
		if err != nil {
			return err
		}
	}
	return nil
}
