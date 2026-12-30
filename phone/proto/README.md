# Wire contract (v1)

JSON Schemas (draft 2020-12), with golden samples, for everything the phone, the daemon, its terminal command,
and the push services exchange.

- `v1/<name>.schema.json` describes one body. `v1/common.schema.json` holds the shared types.
- `fixtures/<name>.json` or `fixtures/<name>.<variant>.json` is a sample of schema `<name>`.
  `daemon/proto_test.go` validates every fixture and requires at least one per schema.
- v1 only grows. Clients must ignore fields and event types they do not know.
- Fields that can be empty are sent as `null`, never left out. Only request fields marked optional, and `sealed` in
  pushes, may be omitted.

## Transport

- Base URL: `https://<host>:7414/v1`. TLS 1.3 with a self-signed certificate that the phone pins by fingerprint.
- Every route except `POST /v1/pair` and `POST /v1/session` needs `Authorization: Bearer <session token>`,
  including the WebSocket handshake.
- Timestamps are RFC 3339. Binary values are padded standard base64. Hashes and fingerprints are lowercase hex SHA-256.

| Route | Request | Success |
|---|---|---|
| `POST /v1/pair` | `pair-request` | 200 `pair-response` |
| `POST /v1/session` | `session-request` | 200 `session-response` |
| `GET /v1/devices` | - | 200 `devices-response` |
| `DELETE /v1/devices/{id}` (`self` allowed) | - | 204 |
| `POST /v1/push-token` | `push-token-request` | 204 |
| `GET /v1/push-config` | - | 200 `push-config-response` |
| `POST /v1/chat` | `chat-request` | 200, the method's result |
| `PUT /v1/blobs` | raw bytes, `Content-Type`, URL-encoded `X-Dori-Dock-Filename` | 200 `blob` |
| `GET /v1/blobs/{sha256}` | optional `Range` | 200 or 206, raw bytes |
| `GET /v1/events?since=<seq>` | WebSocket | `event` text frames |

## Errors

Every error body is `{"error":"<code>"}` (`error` schema) and carries no further detail.

| Code | Status | Meaning |
|---|---|---|
| `unauthorized` | 401 | Missing or invalid credentials, or an invalid pairing |
| `revoked` | 401 | The device was disconnected; sent only to a caller that proved who it is (below) |
| `expired` | 401 | The retention period ended; sent only to a caller that proved who it is (below) |
| `bad_request` | 400, 413, 416, 426 | Malformed input; a file over the size limit (413); an invalid or unsatisfiable `Range` on `GET /v1/blobs/{sha256}` (416); a non-WebSocket request to `/v1/events` (426) |
| `not_found` | 404 | Unknown device, thread or file, or a `before` that is not in the thread |
| `app_error` | 502 | The app's adapter failed |
| `app_error` | 500 | Internal daemon fault while storing or reading a file |

`revoked` and `expired` are returned in two cases: to `POST /v1/session` once the request's signature has
verified, and to any other authenticated route for a bearer token that the daemon recognizes and that has not
reached its own expiry. An unknown or expired session token, also one from before a daemon restart, gets
`unauthorized`.

## Session signature

The device signs these exact UTF-8 bytes with its Ed25519 key, with no trailing newline:

```text
"dori-dock-session-v1\n" + deviceId + "\n" + timestamp + "\n" + nonce + "\n" + certFingerprint
```

`timestamp` and `nonce` (base64 of 16 random bytes) are the strings sent in the request.
`certFingerprint` is the SHA-256 of the Mac's TLS certificate DER. It is not sent; the Mac uses its own.
`fixtures/session-signature.json` is a fixed test vector. Its key is public: never use it for a real device.

## Events

The envelope is `{seq, type, profile, payload}`.

| Type | `profile` | `payload` | Meaning |
|---|---|---|---|
| `thread.changed` | set | `{thread}` | A thread changed |
| `thread.done` | set | `{thread}` | A thread's work finished |
| `devices.changed` | `null` | `{}` | Fetch `/v1/devices` again |
| `revoked` | `null` | `{}` | This device was disconnected; close code 4401 follows |
| `resync` | `null` | `{}` | `since` is older than the retained log; fetch everything again |

`seq` increases with every logged event, and a client reconnects with `since` set to the last one it handled.
`revoked` and `resync` are not logged: they carry the newest logged `seq`, or 0 for an empty log.

## chat@1

| Method | Params | Result |
|---|---|---|
| `profiles.list` | `chat-profiles-list-params` | `chat-profiles-list-result` |
| `views.list` | `chat-views-list-params` | `chat-views-list-result` |
| `threads.list` | `chat-threads-list-params` | `chat-threads-list-result` |
| `threads.get` | `chat-threads-get-params` | `chat-threads-get-result` |
| `threads.send` | `chat-threads-send-params` | `chat-threads-send-result` |
| `threads.markSeen` | `chat-threads-mark-seen-params` | `chat-threads-mark-seen-result` |

- `selected` marks the one selected on the Mac.
- Thread `status` is `working`, `waiting` or `done`. `title` is `null` until Dori names the thread.
- `views.list` returns the profile's ordered sidebar views. Render groups and `threadIds` in order,
  including repeat membership across groups. A null group title uses the view name.
- Thread rows may also carry `placement`, `source`, `labels`, `customStatus`, `customStatusLabel`,
  `customStatusColor`, `slackSenderName`, `slackChannelName`, `slackOwnerMention`, `slackLinked`
  and `openTodoCount`. Slack names are display strings. Older receivers may omit these fields.
- Message `role` is `owner`, `requester`, `dori`, `lane` or `system`.
- A message's content is its `segments`: `text`, `file` (a blob) or `missing_file` (a file that no longer exists).
- `evidence` entries are `url`, `file` (a blob) or `text`.
- Mac file paths never appear: files are blobs, and a missing file keeps only its name.
- `threads.get` returns the latest messages, oldest first: `limit` of them, 200 by default. When `hasMore` is true,
  the same call with the returned `before` gives the page just before them. `before` is `null` at the start of the
  thread.
- `threads.send` needs non-blank `text` or at least one attachment (the SHA-256 of an uploaded blob).
  Omitting `thread` starts a new one. Repeating an `idempotencyKey` never sends twice.
- `attachmentNames` gives each attachment its name in that message, in the order of `attachments`.
  Without it, a file keeps the name it was first stored under.
- File names, also in `X-Dori-Dock-Filename`, must not contain `/`, `\` or control characters.

## Push notifications

- iOS receives `push-apns-payload`. `mutable-content` makes iOS run the app's notification service extension first.
- For Android, the daemon posts `push-fcm-request` to FCM HTTP v1 (`messages:send`). It is a data-only message
  with priority `HIGH` and no `notification` block. The app receives `push-fcm-data` and shows the notification itself.
- The only clear text for a phone with a push key is the title `Dori finished a task`. Which thread it is about is
  `push-content`, encrypted in `sealed`.
- `pairing` is a random 128-bit value the daemon creates for each device when it pairs. The phone receives it in
  `pair-response`, and every push to that device repeats it (`doriDock.pairing` on iOS, `pairing` in the FCM data).
- `pushKey` in `pair-request` is a 32-byte key the phone creates for that pairing.
- `sealed` is the base64 of a random 12-byte nonce, the AES-256-GCM ciphertext of the `push-content` JSON and the
  16-byte tag. The additional authenticated data is the UTF-8 text of `pairing`.
  `fixtures/push-sealed.json` is a fixed test vector. Its key is public: never use it for a real device.
- A phone that paired without `pushKey` gets no `sealed` field and shows the title alone. Its FCM data also carries
  `profile`, `thread` and `seq` in clear with an empty `body`: Android clients from before push keys show nothing
  without `profile` and `thread`, and silently replace an earlier alert without `seq`. The thread title is never sent.
  Current clients ignore those fields, so tapping the alert opens the app, not a thread.
- A phone that has a key does not accept a push without `sealed`. An app updated from a version that did not store
  `pairing` accepts no push until it pairs again, and its settings say so.
- The app does not show a push whose `pairing` is missing or different, or that it cannot decrypt, and ignores a tap
  on one. A tap opens the thread named in the decrypted content.
  While the iOS app is not in the foreground, its extension replaces such a push with a silent notice.
  Removing it completely needs an entitlement that Apple grants on request.

## Internal file imports

- `blobs.importPath` links to the active `threads.get` via `callId`; an independent watch supplies
  `profile` and `thread` instead. The daemon checks the requested thread through the local CLI.
  A file segment that dori-dock reports as its own copy of an attachment (`managed`) is allowed. Only Dori
  and lane messages can authorize other file segments or evidence, and relative evidence only inside the
  profile's working folder. Owner text is not authorization, including when a reply repeats an owner-only file
  reference in the same thread. Paths stay on this channel.

## Admin socket

Local clients use the Unix socket `<home>/admin.sock` (mode 0600)
with JSON-RPC 2.0: one `admin-rpc-request` and one `admin-rpc-response` per connection.

| Method | Params | Result |
|---|---|---|
| `pair` | `{dev?}`; `dev` adds the loopback and emulator hosts | `{link, expiresAt}` |
| `devices.list` | `{}` | `{devices}`, an empty array when none; `current` is always false |
| `devices.revoke` | `{id}`, a device id or unique prefix | `{status}` |
| `status` | `{}` | `{status, version, fingerprint, addresses, port, deviceCount}` |

`status` is text for the terminal. `addresses` holds the hosts used in pairing links, and is empty when the daemon listens only on
loopback. `deviceCount` counts the devices that `devices.list` returns. `expiresAt` is in whole seconds.

`admin-status`, `admin-pair`, `admin-devices` and `admin-revoke` require every field of that method's reply.
`admin-rpc-response` also accepts replies from daemons that sent only `status` or `link`. Failures return `error: {code, message}`:
code -32600 with a `null` id for an invalid request, and -32000 when the method fails.

## Development-only routes

Available only when the daemon runs with `DORI_DOCK_PHONE_DEV=1`; otherwise they return 404.

| Route | Request | Success |
|---|---|---|
| `POST /v1/dev/push-token` | `push-token-request`: `{provider: "apns"\|"fcm", token}` | 204 |

It needs the same `Authorization` header as other routes and registers a synthetic push token for the calling device.
