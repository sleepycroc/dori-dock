package adapterhost

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestMain(m *testing.M) {
	if dir := os.Getenv("DORI_DOCK_PHONE_TEST_ADAPTER_DIR"); dir != "" {
		if len(os.Args) > 1 && os.Args[1] == "api" {
			if strings.Join(os.Args[1:], " ") != "api messages --dori t --thread imports" {
				os.Exit(1)
			}
			attachments := filepath.Join(dir, "t", "attachments")
			fmt.Printf(`{"api":1,"thread":{"id":"imports"},"attachmentsDirectory":%q,"messages":[{"id":"m","role":"owner","segments":[{"type":"file","path":%q,"exists":true,"managed":true}]}]}`, attachments, filepath.Join(attachments, "copy", "café.txt"))
			os.Exit(0)
		}
		os.Exit(1)
	}
	os.Exit(m.Run())
}

func (fixture *fixture) fake(r io.Reader, w io.Writer) error {
	dir := fixture.cfg.Home
	in, out := json.NewDecoder(r), json.NewEncoder(w)
	path := filepath.Join(dir, "t", "attachments", "copy", "café.txt")
	snapshot := func() map[string]string {
		data, err := os.ReadFile(filepath.Join(dir, "finish"))
		if err != nil {
			return map[string]string{"id": "T"}
		}
		return map[string]string{"id": "T", "finishedAt": string(data), "displayTitle": strings.Repeat("✓", 121)}
	}
	emit := func(name string) error {
		return out.Encode(map[string]any{"event": name, "profile": "t", "payload": map[string]any{"thread": snapshot()}})
	}
	if err := emit("ready"); err != nil {
		return err
	}
	if err := emit("thread.changed"); err != nil {
		return err
	}
	pending := ""
	var imports []blobsResult
	for {
		var f frame
		if err := in.Decode(&f); err != nil {
			return err
		}
		var result any
		switch f.Method {
		case "threads.list":
			result = map[string]any{"threads": []any{snapshot()}}
		case "profiles.list":
			result = map[string]any{"profiles": []any{}}
		case "threads.markSeen":
			var p threadRef
			if err := json.Unmarshal(f.Params, &p); err != nil {
				return err
			}
			switch p.Thread {
			case "crash":
				return io.ErrUnexpectedEOF
			case "timeout":
				// Cancel only after the host has dispatched the request and is awaiting a reply.
				fixture.expire()
				continue
			case "finish":
				if err := emit("thread.done"); err != nil {
					return err
				}
				if err := emit("ready"); err != nil {
					return err
				}
				if err := emit("thread.changed"); err != nil {
					return err
				}
				result = struct{}{}
			default:
				if err := out.Encode(frame{ID: f.ID, Error: &rpcError{"not_found", "/Users/private/detail"}}); err != nil {
					return err
				}
				continue
			}
		case "threads.send":
			var p adapterSend
			if err := json.Unmarshal(f.Params, &p); err != nil {
				return err
			}
			if len(p.Paths) != 1 || p.Paths[0] != filepath.Join(dir, "outbox", p.Key, "0-file.txt") {
				return fmt.Errorf("wrong outbox: %v", p.Paths)
			}
			data, err := os.ReadFile(p.Paths[0])
			if err != nil || string(data) != "uploaded" {
				return fmt.Errorf("wrong copied data %q: %v", data, err)
			}
			result = map[string]string{"messageId": "receipt", "threadId": "T", "status": "working"}
		case "threads.get":
			var p getParams
			if err := json.Unmarshal(f.Params, &p); err != nil {
				return err
			}
			switch p.Thread {
			case "paged":
				result = map[string]any{"messages": []any{}, "hasMore": true, "before": p.Before}
			case "denied":
				pending = f.ID
				if err := out.Encode(map[string]any{"id": "denied", "method": "blobs.importPath", "params": map[string]string{"path": filepath.Join(dir, "private.txt"), "callId": f.ID}}); err != nil {
					return err
				}
				continue
			case "imports":
				pending = f.ID
				for _, id := range []string{f.ID, "second"} {
					if err := out.Encode(map[string]any{"id": id, "method": "blobs.importPath", "params": map[string]string{"path": path, "callId": f.ID}}); err != nil {
						return err
					}
				}
				continue
			default:
				if data, err := os.ReadFile(filepath.Join(dir, "incoming")); err == nil {
					result = json.RawMessage(data)
					break
				}
				result = json.RawMessage(`{"thread":{"id":"T"},"messages":[{"id":"receipt","segments":[{"type":"text","text":"hi"},{"type":"missing_file","name":"gone"}]}]}`)
			}
		case "":
			if f.ID == "denied" {
				result = map[string]any{"messages": []any{}, "rejected": f.Error != nil}
				f.ID = pending
				break
			}
			var b blobsResult
			if err := json.Unmarshal(f.Result, &b); err != nil {
				return err
			}
			imports = append(imports, b)
			if len(imports) < 2 {
				continue
			}
			f.ID = pending
			result = map[string]any{"messages": []any{}, "imports": imports}
		default:
			return io.ErrUnexpectedEOF
		}
		if err := out.Encode(map[string]any{"id": f.ID, "result": result}); err != nil {
			return err
		}
	}
}

type blobsResult struct {
	Name string `json:"name"`
	SHA  string `json:"sha256"`
}
