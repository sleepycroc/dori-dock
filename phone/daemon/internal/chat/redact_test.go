package chat_test

import (
	"testing"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/chat"
)

func TestPublicSlackSenderDropsIDsButKeepsNamesAndTitles(t *testing.T) {
	for _, tc := range []struct {
		name string
		want any
	}{
		{"U0123456789", nil},
		{" W01TEAM42 ", nil},
		{"B01BOT42", nil},
		{"/tmp/U0123456789", nil},
		{"  ", nil},
		{"You", "You"},
		{"Bea", "Bea"},
		{"Will Smith", "Will Smith"},
	} {
		result, err := chat.Public(map[string]string{"slackSenderName": tc.name, "title": "U0123456789"})
		if err != nil {
			t.Fatal(err)
		}
		row, ok := result.(map[string]any)
		if !ok || row["title"] != "U0123456789" {
			t.Fatalf("changed legacy title: %v", result)
		}
		if got, present := row["slackSenderName"]; !present || got != tc.want {
			t.Errorf("sender %q: got %v (present %v), want %v", tc.name, got, present, tc.want)
		}
	}
}

func TestTitlesShowOnlyTheNameOfMacPaths(t *testing.T) {
	for text, want := range map[string]string{
		"/Users/me/a.txt":                              "a.txt",
		"see /Users/me/a.txt.":                         "see a.txt.",
		"/Users/me/a.txt please":                       "a.txt please",
		"File:/tmp/x/log.log, /private/var/y.log":      "File:log.log, y.log",
		"(/Users/me/a.txt)":                            "(a.txt)",
		"/Users/me/app/(tabs)/page.tsx:12":             "page.tsx:12",
		"/Users/me/copy(1)":                            "copy(1)",
		"/Users/me/dir/":                               "dir",
		"~/notes/todo.md":                              "todo.md",
		"/users/me/lower.txt":                          "lower.txt",
		`open "/Users/me/My Files/a b.txt" now`:        `open "a b.txt" now`,
		"`/Users/me/My Files/a b.txt`":                 "`a b.txt`",
		`/Users/me/My\ Files/a.txt`:                    "a.txt",
		"`/usr/bin/diff /Users/me/a /Users/me/b`":      "`diff a b`",
		"[log](/Users/me/a.log)":                       "[log](a.log)",
		"file:///Users/me/My%20Files/a%20b.txt done":   "a b.txt done",
		"vscode://file/Users/me/a.go:3":                "a.go:3",
		"https://example.com/Users/me/a.txt":           "https://example.com/Users/me/a.txt",
		"POST /v1/pair and/or ./etc/x, src/bin/y, 1/2": "POST /v1/pair and/or ./etc/x, src/bin/y, 1/2",
	} {
		t.Run(text, func(t *testing.T) {
			result, err := chat.Public(chat.Thread{Title: &text, DisplayTitle: text})
			if err != nil {
				t.Fatal(err)
			}
			got := result.(map[string]any)
			if got["displayTitle"] != want || got["title"] != want {
				t.Errorf("got %q and %q, want %q", got["displayTitle"], got["title"], want)
			}
		})
	}
}
