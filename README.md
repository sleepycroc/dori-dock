# dori-dock

A macOS app for talking to the Dori installed on your own Mac, by voice or text.
A small floating panel stays on screen for quick requests, and a main window keeps every thread and its history.

> dori-dock is an unofficial, independent macOS client for Dori. It is not affiliated with or endorsed by Sisyphus Labs. "Dori" is a trademark of its respective owner.

dori-dock is a dedicated Dori client that contains no Dori code. You install Dori yourself through its official install path. dori-dock never modifies Dori's code or official steps, and the only change it makes to Dori's config is the two hooks you choose to install. It talks to Dori only through files and the `dori-dock` command. Its guidance to the lead only adds to the official dori-mode rules and never contradicts them.

## How it works

- **Sending.** Each profile chooses one of two deliveries:
  - **Inbound file the lead watches** (default): dori-dock appends one `INBOUND` line to `~/.dori-dock/<id>/inbound.log`, and the lead watches it by running `dori-dock inbound --dori <id>` as a monitor filtered on `^INBOUND`, which also prints messages written while the monitor was not running. Works with any agent harness that can monitor a command.
  - **omo thread send**: when the lead runs on omo, dori-dock delivers the same `INBOUND` line straight into the lead's omo session with `omo thread send` (`--all-scope`). The lead needs no file monitor. dori-dock runs `~/.local/bin/omo` when it is there, and otherwise the first `omo` on `PATH`. A profile can also pass extra environment variables to `omo` when the lead runs on another omo account. If omo rejects a message (for example an unknown thread), nothing is stored as sent and dori-dock shows omo's reason (`omo thread send failed: <reason>`).
- **Receiving.** Dori uses `dori-dock reply` to answer, `reply --title` to name a thread while answering, `rename` to change its name later and `done` to mark it done. Its lane hooks (`hooks.threadReply`, `hooks.threadDone`) point at the same command, so lane progress lands in the right thread.
- **History.** Each `INBOUND` line carries only the newest message. After a restart or a compaction, the lead runs `dori-dock history` to read the earlier messages of a thread before it answers.
- **Status.** dori-dock reads Dori's lane registry and reports under its state directory, read-only, and shows each thread as working, waiting or done.
- **Storage.** Threads and messages live in one SQLite file per Dori under `~/.dori-dock`. Set `DORI_DOCK_HOME` to keep them somewhere else.
- **Working method.** The lead instructions also give each lead a working method that adds to the official dori-mode rules: answer every owner message within a minute, and run `dori boot` and re-read the dori-mode skill after a restart or compaction. Longer lookups go to a background helper in the lead session (or run after a one-line acknowledgement when the harness has none) instead of a lane, while lanes, merges and settings stay with the lead.

Each thread is `dock:<threadId>` on the Dori side. A follow-up goes to the same thread, and a follow-up to a thread whose lane was closed asks the lead to reopen that lane's recorded session.

Optional tags follow the closing quote of the JSON message on each `INBOUND` line, in order: `reopen=<laneKey>`, `skill=<wis|wym>`, then `title=missing`. The message text itself is unchanged. Every message on a new or still unnamed thread carries `title=missing` until the lead names it with `reply --title` or `rename`.

When an owner message starts or ends with `wis` or `wym` as a standalone word (case-insensitive and ignoring the punctuation around it; `wisdom` does not count, and neither does a word in the middle), dori-dock adds `skill=wis` or `skill=wym`. If the first and last words are different skill words, the last one wins. The lead's instructions (`dori-dock instructions`) tell it to hand such a request to a lane for that thread that loads the named skill, instead of answering it itself. The lead still names the thread.

## Requirements

Third-party libraries are allowed in this repository; pick what solves the problem properly.

- macOS 14 or later
- Xcode 16 or later (Swift 6), to build from source
- Go 1.27 or later to build the bundled phone receiver
- Dori in Dori mode, installed through its official install script, with a lead session running on herdr or hc
- `omo` at `~/.local/bin/omo` (checked first) or on `PATH`, only if you use `omo thread send` delivery

## Install

```sh
git clone https://github.com/sleepycroc/dori-dock.git
cd dori-dock
scripts/build-app.sh                 # prints the path of build/dori-dock.app
cp -R build/dori-dock.app /Applications/
```

The script builds the app, puts `dori-dock` and `dori-dock-phone` in `Contents/Resources/bin`, and signs the binaries and app ad hoc for your Mac.

To use the command from a terminal, link it onto your PATH (optional; the hooks use its full path either way):

```sh
mkdir -p ~/.local/bin
ln -s /Applications/dori-dock.app/Contents/Resources/bin/dori-dock ~/.local/bin/dori-dock
```

The first time you dictate, macOS asks for microphone access. Only system dictation also needs speech recognition access.

## Register a Dori

Open **Settings** (Command-Comma), click **Add profile…**, and add one profile per Dori:

| Field | Meaning |
|---|---|
| Profile ID | A short lowercase slug such as `work` or `personal`. It names the data folder and routes the hooks. |
| Name | What the switcher and the panel show. |
| Working folder | The folder this Dori works in. |
| Config file | That Dori's `config.json` (what `DORI_CONFIG` points at). Leave empty for `~/.dori/config.json`. |
| State directory override | Only if that Dori runs with `DORI_STATE_DIR`. Otherwise its config's `stateDir` is used, else `~/.dori/state`. |
| Runtime | `herdr` or `hc`, where its lead session runs. |
| Lead session ID | The lead's herdr pane or hc terminal id, shown in the lead instructions. |
| Delivery | **Inbound file the lead watches** (default, works with any agent harness that can monitor a command) or **omo thread send**. With omo, messages reach Dori immediately, steering the running turn or starting a new one when idle. |
| omo thread | Shown for **omo thread send**. The lead's thread value from `omo thread list`; click **Choose…** to pick from omo's threads. |
| omo environment | Shown for **omo thread send** (optional). Space-separated `KEY=value` pairs (for example `OMO_GPT_ACCOUNT=personal`) passed to `omo` when sending and when **Choose…** lists threads, for a lead running under a different omo account; leave empty to pass no extra variables. |

The Profile ID uses 1 to 40 lowercase letters, digits or hyphens and cannot start with a hyphen. Paths must be absolute (`~` is allowed). Two profiles cannot share a config file or a state directory, because one config holds one set of hooks.

Then, for each profile:

1. **Install hooks.** Click **Install hooks**. dori-dock sets `hooks.threadReply` and `hooks.threadDone` in that Dori's config and keeps every other key. If the config already had those two hooks (for example pointing at a messenger), they are replaced; when the config changes, a backup of the previous file is written next to it first. From a terminal: `dori-dock hooks --dori <id> --write` (without `--write` it only prints the hooks).
2. **Give the lead its instructions.** Click **Copy lead instructions** and paste the text into that Dori's lead session. For inbound-file delivery, it tells the lead to arm a monitor on `dori-dock inbound --dori <id>` filtered on `^INBOUND`. For **omo thread send**, it omits the monitor because messages arrive directly in the session. In both cases, it tells the lead to name untitled threads with `dori-dock reply --title`, reply and mark threads done with `dori-dock`, launch lanes with `--thread dock:<threadId>`, reopen closed lanes, and follow the working method. From a terminal: `dori-dock instructions --dori <id>`.

### Several Doris

Give each Dori its own config and state directory, and start each one with its own `DORI_CONFIG`. For example, a work Dori and a personal Dori:

```text
work       config ~/.dori-work/config.json      ("stateDir": "~/.dori-work/state")      folder ~/work
personal   config ~/.dori/config.json           ("stateDir": "~/.dori/state")           folder ~/personal
```

Register both in Settings, install hooks for each, and paste each profile's instructions into its own lead. Switch between them at the top of the main window.

## Phone

Install and connect Tailscale on both devices, then open the installed app once. At the default
dock root, the app installs a per-user LaunchAgent that runs `dori-dock-phone` from the app bundle.
The receiver **keeps running when you quit the app**. For updates, replace the bundle and reopen it.
The running receiver checks both bundled binaries every ten seconds and exits on replacement so
launchd can start the new version. Moving the bundle and reopening it updates the agent paths.

```sh
dori-dock phone status
dori-dock phone pair                 # scan the QR before the printed expiry; keep the link private
dori-dock phone pair --dev           # include development loopback addresses
dori-dock phone devices
dori-dock phone revoke dev_3f        # full ID or unique prefix
dori-dock phone uninstall            # stop and stay off, keeping data
dori-dock phone install              # turn back on using the bundled CLI
```

Logs live in `~/.dori-dock/_phone/logs/`. Uninstall writes `~/.dori-dock/_phone/disabled`
so launching the app will not reinstall the agent. Explicit installation clears the marker.
`phone uninstall --purge` deletes all phone data, **including pairings and exchanged files**,
except the marker. Install and uninstall refuse a non-default `DORI_DOCK_HOME`.

The iOS and Android companion connects to a paired Mac over Tailscale. The Go daemon (`phone/daemon`)
uses the local `dori-dock` CLI for profiles, conversations and shared files. It requires `--home` (a private
phone data directory) and `--dock-bin` (the CLI path). The Flutter client is in `phone/app`.
The daemon tests also validate the [wire schemas and fixtures](phone/proto/README.md) in `phone/proto`.

```sh
lockf -k /tmp/dori-dock-build.lock swift build --product dori-dock
phone/build.sh                       # daemon, devclient and fakepush in build/
export DORI_DOCK_BIN="$PWD/.build/debug/dori-dock"
(cd phone/daemon && go vet ./... && go test ./...)
(cd phone/app && flutter analyze && flutter test)
(cd phone/app && JAVA_HOME=/opt/homebrew/opt/openjdk@17 flutter build apk --debug)
(cd phone/app && flutter build ios --simulator --debug --no-codesign)
phone/qa/test-guards.sh
```

For loopback QA, start in a fresh shell without home overrides. The [QA scripts](phone/qa/README.md)
create scratch homes with two test profiles and route notifications to a local fakepush server.

```sh
source phone/qa/env.sh
phone/qa/up.sh -- --dev-loopback-only
client="$RUN_TMP/bin/dori-dock-phone-devclient"
"$client" pair --dev
"$client" session
"$client" devices
"$client" profiles-list
"$client" threads-list --profile qa
phone/qa/down.sh --purge
```

See [owner steps](phone/docs/owner-steps.md) for device installation and push configuration, and
[security](phone/docs/security.md) for pairing, revocation and file access.

## Slack

Attach a separate Slack app to each profile. Mentions in invited channels and direct messages to the bot
create linked dock threads. With the owner linked, untagged channel replies reuse that conversation after
the app answers, unless the owner has replied at any point or the thread was idle for more than three days.
An owner-authored thread root does not count as a reply.
These follow-ups default to notify only. A requester arrives as
`slack`, never `owner`, over the same inbound file or omo delivery. The bridge does not run work. Dori can
answer in the linked thread and pass a request to the owner as a to-do. Only the owner in dori-dock can
authorize work. Refresh the lead's instructions after attaching Slack.

1. Attach Slack to a profile in Settings and choose the app name, owner name and sharing rules.
2. Run `dori-dock slack manifest --dori ID` and create a Slack app from that JSON in the intended workspace.
   The manifest keeps the app name as typed and derives an ASCII username for the bot (고도리 becomes `godori`,
   or `dori-bot` if nothing usable remains). Slack reserved names get a `-bot` suffix.
   You can rename the bot later in the Slack app settings.
   Socket Mode is enabled. Generate an **app-level token** with `connections:write` separately in Basic Information.
3. Have the workspace administrator install the app. Store its bot token and the app-level token in Settings
   or pipe each from a secret manager into `dori-dock slack token --dori ID --kind bot` or `--kind app`.
   Never put a token in an argument. A user token with `chat:write` is optional, only for sending as the
   owner with explicit permission. Reinstall after changing OAuth scopes.
4. Run `dori-dock slack status --dori ID` to verify the workspace and bind its IDs. Invite the app to the
   channels it should see. Leave dori-dock running or run `slack listen` headlessly instead.

Each profile stores tokens separately in `~/.dori-dock/<id>/slack/credentials.json` (directory `0700`,
file `0600`, under `DORI_DOCK_HOME` if set), never in `settings.json`. The file lets the headless command
read credentials without a Keychain prompt after each ad hoc rebuild. It is not encrypted: protect the
account and its backups. Remove stored tokens before reusing a profile ID.

```text
dori-dock slack manifest --dori ID
dori-dock slack token --dori ID --kind bot|app|user [--remove]
dori-dock slack status --dori ID
dori-dock slack policy --dori ID [--thread REF]
dori-dock slack mention --dori ID [--thread REF] [options]
dori-dock slack listen --dori ID
dori-dock slack read --dori ID --channel <#name|ID> [--thread TS] [--limit N]
dori-dock slack reply --dori ID --thread REF --text T [--todo T] [--as-owner]
dori-dock slack todo-done --dori ID --thread REF --todo TODO_ID
```

Quote channel names such as `'#dev'` in the shell. `read` returns allowed messages oldest first.
`reply` accepts a dock reference, not a Slack destination. It posts as the app by default.
`policy` describes audience, sharing, work requests, reading, owner identity and offline catch-up.
By default, guests are excluded, work requests become to-dos, and conversation text, customer data and
secrets stay private. Catch-up checks channel history since the last cursor; it does not import history
before the first connection. For local mock testing only, set `DORI_DOCK_SLACK_API` to a loopback API
base URL and use a separate `DORI_DOCK_HOME` with fake credentials.

### Owner mentions

Off by default. Link your own member ID in Settings, enable owner mentions, then apply the updated
manifest to the existing Slack app and have the administrator reinstall it. This adds `usergroups:read`.
The manifest always subscribes to `message.channels` and `message.groups` for thread follow-ups.
Linking identifies you; it never grants permission to send as you.
Messages you write in Slack, including bot DMs, are not requests while your account is linked.

Run `slack policy --dori ID --thread REF` before every answer to see the latest request's route and
effective channel policy. By default Dori notifies you in the dock thread and waits for permission.
Allowed work requests get an acknowledgement and a to-do, not execution. Replies to owner mentions
always use the app identity.

`slack mention --dori ID` prints settings. Changes require an existing non-Slack dock thread:

```sh
dori-dock slack mention --dori ID --thread REF --channels '#dev,G123' --channel-reply '#dev=notify'
dori-dock slack mention --dori ID --thread REF --groups 'here,channel,@devs' --reply answer
```

`--enabled`, `--channels` and `--groups` apply immediately. Behavior flags print a pending mode draft
(exit 64), even when combined with receive settings. Review it and, after a new owner approval, run
`dori-dock slack mode --dori ID confirm --thread REF --draft DRAFT_ID` before proposing another change.
Use `--channels all`, `--groups none` or `--channel-reply '#dev=default'` to reset selections.
See `dori-dock --help` for lookup, handoff, approval, reply and custom rule options. The command
cannot link or unlink an account.

### Slack modes

Each profile has its own documents describing when a mode applies and what Dori should do. Existing owner
mention behavior moves to **Owner mention default**; `slack mention` still edits it. Disable it rather than
removing it. Modes never expand the receive scope, authorize work, or override safety. Slack app setup and
permissions are up to you (or an agent using a browser or computer on your behalf); dori-dock grants none.

Ask Dori in any non-Slack dock thread. Review the draft and confirm it in that same conversation:

```sh
dori-dock slack mode --dori work templates
dori-dock slack mode --dori work draft --thread REF --from-template notify-only --channels C123
dori-dock slack mode --dori work confirm --thread REF --draft DRAFT_ID
dori-dock slack mode --dori work list
dori-dock slack mode --dori work disable MODE_ID --thread REF
# After the owner confirms the proposed change in REF:
dori-dock slack mode --dori work confirm --thread REF --draft DISABLE_DRAFT_ID
dori-dock slack mode --dori work export MODE_ID --out mode.json
dori-dock slack mode --dori personal import --thread OTHER_REF --file mode.json
dori-dock slack mode --dori personal enable NEW_ID --thread OTHER_REF
# After the owner confirms in OTHER_REF:
dori-dock slack mode --dori personal confirm --thread OTHER_REF --draft ENABLE_DRAFT_ID
```

Use `--mode-id` to edit an existing mode. `enable`, `disable` and `remove` print a pending draft on stdout
and exit 64 without applying it. Show the owner the proposed change. Only after explicit approval in the
same thread, run `confirm` with the draft's `id`. An earlier message does not count. Each new proposal
replaces the pending draft in that thread. Imports start disabled; request and confirm activation in the
importing thread. Changes the owner makes directly in Settings do not require a CLI confirmation.
`slack policy --dori ID --thread REF` shows matching modes and conflicts. Dori follows the more cautious
value and tells you in the dock thread. Refresh the lead instructions for each profile after upgrading.

## Use

- **Floating panel.** A small pill shows the current Dori, its latest answer, how many jobs are running, and a green mark when one finished. It stays above other windows and does not activate dori-dock.
- **Chat from the panel.** Click the pill to open a compact chat on the latest thread. Type and press Return or Command-Return to send, or use the microphone. The list button shows your history with search and, with several Doris, a switcher; the pencil starts a new thread; the window button opens the thread in the main window; Esc or the arrow collapses the panel.
- **Talk.** Press Option-Space for a hands-free conversation, or turn off automatic sending to review each dictation first. Starting from the pill creates a new thread; starting from an open panel chat continues that thread. Say "details" to open the thread in the main window.
- **Main window.** Switch Dori from the menu at the top of the sidebar, search threads, and pick one from **In progress** or **Done**. The conversation shows your messages, Dori's replies, lane reports and evidence links. Type or dictate at the bottom and press Return to send; dictated text waits in the field so you can check or edit it first. Command-N starts a new thread.
- **Message shortcuts.** In either chat, Return and Command-Return send the message. Shift-Return adds a line. With Korean input, Return, Shift-Return and Command-Return finish the current syllable first, so you only press once. With other input methods, Return and Shift-Return confirm an active composition without sending or adding a line. Keypad Enter works like Return.
- **Files.** In either chat, use the paperclip, drop files onto the composer, or paste files or an image. Each file inserts a token such as `[image1]`, `[video1]` or `[file1]` at the cursor, replacing any selection. Delete a token like a single character to remove the attachment. On send, dori-dock copies the files to `~/.dori-dock/<id>/attachments` and replaces each token in place with its copy’s full path. In the message field and in chat, hover over an image or video token to preview it, click the preview to enlarge it, or click any token to open the file in its default app. Videos never autoplay.
- **Speech language.** The default is Korean (`ko-KR`). Change **Speech locale** under **Settings > Preferences** and click **Save locale**. Server recognition receives the language code; server output uses the configured model and voice.

## Voice conversation

With **Settings > Voice > Send automatically when I stop talking** on, press Option-Space and speak. After a short pause, you have 1.5 seconds to undo before the panel sends your words. It shows **Thinking** while Dori works, reads the reply aloud if **Read replies aloud** is on, then listens again on the same thread.

Press Option-Space to interrupt speech or add a follow-up. To end the conversation, press Esc, click **End**, say "stop" or "그만", or stay silent when the panel listens.

With automatic sending off, Option-Space starts dictation. Pause or press Option-Space again to finish, then review the text. **Send** submits it and **Cancel** discards it.

## Speech engines

**Speech recognition** and **Speech output** both default to **System**. In **Settings > Voice**, choose **Server** independently for either one. Use any local or hosted server that implements the corresponding endpoint:

- `POST <base>/audio/transcriptions` accepts a multipart WAV recording and returns JSON with a `text` field. Unlike system dictation, server dictation shows the transcript only after recording ends.
- `POST <base>/audio/speech` accepts JSON with one sentence at a time and returns WAV audio.

Enter the **Base URL** (for example, `http://127.0.0.1:8000/v1`, without the endpoint), **Model**, and optionally **Voice** for output. Use HTTPS for hosted servers. Use plain HTTP only for local addresses such as `localhost`, `127.0.0.1` or a `.local` host. If needed, enter an **API key** and click **Save**. Keys are stored separately in the Keychain, not in the settings file.

## Command reference

```text
dori-dock reply --dori ID --thread REF --text T [--title T] [--key K]
dori-dock done --dori ID --thread REF [--text T] [--key K]
dori-dock rename --dori ID --thread REF --title T
dori-dock send --dori ID [--thread REF] --text T
dori-dock history --dori ID --thread REF [--limit N]
dori-dock hooks --dori ID [--write]
dori-dock instructions --dori ID
dori-dock inbound --dori ID [--once]
dori-dock --help
dori-dock --version
```

`REF` is `dock:<id>` or `<id>`. `send` prints the thread ID. `--thread none` (a lane with no thread) is skipped with a note and exits 0. `history` prints the latest `N` messages of a thread (default 50), oldest first, one per line as `<ISO8601 timestamp> <role> <JSON string>[ lane=<laneKey>]`; it is read-only and works with both deliveries. `hooks --write` prints the backup path when one was written. `inbound` prints new `INBOUND` lines from `~/.dori-dock/<id>/inbound.log` and remembers where it stopped in `~/.dori-dock/<id>/inbound.offset` (starting at the end on the first run); pass `--once` to print what is new and exit instead of following, and it exits with code 64 for profiles that use `omo thread send`. Exit code 0 means success, 64 a usage error, 1 any other error, with one line on stderr.

`reply --title` stores the reply first, creating the thread if needed, then records the name change as a system message. The title cannot be blank. Use `rename` to change the name without sending a reply.

### API for external clients

```text
dori-dock api version
dori-dock api profiles
dori-dock api views --dori ID
dori-dock api threads --dori ID [--query Q] [--status working|waiting|done]
dori-dock api messages --dori ID --thread REF [--limit N] [--before MESSAGE_ID]
dori-dock api send --dori ID [--thread REF] [--text T] [--attach PATH]... [--source text|voice] [--message-id UUID]
dori-dock api mark-seen --dori ID --thread REF
dori-dock api watch --dori ID [--interval SECONDS]
```

Each stdout line is one JSON object with `"api":1`. Changes are additive-only within version 1:
ignore unknown fields. Timestamps are ISO 8601 UTC; absent titles, dates and lane fields are `null`.
Errors go to stderr as `{"api":1,"error":{"code":"usage","message":"..."}}`.
`usage` exits 64; `not_found`, `delivery` and `internal` exit 1.

- `version` returns `app` (the app version). `profiles` returns `profiles` with `id`, `name` and `selected`.
- `views` syncs lanes and returns the profile's sidebar views in order. Each has `id`, `name`, `builtin`
  and `groups` with `id`, `title` (null uses the view name) and ordered `threadIds`. Empty views have no groups.
- `threads` syncs lanes and returns `threads` in activity order, using the app’s title search.
  Each thread has `id`, `title`, `displayTitle`, `status`, `createdAt`, `updatedAt`, `finishedAt`,
  `lastSeenAt`, `laneKey`, `laneStatus`, `unseenDone`, `placement`, `source`, `customStatus` and `labels`.
  Both `threads` and `messages` include row details: `slackSenderName`, `slackChannelName` (displayed as
  `#channel` or `DM`), `slackOwnerMention`, `slackLinked`, `openTodoCount`, `customStatusLabel` and
  `customStatusColor` (`purple` for a resolved custom status, otherwise null).
- `messages` returns `thread` and the latest `messages` (default 200), oldest first, without marking seen.
  Messages have `id`, `role`, `text`, `source`, `createdAt`, `laneKey`, `evidence` and `segments`.
  Slack questions have role `requester` and answers have role `dori`, both with source `slack`.
  Segments are `{"type":"text","text":"..."}` or `{"type":"file","path":"...","exists":true}`.
  Missing managed copies have `exists:false`; other missing paths remain text.
  `hasMore` says whether the thread has older messages. If so, `nextBefore` is the `--before` value that
  returns the page of messages just before this one, otherwise it is `null`. A `--before` ID that is not in
  the thread is `not_found`.
- In `messages`, a file has `managed:true` when it is a copy dori-dock made of an attachment, with the
  attachment's original `name`. That needs dori-dock's own record of the copy, and the path must still hold a
  regular file in the attachments directory, or nothing if the copy is gone. Copies from before dori-dock indexed
  them are recorded only in the message they were sent with, so only that message reports them as managed. If it was
  dictated, the copy's folder must also have been created within a minute after the message's `createdAt`, because
  edits after dictation are not recorded. Any other file has `managed:false` and no `name`, even beside a copy.
  Managed copies are always in `attachmentsDirectory`, the profile's own directory.
  `evidenceFiles` describes the `evidence` entries that name a file:
  `{"index":0,"path":"...","exists":true,"managed":false}`, where `index` is the position in `evidence`.
  These are full paths, file URLs, and existing files named by a path relative to `workingDirectory`, the
  profile's working folder. A relative path can lead out of that folder, as in the app.
- `managed` is a statement about dori-dock's own records: dori-dock recorded the copy in its own store, and the
  file is inside the real attachments directory. That store, the profile's data directory with its attachment
  index, is trusted. Anyone who can write to it already runs as you and can read your files, so changes made to it
  by other programs are outside the threat model. An entry that leads outside the real attachments directory is
  still refused.
- `send` requires text or files. Use `{attach:2}` to place the second copy inline; unused files
  follow the text in argument order. The source defaults to `text`. The result has `threadId`,
  `messageId` and the current thread `status`. Reuse the same `--message-id` UUID on retries
  within a profile: the original send wins, including its thread and copies. Without `--thread`
  the supplied UUID also identifies the new thread. UUIDs are case-insensitive and returned in lowercase.
- `mark-seen` returns the updated `thread`.
- `watch` syncs before `{"api":1,"event":"ready"}`, then on store notifications and every
  5 seconds by default. It emits `thread.changed` with `thread` for new threads and changes to
  status, activity, title, finish or seen time, followed by `thread.done` with `thread` for a new
  finish. It does not replay prior completions. Stop the process to unsubscribe.

## Agent skills

This repository ships two agent skills under `skills/` for running work through a Dori on omo:

- `wis`: records the user's decisions for a piece of work in `.dori/wis/<slug>.md`.
- `wym`: runs the work end to end through omo's skills, reviewed and merged, asking the user only through Dori's report path.

They require omo with its bundled skills and a Dori in Dori mode. Until the app installs them automatically, link them from the repository root:

```sh
mkdir -p ~/.agents/skills
ln -s "$PWD/skills/wis" ~/.agents/skills/wis
ln -s "$PWD/skills/wym" ~/.agents/skills/wym
```

Start with `wis` to record decisions, then run `wym` to execute the work. `wym` also works without a wis document.

## Privacy

dori-dock sends no telemetry. Slack profiles use Slack's Web API and Socket Mode to receive questions, read permitted context and post linked replies. Server recognition sends recorded audio to the configured recognition server. Server output sends reply text to the speech server. When you use `omo thread send`, dori-dock runs the local `omo` command, which talks to the local omo daemon. Local history stays in `~/.dori-dock` (or `DORI_DOCK_HOME`).

System dictation runs on device when your Mac has a model for the chosen language. Otherwise the system may process audio remotely under its own privacy terms.

Dori itself has its own anonymous usage telemetry. To turn it off, set `DORI_TELEMETRY=0` (or `DO_NOT_TRACK=1`) in the environment your Dori sessions run in.

## Development

```sh
swift build
swift test
scripts/build-app.sh [output-dir]
```

Git conventions: [docs/contributing/git](docs/contributing/git/)

## License

[MIT](LICENSE)
