package adapter

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"path/filepath"
	"regexp"
	"strings"

	"github.com/sleepycroc/dori-dock/phone/daemon/internal/chat"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/dock"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/history"
	"github.com/sleepycroc/dori-dock/phone/daemon/internal/stdio"
)

var uuid = regexp.MustCompile(`^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$`)

type viewsParams struct {
	Profile string `json:"profile"`
}

type listParams struct {
	Profile string `json:"profile"`
	Query   string `json:"query"`
	Status  string `json:"status"`
}

type getParams struct {
	Profile string  `json:"profile"`
	Thread  string  `json:"thread"`
	Limit   *int    `json:"limit"`
	Before  *string `json:"before"`
}

type sendParams struct {
	Profile         string    `json:"profile"`
	Thread          *string   `json:"thread"`
	Text            string    `json:"text"`
	Source          string    `json:"source"`
	AttachmentPaths *[]string `json:"attachmentPaths"`
	IdempotencyKey  string    `json:"idempotencyKey"`
}

type markSeenParams struct {
	Profile string `json:"profile"`
	Thread  string `json:"thread"`
}

type profilesResult struct {
	Profiles []chat.Profile `json:"profiles"`
}

type threadsResult struct {
	Threads []chat.Thread `json:"threads"`
}

type historyResult struct {
	Thread   chat.Thread    `json:"thread"`
	Messages []chat.Message `json:"messages"`
	HasMore  bool           `json:"hasMore"`
	Before   *string        `json:"before"`
}

type sentResult struct {
	ThreadID  string `json:"threadId"`
	MessageID string `json:"messageId"`
	Status    string `json:"status"`
}

func (a *adapter) handle(ctx context.Context, method string, params json.RawMessage) (any, error) {
	result, err := a.dispatch(ctx, method, params)
	var reported *dock.Error
	if errors.As(err, &reported) {
		return nil, &stdio.Error{Code: wireCode(reported.Code), Message: err.Error()}
	}
	if err != nil {
		return nil, err
	}
	return chat.Public(result)
}

func wireCode(code dock.ErrorCode) stdio.Code {
	switch code {
	case dock.CodeUsage:
		return stdio.BadRequest
	case dock.CodeNotFound:
		return stdio.NotFound
	case dock.CodeDelivery, dock.CodeInternal:
		return stdio.AppError
	default:
		return stdio.AppError
	}
}

func (a *adapter) dispatch(ctx context.Context, method string, params json.RawMessage) (any, error) {
	switch method {
	case "profiles.list":
		return a.listProfiles(ctx)
	case "views.list":
		return withParams(ctx, params, a.listViews)
	case "threads.list":
		return withParams(ctx, params, a.listThreads)
	case "threads.get":
		return withParams(ctx, params, a.getThread)
	case "threads.send":
		return withParams(ctx, params, a.send)
	case "threads.markSeen":
		return withParams(ctx, params, a.markSeen)
	default:
		return nil, badRequest("unknown method " + method)
	}
}

func withParams[P any](ctx context.Context, raw json.RawMessage, call func(context.Context, P) (any, error)) (any, error) {
	var params P
	if err := json.Unmarshal(raw, &params); err != nil {
		return nil, badRequest("invalid params: " + err.Error())
	}
	return call(ctx, params)
}

func badRequest(message string) error {
	return &stdio.Error{Code: stdio.BadRequest, Message: message}
}

func (a *adapter) listProfiles(ctx context.Context) (any, error) {
	profiles, err := a.client.Profiles(ctx)
	if err != nil {
		return nil, err
	}
	result := make([]chat.Profile, 0, len(profiles))
	for _, profile := range profiles {
		result = append(result, chat.Profile(profile))
	}
	return profilesResult{result}, nil
}

func (a *adapter) listViews(ctx context.Context, params viewsParams) (any, error) {
	if params.Profile == "" {
		return nil, badRequest("profile is required")
	}
	views, err := a.client.Views(ctx, params.Profile)
	if err != nil {
		return nil, err
	}
	return chat.ViewsResult{Views: views}, nil
}

func (a *adapter) listThreads(ctx context.Context, params listParams) (any, error) {
	if params.Profile == "" {
		return nil, badRequest("profile is required")
	}
	a.watches.noticed(params.Profile)
	threads, err := a.client.Threads(ctx, params.Profile, params.Query, params.Status)
	if err != nil {
		return nil, err
	}
	out := make([]chat.Thread, 0, len(threads))
	for _, thread := range threads {
		out = append(out, chat.Thread(thread))
	}
	return threadsResult{out}, nil
}

func (a *adapter) getThread(ctx context.Context, params getParams) (any, error) {
	if params.Profile == "" || params.Thread == "" {
		return nil, badRequest("profile and thread are required")
	}
	page := dock.Page{Limit: params.Limit}
	if params.Before != nil {
		before, err := a.cursor(ctx, params.Profile, params.Thread, *params.Before)
		if err != nil {
			return nil, err
		}
		page.Before = before
	}
	read, err := a.client.Messages(ctx, params.Profile, params.Thread, page)
	if err != nil {
		return nil, err
	}
	messages, err := a.mapper.Messages(ctx, params.Profile, read)
	if err != nil {
		return nil, err
	}
	return historyResult{chat.Thread(read.Thread), messages, read.HasMore, read.NextBefore}, nil
}

// cursor returns dori-dock's ID of the message that a phone names in before.
func (a *adapter) cursor(ctx context.Context, profile, thread, before string) (string, error) {
	switch {
	case before == "":
		return "", badRequest("before must not be empty")
	case !history.IsReplaced(before):
		return before, nil
	}
	all := math.MaxInt
	read, err := a.client.Messages(ctx, profile, thread, dock.Page{Limit: &all})
	if err != nil {
		return "", err
	}
	ids := make([]string, len(read.Messages))
	for i, message := range read.Messages {
		ids[i] = message.ID
	}
	id := history.OriginalID(before, ids)
	if id == "" {
		return "", &stdio.Error{Code: stdio.NotFound, Message: "no message " + before}
	}
	return id, nil
}

func (a *adapter) send(ctx context.Context, params sendParams) (any, error) {
	key := strings.ToLower(params.IdempotencyKey)
	switch {
	case params.Profile == "":
		return nil, badRequest("profile is required")
	case params.Thread != nil && *params.Thread == "":
		return nil, badRequest("thread must not be empty")
	case !uuid.MatchString(key):
		return nil, badRequest("idempotencyKey must be a UUID")
	// Without this check, a daemon that forwards `attachments` unchanged would lose the files silently.
	case params.AttachmentPaths == nil:
		return nil, badRequest("attachmentPaths is required")
	}
	for _, path := range *params.AttachmentPaths {
		if !filepath.IsAbs(path) {
			return nil, badRequest("attachmentPaths must be absolute")
		}
	}
	sent, err := a.client.Send(ctx, params.Profile, dock.Outgoing{
		Thread: params.Thread, Text: params.Text, Source: params.Source,
		Files: *params.AttachmentPaths, MessageID: key,
	})
	if err != nil {
		return nil, err
	}
	return sentResult(sent), nil
}

func (a *adapter) markSeen(ctx context.Context, params markSeenParams) (any, error) {
	if params.Profile == "" || params.Thread == "" {
		return nil, badRequest("profile and thread are required")
	}
	return struct{}{}, a.client.MarkSeen(ctx, params.Profile, params.Thread)
}
