package main

import (
	"context"
	"os"
	"time"
)

type bundleFiles map[string]os.FileInfo

func snapshot(receiver, cli string) (bundleFiles, error) {
	files := make(bundleFiles)
	for _, path := range []string{receiver, cli} {
		info, err := os.Stat(path)
		if err != nil {
			return nil, err
		}
		files[path] = info
	}
	return files, nil
}

func (files bundleFiles) waitForUpdate(ctx context.Context, ticks <-chan time.Time) bool {
	for {
		select {
		case <-ctx.Done():
			return false
		case _, ok := <-ticks:
			if !ok {
				return false
			}
			for path, initial := range files {
				now, err := os.Stat(path)
				if err != nil || !os.SameFile(initial, now) || initial.Size() != now.Size() ||
					!initial.ModTime().Equal(now.ModTime()) {
					return true
				}
			}
		}
	}
}
