// Package adapterhost bridges paired phones to the in-process chat adapter.
package adapterhost

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"path/filepath"
	"sync"

	chatadapter "github.com/sleepycroc/dori-dock/phone/daemon/internal/adapter"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/blobs"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/dock"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/push"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/registry"
)

// Keep the original SQLite namespace for existing receipts and file mappings.
const storageID = "dori-dock"

type Config struct {
	Home, DockBin string
	Store         *blobs.Store
	Registry      *registry.Registry
	Notify        func(context.Context, push.Notification) error
}

type Host struct {
	chat    *adapter
	stop    context.CancelFunc
	running sync.WaitGroup
}

type adapter struct {
	cfg     Config
	current *connection
	events  chan frame
}

func Start(ctx context.Context, cfg Config) (*Host, error) {
	if cfg.DockBin == "" {
		return nil, errors.New("missing dori-dock binary")
	}
	client := dock.NewClient(cfg.DockBin)
	return start(ctx, cfg, func(ctx context.Context, in io.Reader, out io.Writer) error {
		return chatadapter.Run(ctx, in, out, client, chatadapter.DefaultTiming, slog.Default())
	})
}

func start(ctx context.Context, cfg Config, run func(context.Context, io.Reader, io.Writer) error) (*Host, error) {
	home, err := filepath.Abs(cfg.Home)
	if err != nil {
		return nil, err
	}
	cfg.Home = home
	ctx, cancel := context.WithCancel(ctx)
	c := &connection{ctx: ctx, out: make(chan frame), pending: make(map[string]pendingCall), binary: dockBinary(cfg.DockBin)}
	a := &adapter{cfg: cfg, current: c, events: make(chan frame, 256)}
	h := &Host{chat: a, stop: cancel}
	requests, toAdapter := io.Pipe()
	replies, toHost := io.Pipe()
	// Closing both readers also releases writers blocked in an import or watch.
	h.running.Go(func() { <-ctx.Done(); requests.Close(); replies.Close() })
	h.running.Go(func() { a.consume(ctx) })
	serve := func(fn func() error) {
		h.running.Go(func() {
			defer cancel()
			if err := fn(); err != nil && ctx.Err() == nil {
				slog.Error("chat.stopped", "error", err)
			}
		})
	}
	serve(func() error { return c.write(toAdapter) })
	serve(func() error { return run(ctx, requests, toHost) })
	serve(func() error { return a.read(c, replies, &h.running) })
	return h, nil
}
func (h *Host) Close() { h.stop(); h.running.Wait() }

func (a *adapter) read(c *connection, out io.Reader, workers *sync.WaitGroup) error {
	decoder := json.NewDecoder(out)
	for {
		var f frame
		if err := decoder.Decode(&f); err != nil {
			return err
		}
		switch {
		case f.Method != "":
			workers.Go(func() { c.importFile(a.cfg.Store, f, workers) })
		case f.Event != "":
			select {
			case a.events <- f:
			default:
				return errors.New("adapter event queue full")
			}
		default:
			c.resolve(f)
		}
	}
}
