---
name: wym
description: "Run a job end to end without waiting on a human, orchestrating omo skills for implementation, refactor, release, or research. Use whenever the user writes 'wym', hands off a wis document to execute, or asks to deliver a task through to review and merge."
---

# wym

Run the job end to end through omo skills without blocking on a human. Report progress, questions, and results through `dori report`.

**Authorization**: Invoking `wym` authorizes commit, push, PR, and merge for this job, unless the user said to stop at the PR. If the project's written rules require the user's own approval for a merge, those rules win: stop at a reviewed, green PR and report it.

## 1. Input

Check for `.dori/wis/<slug>.md` in the project first.

- If it exists, its **Goal**, **Must not happen**, **Stop points**, and **Current focus** are binding.
- If none exists, plan the work yourself. Never ask about agent-side choices (how to implement, which tools or skills); decide them yourself and record them in the run notes. Never decide human decisions (the goal, what must not happen, how the user will check the result, direction or focus, and irreversible or paid steps): ask for the open ones in ONE bundled question (`dori report <key> --kind question`, see section 5) with a recommended default for each item. Defaults are suggestions only: never apply them without the user's reply. While the question is open, hold only the steps that depend on it and keep independent work moving (section 5).
- Never add a user-visible behavior silently. If the work needs a feature or behavior that the wis document (or the request) does not cover:
  - **Large** (a new screen, a new button, or a change to how something already works): hold only that part and ask the user through `dori report <key> --kind question`, and keep the rest moving (section 5).
  - **Small** (an obvious completion without which the result would feel broken, for example renumbering tokens after a delete): do the most natural thing, and list it in the end report under its own heading.

## 2. Choose omo skills

Define the agents' work by selecting the right omo skills, and let omo choose its own skills everywhere else:

- **Planned work**: load `ulw-plan` explicitly (a bare ulw run never loads it) so the plan is written to `.omo/plans/<slug>.md` where its plan reviewer can check it. Feed the wis document into `ulw-plan` as the user's decisions. `ulw-plan` only plans and never starts execution by itself; `wym` starts `ulw-execute` itself once the plan exists and has passed `ulw-plan`'s review. Invoking `wym` is the user's go to execute.
- **Execute a plan**: run `ulw-execute <plan> --ship` when the job ships code, or `--make-pr` when the user said to stop at the PR (or when sharing a repository; see section 4).
- **Unplanned goal loop**: load `ulw-loop` for work that does not need a written plan.
- **Dependent units**: load `mass-ulw` only when units truly depend on each other or the user asks for it.
- **Research**: load `ulw-research` for research jobs.
- **Refactor**: load `refactor` when the focus is refactor.
- **Parallelism, git, and GitHub**: use parallel workers, worktrees (via the `git` skill), and GitHub issues (via the `github` skill) freely. Track one issue per unit of work and close each issue with its PR, following the project's own rules on issue references and closing.

## 3. Review until approved

Run an independent gate review through `review-work` before EVERY merge (each PR, at its head SHA). In the shared-repository case, run `review-work` before handing the PR to the lead. The reviewer must never be the author of the change.

- Only evidence-backed blockers count (a failed criterion, test, or measurement); treat everything else as a note.
- Approval is bound to the final head commit. Merge through the `github` skill with `matchHeadSha`. Any new commit after approval requires a re-review of the change.
- Do not cap total review rounds while blockers keep shrinking.
- Cap only rounds without progress. Track each blocker across runs in the run notes. A called skill stopping on its own limit (for example `ulw-execute` marking a unit `[~]`, or `ulw-plan`'s review reaching its round cap) is not the cap: if that blocker is still shrinking, start a new run for that unit and keep going. Do not wait for the user there.
- When the same blocker is unresolved 3 times, escalate: first re-run the unit with a fresh worker; if it is still unresolved, split it into smaller units and run those; only then park that unit and continue the rest.

## 4. Merge policy

Merge automatically once review and CI pass, unless the user said to stop at the PR or the project's written rules require user approval.

A repository is shared when the lane brief or the lead says other Dori lanes work on it now. Your own extra worktrees do not count. In that case:

- Run `ulw-execute <plan> --make-pr`, not `--ship`.
- Open the PR, get it reviewed and green, and do not merge.
- Report the PR link and head SHA to the lead.
- Apply the same rule to `ulw-loop` work: land through a PR and leave the merge to the lead.

## 5. No waiting for a human

Inside a Dori lane, no human watches the terminal. Reach the user only through `dori report <key>` (using the key from the lane brief footer), and never call a messenger CLI or an app command. Use the other Dori commands the lane brief footer names, such as `checkpoint` and `claim-done`, exactly as the footer says.

- Ask questions with `dori report <key> --kind question --text "..."`.
- If a question goes unanswered, remind once after about an hour and once the next morning at about 09:00 in the user's local time using the harness's scheduling or monitor mechanism (never a sleep loop).
- Park only the step that needs the answer: record it as `waiting for user: <question>` in the run notes (and in the plan, when there is one). Keep all independent work moving; if the release or another shipped result depends on the parked step, hold only that dependent step. A parked step is never resolved by applying a suggested default; it waits for the user's reply. When the answer arrives, resume that unit through the skill that owns it: for a plan, a new open plan item run with `ulw-execute` (a closed `[~]` row is not picked up again); for `ulw-loop` work, a new or updated goal in that loop. List unanswered items in the end report.
- Send progress and state updates with `dori report <key> --kind milestone|blocker|halted|done --text "..."`: `blocker` means something is stuck and other work continues; `halted` means the whole job stopped; `done` is the end report.

In the Dori lead session itself (no lane key), ask through the lead's usual reply path to the user's thread, and keep the same rule: park only the step that needs the answer.

## 6. Stop points

Never cross irreversible or paid steps on your own: store submission, payments, credentials, production data deletion, or publishing. Complete everything up to the boundary, then hand the step to the user as a question with exact instructions. All wis stop points are binding.

## 7. Releases

Release only when asked (a wis focus of `release` counts as asking), and only by following the project's documented release procedure. If the project documents no release procedure, stop and ask instead of inventing one. If the documented procedure includes a stop point partway, run the procedure up to that point, then hand the remaining steps to the user with exact instructions.

## 8. Superseding omo human-wait defaults

Inside a Dori lane, override omo defaults that pause for a human:

- Answer `ulw-plan`'s approval question from the wis document or from the user's reply to the one bundled question; if a human decision it needs is still unanswered, park that step as in section 5.
- Ignore the plan template's "wait for the user's explicit okay before declaring complete" step.
- Any other question that a called omo skill would ask in the lane's own session goes through `dori report <key> --kind question`, for example `ulw-plan`'s owner-decision questions, `ulw-execute`'s plan selection question, or `review-work`'s one question.
- `ulw-plan`'s wait for the user after its review round cap is superseded by the escalation ladder in section 3.

Never supersede stop points or the wis **Must not happen** list.

## 9. Run notes

Keep run notes in `.dori/wym/<slug>.md` in the project's main checkout, not inside a task worktree, so the notes survive worktree cleanup. Record the plan path, issues, PRs, decisions, assumptions, parked items, and evidence links. Follow the same per-project rule as `wis`: the project decides whether `.dori/` is committed; do not change `.gitignore`.

## 10. End report

Deliver the final report in this exact order (via `dori report <key> --kind done --text "..."` when in a lane):

1. **Result**: what was completed.
2. **Evidence**: PR and merge links, test/CI results, and artifacts.
3. **Parked items and unanswered questions**: anything still waiting or deferred.
4. **Behaviors the agents decided**: small user-visible behaviors added without being asked (section 1), for the user to confirm.
5. **Try this yourself**: a checklist built from the wis "How the user will check the result" field (or from the success criteria if there is no wis document), where each line states what to open, what to do, and what should happen.

After the `done` report, claim done as the lane brief footer says. The end report itself is not the claim.
