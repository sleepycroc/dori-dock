package adapter_test

import (
	"encoding/json"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/adapter"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

// TestRealDoriDock runs the in-process adapter against the dori-dock that DORI_DOCK_BIN names, in an isolated home.
func TestRealDoriDock(t *testing.T) {
	doriDock := os.Getenv("DORI_DOCK_BIN")
	if doriDock == "" {
		t.Skip("DORI_DOCK_BIN is not set")
	}
	home := t.TempDir()
	t.Setenv("DORI_DOCK_HOME", home)
	writeSettings(t, home)
	h := runAdapter(t, doriDock, adapter.DefaultTiming)
	if ready := receive(t, h.events, "ready"); ready["event"] != "ready" || ready["profile"] != "t" {
		t.Fatalf("first event is %v", ready)
	}
	requireJSON(t, h.result("profiles.list", object{}), `{"profiles":[{"id":"t","name":"Test","selected":true}]}`)

	upload := filepath.Join(t.TempDir(), "0-screen 1.png")
	if err := os.WriteFile(upload, []byte("picture"), 0o600); err != nil {
		t.Fatal(err)
	}
	params := object{
		"profile": "t", "text": "Fix this screen", "source": "voice",
		"attachmentPaths": []string{upload}, "idempotencyKey": key,
	}
	sent := h.result("threads.send", params)
	requireJSON(t, h.result("threads.send", params), marshal(t, sent))
	thread, _ := sent["threadId"].(string)
	awaitEvent(t, h, "thread.changed", thread)

	get := object{"profile": "t", "thread": thread}
	messages := h.result("threads.get", get)["messages"].([]any)
	if len(messages) != 1 {
		t.Fatalf("a repeated send left %d messages", len(messages))
	}
	message := messages[0].(object)
	if message["id"] != key || message["source"] != "voice" {
		t.Errorf("got message %v", message)
	}
	blob, _ := storeFile(upload)
	requireJSON(t, lastSegment(message), marshal(t, object{"type": "file", "blob": blob}))

	if out, err := exec.Command(doriDock, "done", "--dori", "t", "--thread", thread, "--text", "Fixed").CombinedOutput(); err != nil {
		t.Fatalf("dori-dock done: %v: %s", err, out)
	}
	finished := awaitEvent(t, h, "thread.done", thread)
	if finished["status"] != "done" || finished["unseenDone"] != true {
		t.Errorf("finished thread is %v", finished)
	}

	h.result("threads.markSeen", get)
	listed := h.result("threads.list", object{"profile": "t"})["threads"].([]any)
	if len(listed) != 1 || listed[0].(object)["unseenDone"] != false {
		t.Errorf("threads after markSeen: %v", listed)
	}

	copies, err := filepath.Glob(filepath.Join(home, "t", "attachments", "*", "*"))
	if err != nil || len(copies) != 1 {
		t.Fatalf("attachment copies %q (%v)", copies, err)
	}
	if err := os.Remove(copies[0]); err != nil {
		t.Fatal(err)
	}
	message = h.result("threads.get", get)["messages"].([]any)[0].(object)
	requireJSON(t, lastSegment(message), marshal(t, object{"type": "missing_file", "name": filepath.Base(copies[0])}))

	if got := h.errorCode("threads.get", object{"profile": "t", "thread": "nope"}); got != "not_found" {
		t.Errorf("unknown thread gave %v", got)
	}
	if got := h.errorCode("threads.list", object{"profile": "nope"}); got != "not_found" {
		t.Errorf("unknown profile gave %v", got)
	}
}

func writeSettings(t testing.TB, home string) {
	t.Helper()
	config := filepath.Join(home, "config.json")
	settings := object{
		"profiles": []object{{
			"id": "t", "name": "Test", "workingDirectory": home, "configPath": config, "runtime": "hc",
			"delivery": object{"type": "inboundFile"},
		}},
		"selectedProfileId": "t",
		"hotkey":            object{"keyCode": 49, "modifiers": 2048},
		"speechLocale":      "ko-KR",
	}
	for path, content := range map[string]object{
		config:                               {"stateDir": filepath.Join(home, "state")},
		filepath.Join(home, "settings.json"): settings,
	} {
		data, err := json.Marshal(content)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, data, 0o600); err != nil {
			t.Fatal(err)
		}
	}
}

// awaitEvent returns the thread of the next event called name, skipping others.
func awaitEvent(t *testing.T, h *host, name, thread string) object {
	t.Helper()
	for {
		event := receive(t, h.events, name)
		if event["event"] != name {
			continue
		}
		got := event["payload"].(object)["thread"].(object)
		if got["id"] != thread {
			t.Fatalf("%s for thread %v, want %s", name, got["id"], thread)
		}
		return got
	}
}

func lastSegment(message object) any {
	segments := message["segments"].([]any)
	return segments[len(segments)-1]
}
