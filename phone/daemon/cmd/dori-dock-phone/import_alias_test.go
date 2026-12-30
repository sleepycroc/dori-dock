package main

import (
	"maps"
	"os"
	"testing"
)

func TestImportRefusesDatabaseAlias(t *testing.T) {
	for _, link := range []string{"hard", "symbolic"} {
		t.Run(link, func(t *testing.T) {
			oldHome(t, "", "DELETE")
			check(t, os.Mkdir("new", 0o700))
			if link == "hard" {
				check(t, os.Link("old/registry.db", "new/registry.db"))
			} else {
				check(t, os.Symlink("../old/registry.db", "new/registry.db"))
			}
			before := tree(t, ".")
			out, err := runImport(t, "--from", "old", "--home", "new")
			if err == nil || out != "" || !maps.Equal(before, tree(t, ".")) {
				t.Errorf("database alias not rejected before mutation: %q, %v", out, err)
			}
		})
	}
}
