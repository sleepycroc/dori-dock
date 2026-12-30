package main

import (
	"database/sql"
	"maps"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestImportCompanionIsolation(t *testing.T) {
	for _, scenario := range []string{"-journal", "-wal", "-shm", "blob", "independent journal"} {
		t.Run(scenario, func(t *testing.T) {
			source := oldHome(t, "", "PERSIST")
			check(t, source.Close())
			check(t, os.Mkdir("seed", 0o700))
			seed, err := sql.Open("sqlite", "seed/registry.db")
			check(t, err)
			execute(t, seed, strings.ReplaceAll(oldTables, "APP", ""))
			check(t, seed.Close())
			_, err = runImport(t, "--from", "seed", "--home", "new")
			check(t, err)

			journal := "old/registry.db-journal"
			data, err := os.ReadFile(journal)
			check(t, err)
			if len(data) == 0 {
				t.Fatal("missing inactive PERSIST journal")
			}
			switch scenario {
			case "independent journal":
				check(t, os.WriteFile("new/registry.db-journal", data, 0o600))
			case "blob":
				name := strings.Replace(oldBlobPath("first"), "old", "new", 1)
				check(t, os.MkdirAll(filepath.Dir(name), 0o700))
				check(t, os.Link(oldBlobPath("first"), name))
			default:
				file := "old/registry.db" + scenario
				if scenario != "-journal" {
					check(t, os.WriteFile(file, nil, 0o600))
				}
				check(t, os.Link(file, "new/registry.db"+scenario))
			}
			before := tree(t, "old")
			dest := tree(t, "new")
			out, err := runImport(t, "--from", "old", "--home", "new")
			if !maps.Equal(before, tree(t, "old")) {
				t.Error("source store changed")
			}
			if scenario == "independent journal" {
				check(t, err)
				if out != importedAll {
					t.Errorf("independent control: %q", out)
				}
			} else if err == nil || out != "" || !maps.Equal(dest, tree(t, "new")) {
				t.Errorf("shared file not refused before writes: %q, %v", out, err)
			}
		})
	}
}
