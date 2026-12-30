package main

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestBundleUpdate(t *testing.T) {
	for _, change := range []string{"unchanged", "replace receiver", "remove CLI", "resize CLI"} {
		t.Run(change, func(t *testing.T) {
			dir := t.TempDir()
			receiver, cli := filepath.Join(dir, "receiver"), filepath.Join(dir, "cli")
			replacement := filepath.Join(dir, "new")
			for _, path := range []string{receiver, cli, replacement} {
				if err := os.WriteFile(path, []byte("bin"), 0o700); err != nil {
					t.Fatal(err)
				}
				if err := os.Chtimes(path, time.Unix(1, 0), time.Unix(1, 0)); err != nil {
					t.Fatal(err)
				}
			}
			files, err := snapshot(receiver, cli)
			if err != nil {
				t.Fatal(err)
			}
			switch change {
			case "replace receiver":
				err = os.Rename(replacement, receiver)
			case "remove CLI":
				err = os.Remove(cli)
			case "resize CLI":
				err = os.Truncate(cli, 1)
			}
			if err != nil {
				t.Fatal(err)
			}
			ticks := make(chan time.Time, 1)
			ticks <- time.Time{}
			close(ticks)
			if got := files.waitForUpdate(t.Context(), ticks); got != (change != "unchanged") {
				t.Fatalf("restart = %t", got)
			}
		})
	}
}
