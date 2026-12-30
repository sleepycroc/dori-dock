package admin_test

import (
	"bytes"
	"encoding/json"
	"errors"
	"net"
	"os"
	"reflect"
	"regexp"
	"testing"
	"time"

	"github.com/santhosh-tekuri/jsonschema/v6"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/admin"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/auth"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/clock"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/pairing"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/registry"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/server"
)

// The only random part of a reply. Go escapes "&" in JSON strings.
var pairingCode = regexp.MustCompile(`(&|\\u0026)c=[A-Z2-7]{32}`)

type sample struct {
	bytes  []byte
	schema *jsonschema.Schema
}

func loadSample(t *testing.T, name string) sample {
	t.Helper()
	raw, err := os.ReadFile("../../../proto/fixtures/" + name + ".json")
	if err != nil {
		t.Fatal(err)
	}
	compiler := jsonschema.NewCompiler()
	compiler.AssertFormat()
	schema, err := compiler.Compile("../../../proto/v1/" + name + ".schema.json")
	if err != nil {
		t.Fatal(err)
	}
	return sample{raw, schema}
}

func decodeReply(t *testing.T, raw []byte) (value any) {
	t.Helper()
	value, err := jsonschema.UnmarshalJSON(bytes.NewReader(pairingCode.ReplaceAll(raw, []byte("&c=CODE"))))
	if err != nil {
		t.Fatal(err)
	}
	return value
}

// serveAdmin runs the admin socket in the working directory and returns each exchange's raw bytes.
func serveAdmin(t *testing.T, host pairing.Host, devices []registry.Device) recordingListener {
	t.Helper()
	// Keep the Unix socket path short on macOS.
	t.Chdir(t.TempDir())
	c := clock.NewFake(time.Date(2026, 12, 25, 9, 0, 0, 987654321, time.UTC))
	db, err := registry.Open(t.Context(), ".", c)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := db.DB().Close(); err != nil {
			t.Error(err)
		}
	})
	for _, d := range devices {
		if _, err := db.DB().ExecContext(t.Context(), "INSERT INTO devices(id,name,platform,public_key,created_at,last_seen_at,retention_kind,retention_seconds) VALUES(?,?,?,?,?,?,?,?)",
			d.ID, d.Name, d.Platform, []byte(d.ID), d.Created.UnixNano(), d.Seen.UnixNano(), d.Retention.Kind, d.Retention.Days*86400); err != nil {
			t.Fatal(err)
		}
	}
	s := server.New(pairing.Service{Clock: c, Registry: db, Host: host}, auth.New(db, auth.Config{Clock: c}), false)
	s.Version = "0.4.0"
	socket, err := admin.Listen(".")
	if err != nil {
		t.Fatal(err)
	}
	l := recordingListener{socket, make(chan *exchange, 1)}
	done := make(chan error, 1)
	go func() { done <- admin.Serve(t.Context(), l, s) }()
	t.Cleanup(func() {
		if err := l.Close(); err != nil {
			t.Error(err)
		}
		if err := <-done; !errors.Is(err, net.ErrClosed) {
			t.Error(err)
		}
	})
	return l
}

func exchangeBytes(t *testing.T, l recordingListener, q admin.Request) (admin.Result, []byte) {
	t.Helper()
	result, err := admin.Call(t.Context(), ".", q)
	if err != nil {
		t.Fatal(err)
	}
	wire := <-l.completed
	return result, wire.response.Bytes()
}

// Other clients decode the same fixtures, so the daemon must send exactly these replies.
func TestAdminResultsMatchFixtures(t *testing.T) {
	samples := map[string]sample{}
	for _, name := range []string{"admin-status", "admin-pair", "admin-devices", "admin-revoke"} {
		samples[name] = loadSample(t, name)
	}
	var devices struct{ Result admin.Result }
	if err := json.Unmarshal(samples["admin-devices"].bytes, &devices); err != nil {
		t.Fatal(err)
	}
	host := pairing.Host{Name: "MacBook Pro", Fingerprint: "c0ffee00112233445566778899aabbccddeeff00112233445566778899aabbcc", Hosts: []string{"100.64.0.1"}, Port: 7414}
	l := serveAdmin(t, host, devices.Result.Devices)
	for _, c := range []struct {
		fixture string
		request admin.Request
	}{
		{"admin-status", admin.Request{Method: "status"}},
		{"admin-pair", admin.Request{Method: "pair"}},
		{"admin-devices", admin.Request{Method: "devices.list"}},
		{"admin-revoke", admin.Request{Method: "devices.revoke", Params: admin.Params{ID: "dev_3f"}}},
	} {
		t.Run(c.fixture, func(t *testing.T) {
			want := samples[c.fixture]
			result, raw := exchangeBytes(t, l, c.request)
			got := decodeReply(t, raw)
			if err := want.schema.Validate(got); err != nil {
				t.Error(err)
			}
			if !reflect.DeepEqual(got, decodeReply(t, want.bytes)) {
				t.Errorf("reply differs from the fixture:\n%s", raw)
			}
			// The Go client must keep every field the daemon sent.
			reencoded, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": 1, "result": result})
			if err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(decodeReply(t, reencoded), got) {
				t.Errorf("client lost fields: %s", reencoded)
			}
		})
	}
}

func TestStatusReportsEmptyValues(t *testing.T) {
	schema := loadSample(t, "admin-status").schema
	l := serveAdmin(t, pairing.Host{Name: "Mac", Fingerprint: "c0ffee00112233445566778899aabbccddeeff00112233445566778899aabbcc", Port: 7414}, nil)
	_, raw := exchangeBytes(t, l, admin.Request{Method: "status"})
	if err := schema.Validate(decodeReply(t, raw)); err != nil {
		t.Error(err)
	}
	var reply struct {
		Result struct{ Addresses, DeviceCount json.RawMessage }
	}
	if err := json.Unmarshal(raw, &reply); err != nil {
		t.Fatal(err)
	}
	if string(reply.Result.Addresses) != "[]" || string(reply.Result.DeviceCount) != "0" {
		t.Errorf("addresses=%s deviceCount=%s", reply.Result.Addresses, reply.Result.DeviceCount)
	}
}
