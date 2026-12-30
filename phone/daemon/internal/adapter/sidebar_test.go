package adapter_test

import (
	"encoding/json"
	"os"
	"strings"
	"testing"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/adapter"
)

func sidebarFixture(t *testing.T, name string) string {
	t.Helper()
	data, err := os.ReadFile("../../../proto/fixtures/" + name + ".json")
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func TestViewsListPreservesOrderAndScrubsPathsWithoutImporting(t *testing.T) {
	want := sidebarFixture(t, "chat-views-list-result")
	input := strings.Replace(want, "Teams", "/Users/me/private/Teams", 1)
	input = strings.Replace(input, `"views":`, `"api":1,"path":"/tmp/private","views":`, 1)
	fake := newFakeDock(t)
	fake.handle("views", func(args []string) reply {
		if flag(args, "--dori") != "work" {
			return reply{exitCode: 64, line: `{"api":1,"error":{"code":"usage","message":"wrong profile"}}`}
		}
		return reply{line: input}
	})
	h, _ := startAdapter(t, fake, adapter.DefaultTiming)
	requireJSON(t, h.result("views.list", object{"profile": "work"}), want)
	if paths := h.importedPaths(); len(paths) != 0 {
		t.Fatalf("views imported files: %v", paths)
	}
	if got := h.errorCode("views.list", object{}); got != "bad_request" {
		t.Fatalf("missing profile: %v", got)
	}
}

func TestSlackRowSurvivesListAndDetailWithoutMacPaths(t *testing.T) {
	want := sidebarFixture(t, "chat-threads-get-result.slack")
	var detail struct {
		Thread json.RawMessage `json:"thread"`
	}
	if err := json.Unmarshal([]byte(want), &detail); err != nil {
		t.Fatal(err)
	}
	list := `{"threads":[` + string(detail.Thread) + `]}`
	cli := func(result string) string {
		result = strings.Replace(result, `"Sam"`, `"/Users/private/Sam"`, 1)
		return strings.Replace(result, "{", `{"api":1,`, 1)
	}
	fake := newFakeDock(t)
	fake.answer("threads", cli(list))
	fake.answer("messages", cli(want))
	h, _ := startAdapter(t, fake, adapter.DefaultTiming)
	requireJSON(t, h.result("threads.list", object{"profile": "work"}), list)
	requireJSON(t, h.result("threads.get", object{"profile": "work", "thread": "A"}), want)
}
