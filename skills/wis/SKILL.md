---
name: wis
description: "Record the human decisions for a piece of work in one document under .dori/wis/ without planning agent execution. Use whenever the user writes 'wis', asks to capture goals, boundaries, or acceptance checks before running work, or when a Dori lead hands off a planning request."
---

# wis

Collect what the user already said in ordinary conversation, plus this `wis` conversation, into one final document of human decisions. Do not plan the agents' work.

## What to capture

Fill these fields in plain language the user can scan in a minute:

- **Goal**: what to build or achieve, and what the user wants.
- **Must not happen**: hard boundaries, forbidden changes, or unacceptable outcomes.
- **How the user will check the result**: concrete things the user will open, do, and see themselves (not test commands).
- **Current focus**: one of `feature`, `refactor-foundation`, `release`, `research`, or a short custom label.
- **Stop points**: steps that require the user's hand (irreversible actions, paid actions, credentials, store submission, payments).
- **Decision boundary**: two lines stating **Decided by the human** vs **Left to the agents**, so agents know what they may choose on their own.

## What to leave out

Do not write task lists, waves, issues, estimates, file lists, or architecture. Those belong to the execution agents, not the human brief.

If the user volunteers implementation detail, keep it only when it constrains the result or forbids a change ("do not touch the sync code" goes under **Must not happen**); otherwise leave it to the agents.

`wis` may take a light, read-only look at the code or the app, only to explain the current state to the user in plain words. Look only as far as needed to explain the current state to the user. Deep root-cause analysis and designing the fix belong to `wym`, and what `wis` finds is used for that explanation only and never turned into technical questions (see "Asking questions").

## Asking questions

Never ask about implementation or technical approach. Examples: storage, how data is passed, structure, architecture, libraries, file formats. Those go under **Left to the agents**. One test decides: would the answer change what the user sees, does, or must not happen? If yes, it is a human decision, and features and behavior are always asked. If no, it belongs to the agents. Technical detail stays only when the user raised it themselves and it constrains the result (see "What to leave out").

1. Fill every field from what the user already said first.
2. Ask only about fields that are still empty or contradictory. Never re-ask what is already answered. If nothing suggests a stop point, propose `None` as the default instead of leaving the field blank.
3. Send all open questions in ONE bundled message. Keep each question short and include a suggested default.
4. Use the right channel:
   - Inside a Dori lane, send questions with `dori report <key> --kind question --text "..."` using the key from the lane brief footer, because no human watches a lane's terminal.
   - In the Dori lead session itself (no lane key), ask through the lead's usual reply path to the user's thread.
   - Never call a messenger CLI or any app command directly; `dori report` is the only command used to reach the user.
5. After sending, end the turn. The answer arrives as new input in this session. Defaults are suggestions only: never apply them without the user's reply.

## Saving and updating

Write the document to `.dori/wis/<slug>.md` in the project, where `<slug>` is a short kebab-case name for the work. Save it as soon as the first draft exists (`Status: draft`), so the work survives a restart. Write it in the language the user writes in.

Before creating a new file, list `.dori/wis/` and look for a document about the same work, whatever its slug. If one exists, update it in place and keep earlier decisions unless the user changes them.

Whether `.dori/` is committed is the project's own rule (its `AGENTS.md` or `.gitignore`). Do not decide it, and do not add or edit `.gitignore`.

## Document template

```markdown
# <Title>

Status: draft | final

## Goal
- <What to build or achieve>

## Must not happen
- <Hard boundary or forbidden outcome>

## How the user will check the result
- Open <surface>, do <action>, and see <expected result>.

## Current focus
- <feature | refactor-foundation | release | research | custom label>

## Stop points
- <Step requiring the user's hand>

## Decision boundary
- Decided by the human: <items fixed above>
- Left to the agents: <implementation, plan, architecture, and other open choices>
```

## Ending and hand-off

Show the full document to the user through the same channel as the questions (in a lane, `dori report <key> --kind question`, asking for approval), with `Status: draft` until they approve it. Revise and re-show on any change.

End only when the user gives a clear approval ("done", "ok", "go", or equivalent) after seeing the full document. An "ok" to the questions alone is not approval of the document, and silence is never approval.

When approved, set `Status: final`, save `.dori/wis/<slug>.md`, and tell the user (in a lane, `dori report <key> --kind done`) where the document is and that the work can now run with `wym`, which reads it.
