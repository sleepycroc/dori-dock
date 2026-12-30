package pairing

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base32"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/url"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/clock"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/registry"
)

type Host struct {
	Name, Fingerprint string
	Hosts             []string
	Port              int
}
type Service struct {
	Host     Host
	Registry *registry.Registry
	Clock    clock.Clock
}

// Invite is a one-time pairing link and the time it stops working.
type Invite struct {
	Link      string
	ExpiresAt time.Time
}

func (s Service) Link(ctx context.Context, dev bool) (string, error) {
	invite, err := s.Invite(ctx, dev)
	return invite.Link, err
}

func (s Service) Invite(ctx context.Context, dev bool) (Invite, error) {
	hosts := s.Host.Hosts
	if dev {
		hosts = append(hosts, "127.0.0.1", "10.0.2.2")
	}
	if len(hosts) == 0 {
		return Invite{}, fmt.Errorf("loopback requires pair --dev")
	}
	var raw [20]byte
	rand.Read(raw[:])
	code := base32.StdEncoding.EncodeToString(raw[:])
	hash := sha256.Sum256([]byte(code))
	expires := s.Clock.Now().Add(5 * time.Minute)
	_, err := s.Registry.DB().ExecContext(ctx, "INSERT INTO pairing_codes(code_hash,expires_at) VALUES(?,?)", hash[:], expires.UnixNano())
	if err != nil {
		return Invite{}, err
	}
	link := fmt.Sprintf("dori-dock://pair?v=1&h=%s&p=%d&fp=%s&c=%s&n=%s", strings.Join(hosts, ","), s.Host.Port, s.Host.Fingerprint, code, url.QueryEscape(s.Host.Name))
	return Invite{link, expires}, nil
}

type Request struct {
	Code      string `json:"code"`
	PublicKey string `json:"publicKey"`
	Name      string `json:"name"`
	Platform  string `json:"platform"`
	PushKey   string `json:"pushKey,omitempty"`
	Retention struct {
		Kind string          `json:"kind"`
		Days json.RawMessage `json:"days,omitempty"`
	} `json:"retention"`
}
type Response struct {
	ID      registry.DeviceID `json:"deviceId"`
	MacName string            `json:"macName"`
	Pairing string            `json:"pairing"`
}

func (s Service) Pair(ctx context.Context, p Request) (Response, error) {
	bad := fmt.Errorf("invalid enrollment")
	key, err := base64.StdEncoding.Strict().DecodeString(p.PublicKey)
	if err != nil || len(key) != 32 || len(p.PublicKey) != 44 || p.Name == "" || utf8.RuneCountInString(p.Name) > 100 {
		return Response{}, bad
	}
	if _, err := base32.StdEncoding.DecodeString(p.Code); err != nil || len(p.Code) != 32 {
		return Response{}, bad
	}
	switch p.Platform {
	case "ios", "android", "other":
	default:
		return Response{}, bad
	}
	var pushKey []byte
	if p.PushKey != "" {
		pushKey, err = base64.StdEncoding.Strict().DecodeString(p.PushKey)
		if err != nil || len(pushKey) != 32 {
			return Response{}, bad
		}
	}
	r := registry.Retention{Kind: p.Retention.Kind}
	switch r.Kind {
	case "idle":
		if json.Unmarshal(p.Retention.Days, &r.Days) != nil || (r.Days != 7 && r.Days != 30 && r.Days != 90) {
			return Response{}, bad
		}
	case "forever":
		if p.Retention.Days != nil {
			return Response{}, bad
		}
	default:
		return Response{}, bad
	}
	device, err := s.Registry.Redeem(ctx, registry.Enrollment{Key: key, Name: p.Name, Platform: p.Platform, Retention: r, Hash: sha256.Sum256([]byte(p.Code)), PushKey: pushKey})
	return Response{device.ID, s.Host.Name, device.Pairing}, err
}
