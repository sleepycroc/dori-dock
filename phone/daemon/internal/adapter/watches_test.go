package adapter_test

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/adapter"
)

// Supply ticks only after the fake CLI has the next answer ready.
func manualTiming(t *testing.T) (adapter.Timing, chan<- time.Time, chan<- time.Time) {
	t.Helper()
	refresh, retry := make(chan time.Time, 2), make(chan time.Time, 1)
	timing := adapter.DefaultTiming
	timing.After = func(wait time.Duration) <-chan time.Time {
		if wait == adapter.DefaultTiming.Refresh {
			return refresh
		}
		return retry
	}
	t.Cleanup(func() {
		if len(refresh) != 0 || len(retry) != 0 {
			t.Error("watch advanced without consuming its scheduled tick")
		}
	})
	return timing, refresh, retry
}

func TestWatchEventsReachTheDaemonAfterTheirFilesAreImported(t *testing.T) {
	path := filepath.Join(t.TempDir(), "report.pdf")
	if err := os.WriteFile(path, []byte("report"), 0o600); err != nil {
		t.Fatal(err)
	}
	fake := newFakeDock(t)
	fake.answer("messages", fileMessage(path))
	h, watch := startAdapter(t, fake, adapter.DefaultTiming)

	watch.emit(t, readyLine)
	requireJSON(t, receive(t, h.events, "ready"), `{"event":"ready","profile":"work","payload":{}}`)

	watch.emit(t, `{"api":1,"event":"something.new"}`)
	watch.emit(t, changedLine)
	requireJSON(t, receive(t, h.events, "thread.changed"),
		`{"event":"thread.changed","profile":"work","payload":{"thread":`+threadB+`}}`)
	if got := h.importedPaths(); !slices.Equal(got, []string{path}) {
		t.Errorf("imported %q before the event", got)
	}

	watch.emit(t, doneLine)
	requireJSON(t, receive(t, h.events, "thread.done"),
		`{"event":"thread.done","profile":"work","payload":{"thread":`+threadB+`}}`)
}

func TestAChangeIsReportedWhenItsMessagesCannotBeRead(t *testing.T) {
	fake := newFakeDock(t)
	fake.handle("messages", func([]string) reply {
		return reply{1, `{"api":1,"error":{"code":"internal","message":"database is locked"}}`}
	})
	h, watch := startAdapter(t, fake, adapter.DefaultTiming)

	watch.emit(t, changedLine)

	if got := receive(t, h.events, "thread.changed"); got["event"] != "thread.changed" {
		t.Errorf("got %v", got)
	}
}

func TestACrashedWatchIsRestarted(t *testing.T) {
	fake := newFakeDock(t)
	timing, _, retry := manualTiming(t)
	h, watch := startAdapter(t, fake, timing)

	close(watch.crash)
	retry <- time.Time{}
	restarted := receive(t, fake.watches, "the restarted watch")
	restarted.emit(t, readyLine)

	requireJSON(t, receive(t, h.events, "ready"), `{"event":"ready","profile":"work","payload":{}}`)
}

func TestWatchesFollowAddedAndRemovedProfiles(t *testing.T) {
	fake := newFakeDock(t)
	timing, refresh, _ := manualTiming(t)
	_, work := startAdapter(t, fake, timing)

	fake.answer("profiles", twoProfiles)
	refresh <- time.Time{}
	home := receive(t, fake.watches, "the added profile's watch")
	if home.dori != "home" {
		t.Fatalf("watching %s", home.dori)
	}

	fake.answer("profiles", goldenProfiles)
	refresh <- time.Time{}
	receive(t, home.stopped, "the removed profile's watch to stop")
	select {
	case <-work.stopped:
		t.Error("the remaining profile's watch was stopped")
	default:
	}
}

func TestWatchesSurviveAFailedProfileRead(t *testing.T) {
	fake := newFakeDock(t)
	timing, refresh, retry := manualTiming(t)
	h, watch := startAdapter(t, fake, timing)
	failed := make(chan struct{})
	reads := 0 // Profile reads run one at a time.
	fake.handle("profiles", func([]string) reply {
		if reads++; reads == 2 { // The first failure has been handled by the time of the second read.
			close(failed)
		}
		return reply{1, `{"api":1,"error":{"code":"internal","message":"cannot decode settings"}}`}
	})
	refresh <- time.Time{}
	retry <- time.Time{}
	receive(t, failed, "two failed reads")

	watch.emit(t, readyLine)

	receive(t, h.events, "ready")
}

func TestListingAnUnknownSpaceReadsTheProfilesAgain(t *testing.T) {
	fake := newFakeDock(t)
	fake.answer("threads", goldenThreads)
	h, _ := startAdapter(t, fake, adapter.DefaultTiming)
	fake.answer("profiles", twoProfiles)

	h.result("threads.list", object{"profile": "home"})

	if got := receive(t, fake.watches, "the new profile's watch"); got.dori != "home" {
		t.Errorf("watching %s", got.dori)
	}
}
