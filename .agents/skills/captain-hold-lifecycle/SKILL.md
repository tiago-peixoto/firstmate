---
name: captain-hold-lifecycle
description: >-
  Load before treating an investigation, scout report, structured review, or Lavish review as complete, before ending a visual review that exposed a captain decision, when recording or routing the captain's answer, after compaction or decision recovery, when the wake drain truncates decisions, before putting an open captain call to the captain again, and on any RECORD DIVERGENCE line the wake drain prints.
user-invocable: false
metadata:
  internal: true
---

# Captain-hold lifecycle

A decision is not a separate thing: it is simply a task waiting on the captain.
The one primitive is an ordinary backlog task held for the captain through `bin/fm-captain-hold.sh hold`; its identity is the task id, and that wrapper owns the deterministic mechanics this policy relies on.
The agent performs the semantic inventory because scripts must not infer captain calls from report prose, visual-review artifacts, terminal output, or chat.

## Policy

Every unresolved question that belongs to the captain and is discovered while producing, reading, presenting, or ending an investigation or visual review must be carried by a captain-held task in the authoritative backlog of the home that owns the originating work before that work or review may be treated as complete.
For a Lavish board-backed handoff, pass the reply through `bin/fm-procevent-lavish.sh arm --agent-reply-file` before appending the status; the adapter owns version-specific acceptance ordering.
Prefer holding the work item the question gates over minting a new row; create a new task only when no work item exists to hold.
The originating investigation or review is never its own inventory entry, so hold a separate task for the call and pass `--origin <origin-id>` so `complete` can check it.
Put the question and its options in the hold reason, and keep one held task per genuine gate: a multi-question review is one held task pointing at its report, not a row per question. Represent that task with exactly one board card that consolidates its questions and options; never fan one task id into duplicate same-key cards.
When the options carry letters, pass them once as `--options` so every presentation and answer uses that one recorded mapping; present a relayed call's options exactly as its `(Option mapping: ...)` names them, never a menu rebuilt from its prose, and answer it with the option's words, such as `A=keep`, not a bare letter.
Register or re-hold through `bin/fm-captain-hold.sh hold`, which is idempotent per task id and refuses a second open hold for one origin unless `--separate-gate` declares it a genuinely separate gate.
After inventorying the whole report and review surface, firstmate files every recommended piece of work, reusing existing backlog tasks when they already cover it.
Each filed work row must stay open and link the origin's report through `--report data/<origin-id>/report.md`, or `complete` refuses it.
Recommended work does not need a captain hold unless it actually waits on a captain decision.
A question listed for `complete` is never also its `--work` row: file the work its answer opens as a separate row blocked by that question.
Firstmate then runs `bin/fm-captain-hold.sh complete` with both inventories under the script's completion contract.
An empty question inventory never implies an empty recommended-work inventory.
Finish this transfer before presenting the inventory: `complete` removes the duplicate status decisions with `captain-held`, not `resolved`, because ownership transfer is not an answer.
A scout may attest its own empty inventory only through the narrow command exception in its generated brief's Definition of done.
For a non-empty inventory or a refused command, the scout reports to firstmate rather than writing metadata or backlog records.
A completed investigation and an ended visual review use this same owner and completion command; a visual tool, including Lavish, never owns a parallel completion policy.
Run the command in the originating work's authoritative `FM_HOME`; secondmate-owned work registers in that secondmate home's backlog, and a question already held anywhere is never re-registered as a second row.
Do not close a captain-held task merely because the originating investigation completed, its report was archived, its visual review ended, or its task was torn down.
Holding the work item the question gates is safe for exactly that reason: cleanup keeps such a row open with the finished work's deliverable recorded and returns it to the queue, so it still reads as the captain's own call.
Only `answer` with the captain's words, an evidence-backed `reconcile close`, or the declared PR settlement policy below may resolve it.

When [PR hold settlement](../../../docs/configuration.md#pr-hold-settlement-confighold-pr-settle) is enabled, declare a `pr-policy` only when its specified forge event answers the whole held question.
Use `close` only for a decision-only task, and `release` when the task still contains unfinished work.
A structured PR link alone never authorizes settlement.
The contribution observer records the event as evidence, not as a captain answer, and settles matching holds without a model turn.
An unmatched unmerged closure remains an open question and arrives as a contribution notification.
Read that fact before presenting the remaining choice, rather than asking whether to merge the closed PR.
Before putting any open captain call to the captain again, read `bin/fm-captain-hold.sh present <task>`: it shows the call's originating report as recorded ahead of the recorded question, then that question verbatim beside its subjects' current forge state and the captain's words since it opened, and refuses a call already answered.
Read that report, or the full file it names when the report is cut, before you recommend an option.
Ask again only when that context leaves the call open, with its recorded options unchanged, and name any source it reports unavailable, including a report it cannot read.
The script's help owns policy registration, supported events, and retry mechanics.

When recording a captain answer, preserve what he actually said: `bin/fm-captain-hold.sh answer` writes his exact words into the task and closes a question-shaped call, while `--release` frees a captain-gated work item to proceed.
A merge approval uses that existing release path because approval permits the merge to proceed; cleanup closes the work only after it lands and records what shipped.
Closing a held row at merge approval instead records completion before landing, so the backlog claims completion before the work actually ships.
When the answer changes what a task must build, follow `AGENTS.md` section 7's mid-task ask rule to preserve the captain's words in the brief and steer the worker.
When the captain says "later", that is an answer too: re-hold with `bin/fm-captain-hold.sh hold <id> --reason "<reason>" --until <date>` so the item leaves the live Captain's Call and resurfaces on its date, instead of leaving a live-looking card or fabricating a closure.
"A keyed answer resolves its matching captain-held task" is one capability with one owner, `bin/fm-captain-hold.sh answers`, and every channel that carries a captain answer feeds it the same task id and answer; a channel never maps keys to tasks, records a decision, or resolves anything itself.
Chat already feeds it through `bin/fm-send.sh --resolve-key`, and a captured-answer source feeds it once bound with `bin/fm-captain-hold.sh bind <source-id>`; bind before arming the source, and key each structured question by the held task's id.
A worker arms its own board, so when it reports a board's source id and card ids, hold each id with `--origin <worker-task>` and bind that source: such a board answers only calls held for its worker, and `bind` records any answer captured before it.
An unbound source and a key that names no captain-held task both simply feed nothing: the answer is still captured and firstmate is still woken, and closing falls back to the direct command above.
One answer value is reserved and closes nothing: `reconcile` means "go re-check reality", never "the captain answered", so the shared intake refuses it from every channel and creates nothing.
A bound captured source uses a separate seam: its adapter omits reconcile from keyed answers and emits the selected task id through `reconciles`, the generic runner feeds that into `reconcile-requests`, and the intake verifies the source binding and the local captain-held task before filing the durable board request.
A remote-secondmate card whose task is absent from the main backlog therefore remains announced but cannot create a main-home request; owner-aware request and mutation routing to the authoritative secondmate home is a separate follow-up.
That board-created request is yours to work off in the turn that receives it: `bin/fm-captain-hold.sh reconcile close <id> --evidence-file <path>` records the EVIDENCE and closes a moot call, while `reconcile note <id> --note-file <path>` annotates a genuinely active call and leaves it held.
`reconcile note` refuses unless that task still has the pending request created by the captain's board selection.
When you find an open captain call moot yourself, close it with the same `reconcile close` command and no board request; the next return brief lists that close so the captain sees what was closed without them.
The evidence states the verified fact that dissolved the question and where you read it, never your opinion of what the captain would choose; when any choice remains, leave the call held.
A normal captain answer also retires any pending request because the call is settled, including close, release, and idempotent replay paths.
A retirement failure makes the command fail without reversing the already-durable answer, close, or note, and `reconcile list` keeps the surviving request visible for retry.
`reconcile list` names every request still outstanding.
Never use `answer` for an evidence-only moot call: `answer` records what the captain said, while `reconcile close` records verified evidence.
A captain-held task closed outside this owner leaves no durable answer, so the completion gate keeps failing until `answer` records the decision the captain actually gave.
Resolved findings, recommendations that need no captain choice, and prose that merely sounds decision-like do not create held tasks.
Bearings reads the resulting structured state and must never compensate by scraping historical reports, visual-review artifacts, terminal output, chat, or other prose.

A captain call can be written down twice - as the keyed status decision the fold reads, and as the backlog task held for the captain - and those two records can disagree without either surface saying so.
In a secondmate home, hold a call you already raised as `needs-decision [key=<slug>]` with `hold --key <slug>`, so its answer closes that same parent decision.
Hold a call that answers a parent request with `hold --corr <id>`, the request's `corr=`, so the hold is that request's one reply and one decision.
`bin/fm-captain-hold.sh diverged` reports that contradiction and the wake drain prints it as `RECORD DIVERGENCE`; it closes nothing, because a captain call closed wrongly leaves review entirely, which is worse than the noise.
Read such a line as "these two records disagree", never as "the captain ruled and someone forgot to file it": a call can dissolve because its premise was false, or turn out to have been a question of fact rather than the captain's to answer.
Reconcile it with what actually happened - `answer` when the captain's own words exist to record, and a fresh `needs-decision` line re-opening the status decision when that resolution was not the captain's word.
The absence of a routed work item is not a divergence and the guard never requires one: when the decision IS the deliverable there is nothing to route.

## Full-set reconciliation

After compaction or recovery, or whenever a drain truncates decision rows or content, read `bin/fm-wake-drain.sh --open-decisions` without output filters.
Reconcile every returned key and the authoritative backlog's captain-held tasks before acknowledging the drain or presenting the decision inventory.
The drain's acknowledgement count covers the full status fold, not merely the preview and not the separate captain-held backlog inventory.
An unknown count means the status presentation failed, not that no decisions remain.
Read tool-truncated output through its end, and never treat a filtered preview or remembered list as the complete set.
Use the existing completion transfer and recorded answers to distinguish duplicate representations from genuinely open calls.
Do not close a decision just to reduce the count.

## Operating sequence

1. Read the complete investigation result and complete the visual review before declaring either complete.
2. Inventory only genuine unresolved choices that require the captain, and find the task each one gates.
3. Firstmate holds that task - or creates one captain-held task for the review's open questions - with a concise reason carrying the question and options.
4. Attest the full inventory for that review pass under the caller authority in Policy above.
5. When the home enables [answer words](../../../docs/configuration.md#answer-words-confighold-answer-words), use this interview sequence.
   Register one keyed task before presenting the questions, feed each answer with that task id and its displayed option words, then verify that the task closed and retains its selected answer.
   Example for task `sample-start-state`, whose question shows the options `A: Off until checks pass.` and `B: On now.`, when the captain picks A:

   ```sh
   bin/fm-captain-hold.sh hold sample-start-state --title "Choose the start state" \
     --reason "Should the feature start enabled? A: Off until checks pass. B: On now."
   printf 'sample-start-state\tA\tOff until checks pass.\n' \
     | bin/fm-captain-hold.sh answers --source "captain interview"
   tasks-axi show sample-start-state --full
   ```

   The last command must print `state: done` and `Selected answer: Off until checks pass.`.
6. Relay the choices to the captain as decisions from Bearings' Captain's Call section under `AGENTS.md` section 9; do not use the word hold in captain chat.
7. Resolve each call through `answer`, evidence-backed reconciliation, or the declared PR settlement policy above, and use `--until` when the captain defers it.
8. Confirm Bearings reflects the outcome: answered or reconciled-moot calls leave Captain's Call, released work resumes, active reconciliations remain held, and deferred calls sit in Charted Next with their date.

`bin/fm-captain-hold.sh --help` owns command syntax, close modes, legacy-identity compatibility, completion attestation, retry behavior, and close ordering.
`docs/captain-hold-lifecycle.md` records the mechanism and regression evidence without restating this policy.
