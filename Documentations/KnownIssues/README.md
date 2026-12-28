# Known Issues

Point-in-time records of issues discovered in code reviews that were not
blockers at the time of the review and therefore not fixed immediately. Each
dated file is a snapshot of a specific review pass; use them as a backlog
when picking up follow-up work.

## Conventions

- One file per review pass, named `YYYY-MM-DD-<context>-findings.md`.
- Each issue has a stable ID of the form `<slice>.<N>` so it can be referenced
  from commit messages and future reviews (`fix(M3.1): …`, `re: known-issue M6.2`).
- Severity is one of: **Blocker** (must fix before shipping), **Major** (real
  bug but ship-acceptable for now), **Minor** (polish), **False positive**
  (kept for bookkeeping so the same path isn't re-flagged next time).
- When an issue is fixed, update its row with the fix commit hash and leave
  the entry in place — don't delete — so the history is preserved.

## Files

- [2026-04-10-rc4-review-findings.md](2026-04-10-rc4-review-findings.md) —
  findings from the pre-v2.0.0-RC.4 parallel review of branch
  `feature/socket-injected-endpoint-reconnection` (9 slices, ~11.5k LOC).
  Three Blockers were fixed before this file was written; the rest of the
  Majors and Minors are tracked here.
- [2026-04-17-ultrareview-findings.md](2026-04-17-ultrareview-findings.md) —
  follow-up `/ultrareview` pass on the same branch @ `c88cb2b`. Six issues
  (3 Normal, 3 Nit); notably, UR.3 reactivates FP.4 because the new
  reconnection Task invalidates the original false-positive premise.
- [2026-04-30-engine-mirroring-routing-findings.md](2026-04-30-engine-mirroring-routing-findings.md) —
  field-report investigation against `chore/script-rename-and-engine-move`.
  Two Major issues in cross-host engine mirroring: EM.1 iOS/visionOS sidebar
  permanently loading because `requestEngineList` has no timeout and silently
  hangs on awdl0; EM.2 leaf-disconnect leaves stale device-name mirror in
  sidebar because Case-2 cleanup only matches by ownership, not by `engineID`
  prefix. Companion architecture walkthrough at
  [`Documentations/EngineMirroringWalkthrough.md`](../EngineMirroringWalkthrough.md).
- [2026-08-16-uifoundation-settings-adoption-review-findings.md](2026-08-16-uifoundation-settings-adoption-review-findings.md) —
  `/code-review` pass on `feature/uifoundation-settings-adoption` (PR #99).
  Fourteen findings, adjudicated one by one: eleven fixed in the same batch
  (two of them Blockers — the branch could not compile against its own
  declared dependency graph, and the settings window had stopped restoring its
  position — both requiring UIFoundation 0.17.0), US.6 ruled a **false
  positive** (non-macOS persistence: nothing off macOS writes a setting, so
  restoring it would be dead code), and US.11 / US.12 **deferred** to the
  `main` → `next` merge that already carries the `OutputTransformer`
  dependency fix.
- [2026-06-25-theme-settings-panel-review-findings.md](2026-06-25-theme-settings-panel-review-findings.md) —
  `/code-review` pass on `feature/theme-settings-panel` (PR #80). Four issues
  on the Theme settings UI: TS.1 ColorPicker / Name field write storm causing
  full re-render + autosave per frame; TS.2 editor's Light/Dark variant
  selector hardcoded to `.dark`; TS.3 duplicate-preset names not deduped;
  TS.4 toolbar font-size +/- read-modify-write not coalesced on auto-repeat.
- [2026-08-09-pr88-review-findings.md](2026-08-09-pr88-review-findings.md) —
  adjudications for the first (xhigh) review pass on PR #88
  (`perf/pipeline-optimizations`), IDs `PR88.<N>`: 7 fixed in-branch, 1 false
  positive (the RxAppKit `rx.state` no-initial-value premise, refuted at
  runtime), 7 backlogged (byte-budget-less interface cache, test
  infrastructure seams, docs placement).
- [2026-08-10-pr88-max-review-findings.md](2026-08-10-pr88-max-review-findings.md) —
  adjudications for the second (max) review pass on PR #88 after cross-session
  re-verification, IDs `PR88R2.<N>` mapping to findings F1–F15: 6 fixed
  in-branch (expansion-autosave wipe, root-filter stale overwrite, link-jump
  cache key mismatch, Open Quickly haystack discard / main-thread rebuild /
  unbounded materialization), 2 downgraded on re-verification (one-tick
  transformer skew, unreachable applyNodes guard), 1 claim refuted
  (specialization flushes the whole interface cache, so no dead entries),
  6 backlogged.
- [2026-08-13-pr88-max-review-findings.md](2026-08-13-pr88-max-review-findings.md) —
  adjudications for the third (max) review pass on PR #88, IDs `PR88R3.<N>`.
  No finding was a regression this round — every one is an optimization that
  covered only half its ground. 5 fixed in-branch (link-jump cache misses its
  own request key; fuzzy-mode title rebuild scanning the whole subtree
  haystack; Open Quickly haystack builds not deduplicated, per-keystroke sweep
  of the warm cell cache, and reload invalidation landing outside the turn
  that installs the nodes), 2 归并被推翻并独立登记 (root pipeline's
  cancellation check covers nothing — `PR88R2.15(d)`; object pipeline's
  snapshot descends into scope-pruned subtrees), 1 补注 on `PR88.9` (a second
  discard path introduced by the `PR88R2.1` fix), 5 false positive / no-fix —
  including the phantom-LRU-key claim **改判为可达但无害**, whose write-up
  records that fixing the cache-key finding makes it easier to reach.
- [2026-08-14-pr88-max-review-pass4-findings.md](2026-08-14-pr88-max-review-pass4-findings.md) —
  adjudications for the fourth (max) review pass on PR #88, IDs `PR88R4.<N>`.
  Every real finding this round sits inside the two commits written to fix the
  *third* pass (`37c7a47d`, `91e2169d`), which never got re-reviewed. 5 fixed
  in-branch (reload invalidation skipped on the `.notLoaded` / `.loadError`
  outcomes; a superseded Open Quickly pass rebuilding haystacks for a
  discarded object list; a stale redirect hiding a correct cache entry; the
  interface cache keyed by the whole recursive `RuntimeObject` instead of
  `RuntimeObjectKey`; dead haystack seeding), 1 test gap recorded honestly
  (`PR88R4.2`), 2 adjudicated away on adversarial re-review — the
  `ResolvedThemeStream` `.forever` claim **改判为既存问题且后果不成立**, and
  the Open Quickly 500-row cap **判为重报 `PR88R2.11`**. Also carries the
  AGENTS.md §9 and Evolution 0005 corrections this batch made.
  (`PR88R4.7` was later overturned — see the 2026-08-16 file.)
- [2026-08-16-pr100-review-findings.md](2026-08-16-pr100-review-findings.md) —
  adjudications for the fifth review pass on the same branch, now PR #100, IDs
  `PR100.<N>`. Only 8 of 15 findings were new; 4 were re-reports of already
  adjudicated entries. 4 fixed in-branch (Open Quickly's row cap truncating a
  tie of equally-scoring matches by name order; the root sidebar left wedged in
  filtering mode after a tree rebuild; the `.notLoaded` / `.loadError` outcomes
  re-seeding derived state from the previous load; the untested `.loadError`
  arm). Two adjudications changed direction: `PR88R4.7` is **overturned** —
  `fuzzyMatch` freezes its score once the pattern is consumed, so "sorted by
  weight" carries no discrimination — and this round's own proposal to narrow
  the `.specializationAdded` cache flush was **withdrawn** once
  `RuntimeSwiftSection.specialize` was read past its dispatch shell.
  3 recorded as latent/unreachable with the change that would activate each.
- [2026-08-22-simulator-injection-identity-findings.md](2026-08-22-simulator-injection-identity-findings.md) —
  self-audit of Evolution 0014's identity rework (`feature/inject-ios-simulator-process`),
  IDs `SIMID.<N>`. Not a review pass: it walks every consumer of
  `hostInfo.hostID` after that field moved from process-level (instanceID) to
  device-level (deviceID). 3 fixed in the same batch (mirrored engines landing
  in a section of their own because the mirror path derived `hostID` from
  `originChain.first`; `RuntimeSource.identifier` keying Bonjour clients by a
  display name two processes can share; teardown clearing the dedup tables by
  name after the key moved). `SIMID.4` records why the now-device-level prefix
  in `clearAllWithHostID` is left alone — its trigger set is empty while iOS
  payloads register no engine-list handler — together with the three changes
  that would reopen it. `SIMID.5` flags `SIMULATOR_UDID` as unverified until
  the end-to-end pass.
- [2026-08-27-pr106-cross-review-findings.md](2026-08-27-pr106-cross-review-findings.md) —
  second `/code-review xhigh` pass on PR #106, IDs `PR106X.<N>`, with every
  finding re-verified by *two* mutually unaware sessions before adjudication.
  5 fixed in-branch (the advertised Bonjour name regressing to a model name on
  iOS devices — a revert of `db8388dc`'s deliberate fix; a failed simulator
  payload build leaving the *previous* product for the embed phase to seal in
  while the log says it succeeded; a doc block that swallowed the function it
  documented; a stale DocC reference; the unregistered `TaskReports/`
  directory). `PR106X.4` (service name over the 63-byte DNS-SD limit) is a
  **false positive**: both sessions measured it, and mDNSResponder truncates on
  a UTF-8 boundary and registers anyway — `NWListener` still reaches `.ready`
  and the TXT record, which is what peer matching reads, is untouched.
  `PR106X.2` (a relaunched peer briefly showing a second, dead row) is
  **no-fix**: the obvious repair would kill the one legitimate case Evolution
  0014 exists for, several injected processes on one device. `PR106X.1` (the
  sidebar's autosave keys taking a peer's *process display name*) is deferred
  to the `RuntimeBookmarkScope` proposal together with `PR106.1` — and records
  why the obvious fix, switching those keys to `source.identifier`, is worse
  than the bug: that identifier carries the pid. `PR106X.6` (both payload
  bundles sharing one `CFBundleIdentifier`) keeps only its factual half; the
  "notarization rejects this" claim is marked unproven, and the real acceptance
  step is one full `ArchiveScript.sh` notarization run. `PR106X.10` is new this
  round and still unmeasured: `NWBrowser`'s `.changed` case is dropped
  entirely, which matters now that the service name survives a relaunch.

- [2026-08-24-pr106-review-findings.md](2026-08-24-pr106-review-findings.md) —
  `/code-review xhigh` pass on PR #106 (`feature/inject-ios-simulator-process`),
  IDs `PR106.<N>`, cross-reviewed by a second session before adjudication.
  14 findings: 11 fixed in-branch — among them the Bonjour service name
  carrying the pid (old hosts display a raw UUID *and* accumulate one
  `NSOutlineView` autosave key per peer launch), mirror cleanup missing the
  instance-level namespace after `hostID` went device-level, a trapping
  `Int(UInt64)` on a hostile fat-64 slice offset, injection confirmation
  matching on pid alone, and a duplicated `processName` fallback that names a
  target the empty string. `PR106.13` is a **false positive** — `return nil`
  versus `continue` on an unreadable fat entry is provably unobservable,
  because entries are contiguous and fixed-size, so once one is out of bounds
  every later one is too; both review passes had called it real. `PR106.14`
  (UDID in mDNS and in ~40 `.public` log sites) is deferred to its own
  proposal: it needs one privacy convention, not patches, and the salted-hash
  replacement must use a *fixed* salt or it re-splits one simulator into a
  section per injected process. `PR106.1` (Bonjour bookmarks keyed by a
  pid-bearing identifier, reversing `917002cc`'s deliberate stable identity) is
  deferred to its own PR, bundled with the pre-existing `@FileStorage` defect
  that lets a renamed peer silently overwrite another peer's bookmarks on
  decode. Also records 4 pre-existing `RuntimeViewerCore` test failures
  (reproduced on an untouched `69d8131b`) and a release path that can ship
  without the simulator payload behind a single `warning:` line.
- [2026-09-08-pr112-review-findings.md](2026-09-08-pr112-review-findings.md) —
  `/code-review xhigh` on `feature/command-line-interface` (PR #112, the
  `runtime-viewer-cli` foundation), re-verified adversarially by a second
  session that built the tool and ran the experiments. Fifteen findings plus
  one the review missed: fifteen fixed in the same batch, three registered as
  won't-fix. Two of the review's own claims were overturned on re-verification
  (the follow-up app-as-host cannot reach `PR112.11`; the handshake race is
  real but did not fire in 100 attempts), and `PR112.18` records why a
  settings schema drift cannot be reported from this layer at all —
  MetaCodable's `@Default` swallows it before the reader sees it.
- [2026-09-23-runtime-object-identity-review-findings.md](2026-09-23-runtime-object-identity-review-findings.md) —
  `/code-review xhigh` on Evolution 0021, which made `RuntimeObject`'s `==`
  mean identity (`dc0b739c`, `727720cc`, merged into `next` as `2f224d81`),
  IDs `OBJID.<N>`. Twelve findings: two regressions the change introduced —
  three guards it counted as identity questions actually depended on content
  (the Specialization pane stopped listing a newly generated specialization;
  the timeline and the active tab kept whichever form of a type arrived
  first) — and one older defect it froze in place (Swift conformers looked up
  by `displayName`, which a protocol nested in a type prints as its short
  name). Nine fixed or tidied in the same batch; `OBJID.8` is a **false
  positive** (Objective-C objects never have children to copy); `OBJID.4`
  stays as the user already decided (`ComparableBuildable` left alone);
  `OBJID.11` — `lhs` / `rhs` across every comparison operator and sort
  closure — was fixed repository-wide in a follow-up at the user's call.
- [2026-10-06-pr119-review-findings.md](2026-10-06-pr119-review-findings.md) —
  `/code-review max` on PR #119 (`feature/jailbroken-ios-injection`, five
  proposals, +12228/-630), IDs `PR119.<N>`, plus the four unaddressed Copilot
  comments as `PR119.C<N>` and one finding the review missed as `PR119.N1`.
  Twelve fixed in the same batch, among them a latent `SIGPIPE` that kills the
  app or the injected system daemon on any write to a reset peer (pre-existing
  on `main`, so it also got its own PR there), three defects in the device
  keep-awake assertion's lifetime that each contradicted the suspension design
  the same PR documents — released on a Wi-Fi blip, released at attach time
  when the payload advertises, and never released at all once the device
  reconnects — a new `RuntimeSource` case that made an older peer drop its
  whole mirror link, and a simulator misclassified as a remote device, which
  was a regression against `next`. `PR119.8` (optimistic `connected` window)
  and `PR119.12` (frozen glyph tint) are backlogged; `PR119.14` stays as
  written; `PR119.5` and `PR119.9` are **false positives** with their reopen
  conditions recorded, as is Copilot's claim-token comment. Copilot's
  no-authentication comment is **escalated to its own proposal** — the
  increment over the baseline is small, since an unauthenticated peer could
  already `dlopen` an arbitrary path, but the threat model deserves stating
  rather than patching. Also records four fixes that have no test seam, and
  why.
- [2026-10-07-pr121-review-findings.md](2026-10-07-pr121-review-findings.md) —
  `/code-review max` on `feature/find-navigator` (PR #121, the Find navigator
  and Report navigator proposals) @ `12e1227b`, IDs `PR121.<N>`. 54 defects
  plus performance and cleanup items, each re-verified against the code, and
  four findings the review missed (`PR121.70`–`73`, among them lock files
  pinned to a MachOSwiftSection revision orphaned by an upstream rebase).
  Written before any fix: every entry carries a draft diff against
  `12e1227b` (not compiled) and an example reproduction test, and the head of
  the file lists the decisions still open and the order to land the fixes in.
  As each entry is fixed, its diff is replaced by the fix commit.
- [2026-10-17-cross-references-review-findings.md](2026-10-17-cross-references-review-findings.md) —
  review of `feature/cross-references` (the cross references proposal, steps
  1–3) together with MachOSwiftSection's `feature/cross-reference-analysis`,
  IDs `XR.<finding>`. Fixed with a failing-first test each: type references
  carrying the queried object's whole subtree (`XR.C2`), an oversized scan
  pushing every other scan out of the session again on each query
  (`XR.C3`), and four tests that could not fail or could not tell what they
  claimed (`XR.D1`, `XR.D4`, `XR.C13`). Through the MachOSwiftSection pin:
  images outside the shared cache — an injected app's own executable,
  frameworks and plug-ins — answered `imageNotFound` (`XR.C1`), and C
  functions another library re-exports under a new name lost nearly all
  their cross-image callers. `XR.C4`, `C5`, `C7`, `C8`, `C11` are recorded as
  not fixed with their reopen conditions; `XR.C9` and `XR.B6` are **false
  positives**. The library's own findings live in its
  `Roadmaps/2026-10-17-cross-reference-analysis-review-findings.md`.
- [2026-10-21-pr125-review-findings.md](2026-10-21-pr125-review-findings.md) —
  `/code-review xhigh` on PR #125 (`chore/runtime-engine-session`, the
  RuntimeEngineSession proposal) @ `8cd5d2b5`, IDs `PR125.<N>`. Nine
  findings, none of them a serious correctness bug. Fixed with a failing-first
  test: the App Nap activity taken again by a report still on its way when the
  engine's work closed (`PR125.1`, there since the activity was introduced),
  and a test that slept 300 ms for the engine's first reload (`PR125.2`); two
  stale documentation passages fixed (`PR125.8`, `PR125.9`) and a misleading
  "immutable" reworded (`PR125.6`). `PR125.3`, `4`, `5`, `7` are recorded as
  not fixed with their reasons. Fixed in the same batch at the user's request:
  an engine coming back while a document had something open fired
  `.switchEngine` behind `MainCoordinator`'s back and failed its assertion, a
  crash in Debug builds (`PR125.10`, there since the local runtime moved into
  its XPC service).
- [2026-10-26-pr126-review-findings.md](2026-10-26-pr126-review-findings.md) —
  `/code-review xhigh` pass on PR #126 (`feature/derived-data`, the derived
  data proposal) @ `19fbf018`, IDs `PR126.<N>`: fifteen findings, plus one from
  Codex's automatic review (`PR126.16`) and one same-kind instance found while
  verifying (`PR126.17`). None is a crash. Fixed on the branch with a
  failing-first test: Find Type References and the Inspector's References tab
  missing an image that is searchable from derived data but not indexed yet
  (`PR126.1`, `PR126.17`), the content pane left blank when indexing finished
  between its two asks (`PR126.16`), images read back that a transformer change
  or the corpus switch going off and on dropped from search (`PR126.2`), images
  being read listed as queued in the Report (`PR126.4`), a decoded length of
  `Int.max` that trapped the reader (`PR126.6`), kind names that could be read
  as another kind's variants (`PR126.7`), and a test that relied on a 0.2 s
  sleep (`PR126.13`); plus a comment, abbreviations across the codebase and two
  access levels (`PR126.5`, `14`, `15`). `PR126.3`, `8`, `9`, `11`, `12` are
  recorded as not fixed and `PR126.10` as a false positive, with their reasons.
- [2026-10-27-pr127-review-findings.md](2026-10-27-pr127-review-findings.md) —
  `/code-review xhigh` on PR #127 (`feature/sidebar-filter-text-tokens`, the
  sidebar filter text tokens proposal) @ `744395d1`, IDs `PR127.<N>`. Fifteen
  findings, none blocking. Fixed with a failing-first test each: comparisons
  that followed the user's language, so a Mac in Turkish missed `UIView` for
  `uiview` (`PR127.5`, confirmed in a child process; the specialization type
  picker had the same flaw since May); the object list dropping its filter on
  every reload — after each batch of background indexing — while the field
  kept showing it (`PR127.9`, there since the first object list); a Filter
  Mode change that never filtered again (`PR127.2`, broken since February by
  an equality guard); typed token syntax fuzzy-matched under a Filter Mode
  (`PR127.3`); a Contains value starting with `!` inverting when edited
  (`PR127.4`); a lone `*` emptying the list mid-typing (`PR127.7`); and commas
  ending tokens in the Find results, which filter code (`PR127.8`). `PR127.1`
  — text being typed turned into a token by a menu action — is a **false
  positive**, shown by a test that now pins it. `PR127.6`, `10`, `12`, `14`,
  `15` are recorded as not fixed; `PR127.11`, an AppKitPlus API for recent
  filters, is deferred to a change of its own.
- [2026-11-16-codebase-audit-findings.md](2026-11-16-codebase-audit-findings.md) —
  adjudications from the first codebase audit of `next` @ `0a0003b8` (the full
  report is `Reviews/CodebaseAudits/CodebaseAudit20261116.md`). `CA.11`, the
  object list's load that cannot be withdrawn from the serving process once the
  sidebar stops listening (the old M6.1), is left until `ObjectsInImageCommand`
  can be withdrawn from peers that know `cancelRequest`. `CA.28` (cross-reference
  navigation locating declarations with the unmerged Generation Options; the
  member search reads none of the fields merging changes) and `CA.29` (a file
  engine finds the image of an Objective-C class by name but not of a protocol,
  which no image exports) are false positives. Five more findings,
  IDs `CA.31`–`CA.35`, confirmed as not to be fixed: the seven process
  liveness checks (the `EPERM` divergence is intended), the per-module
  `Then.swift` copies, `BatchExportingState`'s writable `@RxObserved`
  properties, the Catalyst helper's hand-written `Logger` (a shell links no
  package), and the ViewModels that live in the app target.
- [2026-11-20-wrapping-label-width-findings.md](2026-11-20-wrapping-label-width-findings.md) —
  sweep after the Load Frameworks diagnosis sheet grew wider than its window
  (a wrapping label with `preferredMaxLayoutWidth` 0 asks for its whole text on
  one line, above the priority a window keeps its size at). Three findings, all
  on `next` before that feature and left unfixed by the user's decision:
  `WL.1` the Specialization sheet's status label (same mechanism), `WL.2` the
  image page's path label (unverified), `WL.3` five wrapping labels that may
  show only their first line (unverified).
- [2026-11-21-editor-start-page-review-findings.md](2026-11-21-editor-start-page-review-findings.md) —
  `/code-review medium` of `feature/editor-start-page` (the empty editor pane's
  start page). Six findings, all in code new on that branch: `SP.1` Return
  opened a result of an earlier query and `SP.2` Return was dropped while the
  first search read its catalog (both fixed with regression tests), `SP.3` keys
  typed on the page's background (fixed), `SP.4` the row icon's slot (fixed);
  `SP.5` a catalog kept for the whole search misses images indexed meanwhile
  and `SP.6` the field's text through a relay rather than an rx accessor, both
  left as they are with the reasons recorded. A second pass over the fixes
  added `SP.7` (a waiting Return fired for text typed after it; fixed) and
  `SP.8` (arrow keys moved through the older results while waiting; left).
  The review of the later step that gave ⇧⌘O the start page's search added
  `SP.9` (closing the bar left the term being answered to read a new catalog),
  `SP.10` (an answer from the engine the window left came out as the new
  one's) and `SP.11` (an empty catalog read before the image tree was kept),
  all fixed with regression tests, and `SP.12` (the page and the bar each read
  a catalog) and `SP.13` (the bar's per-term check has no test), both left.
  Reviewing those fixes and the removal of the sidebar's own Open Quickly added
  `SP.14` (keystrokes before the image tree each started a read; fixed),
  `SP.15` (two of the new tests passed without the checks they named; one
  covered, the engine check left untested) and `SP.16` (the `.notLoaded`
  outcome's clearing lost its test; covered again). The review of the step that
  made the recent list follow the sidebar added `SP.17` (an image filed before
  a simulator engine learned its root path listed twice; fixed), `SP.18` (the
  focus stays on an emptied, hidden list; left), `SP.19` (an intermediate list
  during an engine switch, never drawn; left), `SP.20` (an object without an
  image path; guarded) and `SP.21` (test gaps; covered); the re-review added
  `SP.22` (the first fix for `SP.17` respelled every entry, stacking roots on
  engines that share a key; replaced by folding only the image's other
  spelling) and `SP.23` (paths outside the simulator root; Core's canonical
  form, left).
- [2026-12-06-github-wiki-user-manual-review-findings.md](2026-12-06-github-wiki-user-manual-review-findings.md) —
  multi-round self-review of `feature/github-wiki-user-manual` (the English
  user manual in `Documentations/Wiki/` and the workflow that publishes it to
  the GitHub Wiki). Round 1: `GW.1` (proposal index status; fixed), `GW.2`
  (false positives of the link check; left), `GW.3` (manual runs from other
  branches; the job now runs on `next` only) and `GW.4` (anchors not checked;
  left). Round 2: `GW.5` (two emphasis phrases in bold; now italic) and `GW.6`
  (the proposal still promised a C++ export switch; corrected). Round 3:
  `GW.7` (the wiki rule sat past the 64 KiB Codex reads of `AGENTS.md`; moved
  to the top) and `GW.8` (the 200-root cap of call queries by name; documented).
- [2026-12-06-release-3-0-0-vm-findings.md](2026-12-06-release-3-0-0-vm-findings.md) —
  checks of the 3.0.0 release build in macOS 15.5 and 26.6.2 virtual machines.
  `R3.1` (the embedded `runtime-viewer-cli` stopped at launch on macOS 15 for
  want of `libswiftCompatibilitySpan.dylib`; fixed, and `ArchiveScript.sh`
  now checks every embedded binary's run paths), `R3.2` (both injection
  payloads lack the same library, so injecting on macOS 15 and earlier, and
  into simulators before iOS 26, most likely fails; deferred to 3.0.1),
  `R3.3` (with the app answering, CLI commands without `--image` find no
  image; deferred), `R3.4` (the toolbar's source name truncated on macOS
  15; for the user to judge) and `R3.5` (the Mac Catalyst service crashed on
  macOS 15 when swift-demangling's macOS 26 check came out true in a Catalyst
  process; worked around at plugin load).
- [2026-12-07-sidebar-outline-refresh-review-findings.md](2026-12-07-sidebar-outline-refresh-review-findings.md) —
  multi-round self-review of `feature/sidebar-outline-performance` (proposal
  `sidebar-outline-refresh-performance`: `StatefulOutlineView` reuses the
  cells on screen across a reload and expands rows in one update; the
  sectioned object list reloads once per filtered list). `SO.1`–`SO.4` from
  the first round, all fixed: the proposal's web page out of date, comments
  that did not match the code, a contract test for the sections adapter, and
  the autosave restore tested in both orders. `SO.5`–`SO.8` from the second
  round: one false positive (rows under a row collapsed while filtering), kept
  as two guard tests; two wording fixes and a second sections-adapter contract
  test. `SO.9`–`SO.10` from the third, clean round: a wording fix, and a
  suspected false positive (cells lost on reused row views) kept as a guard test.
- [2026-12-09-sidebar-smart-folder-expansion-review-findings.md](2026-12-09-sidebar-smart-folder-expansion-review-findings.md) —
  multi-round self-review of `feature/sidebar-smart-folder-expansion` (proposal
  `sidebar-smart-folder-expansion`: a double-click on a folder of the image list
  expands it by what it is, a plain folder one level and a bundle down to its
  binaries; Sidebar Max Expansion Depth removed). `SE.1`–`SE.5` from the first
  round, all fixed. `SE.6`–`SE.9` from the second: three fixed (two places the
  first fix missed, a test that now counts row updates, a comment), and one not
  fixed (computing the rows to expand before a collapse). `SE.10`–`SE.13` from
  the third and last round: three fixed (the mutation check recorded, the
  per-level count test told apart from a per-item one, bundle-named roots
  covered) without a further round, and one not fixed (folders that only look
  like bundles, such as toolchains, expand all the way).
- [2026-12-08-corpus-first-search-indexing-review-findings.md](2026-12-08-corpus-first-search-indexing-review-findings.md) —
  self-review of `feature/corpus-first-search-indexing` (proposal
  `corpus-first-search-indexing`). `CF.1`–`CF.2` from the first round, fixed
  with regression tests: a Recursive Always Index root read back instead of
  indexed, and a search batch releasing an index an index batch kept.
  `CF.3`–`CF.4` not fixed: a Report row that may show an image in two groups,
  and sections built on demand across images that a later preparation may
  release and rebuild. `CF.5`–`CF.9` from the second round, all fixed: a handed-over
  image losing its index, a borrower's search batches not dispatched again after a
  transformer change, foreground requests recorded too late, and two wording fixes.
  `CF.10`–`CF.13` from the third and last round: two fixed (a search batch of failed
  items only, roots kept indexed left out of the transformer rebuild), two not.
- [2026-12-09-debug-concurrency-thunk-deployment-floor-review-findings.md](2026-12-09-debug-concurrency-thunk-deployment-floor-review-findings.md) —
  self-review of `fix/background-indexing-task-dealloc-crash` (proposal
  `debug-concurrency-thunk-deployment-floor`). `DT.1`–`DT.6` from the first round: four fixed (the
  thunk check skips unoptimized builds, fails when nm cannot read an object, keeps paths with spaces
  whole; tvOS 18.0 joins the Debug floor), two not (IssueReporting's own -Onone thunks for
  `TaskLocal.withValue`, which a floor would break its importers for; the native and Tuist settings in
  two pushed commits).
  `DT.7`–`DT.10` from the second round, all handled: documents brought in line with tvOS and the
  check, the web page regenerated, the check reading the link file lists so stale objects of deleted
  sources cannot trip it, and the floor's lines documented as setting rather than raising a value.
  `DT.11`–`DT.14` from the third and last round: three fixed (the proposal's check description, the
  jailbroken payload named, the Release evidence), one not (a whole deleted target left in a `Check-*`
  directory, which the guide says to delete).
- [2026-12-10-index-memory-slimming-review-findings.md](2026-12-10-index-memory-slimming-review-findings.md) —
  multi-round self-review of proposal `0127-index-memory-slimming` across the five
  repositories' `feature/index-memory-slimming` branches. `IM.1`–`IM.10` from the first
  round: seven fixed (a 32-bit trap in MachOKitExtensions' symbol offset table, image-mode
  tests in MachOObjCSection comparing classes the Swift runtime may rewrite between reads,
  and wording), three not fixed in MachOObjCSection and recorded in its adjudications.
  `IM.11`–`IM.23` from the second round: wording across the five repositories, a test
  pinning that renderings use their session, a pointer kept inside its closure, and the idle
  session's release closure; three not fixed. `IM.24` onwards from the third and last round.
- [2026-12-13-ios-tabs-history-review-findings.md](2026-12-13-ios-tabs-history-review-findings.md) —
  multi-round self-review of proposal `0128-ios-tabs-history-and-content-jumps` (the iOS family's
  tabs, history and content jumps) on `feature/ios-tabs-history-and-content-jumps`. `TH.1`–`TH.6` from
  the first round, all fixed: the content column brought forward for a new tab and a tab switch, a
  collapsed sidebar's Generated Interface starting the tab over, the top page rebuilt on an explicit
  opening, a sync when the split view expands (no reproduction test: no iOS test target), and wording.
  `TH.7`–`TH.9` from the second round: the content column waits for a running transition before it
  changes its stack (the UIKit timing untested without a simulator), the proposal's wording, and a
  report-delay race not fixed (no input lands in it). `TH.10`–`TH.11` from the third and last round:
  the completion handler no longer waits for the transition that has just ended (unreviewed, untested
  without a simulator), and a two-handed race during a swipe back not fixed.
- [2026-12-13-c-imported-type-filter-review-findings.md](2026-12-13-c-imported-type-filter-review-findings.md) —
  multi-round self-review of `feature/c-imported-type-filter` (proposal
  `c-imported-type-filter`: Swift types imported from C carry `isCImported`, which the
  Filter Scope's Imported from C row filters by; an image's own extensions and
  conformances of them are listed as entries of their own). `CT.1`–`CT.6` from the first
  round: five fixed (two documents that still described the folding, a test name in the
  proposal, the web page, a repeated check, a Core Foundation type test), one suspected
  false positive not fixed (Objective-C category conformances printed twice).
  `CT.7`–`CT.13` from the second round, all fixed: the new flag added to the shipped-bit
  table and the module map, the proposal's evidence and wording, the spelling tests'
  fixture and a check within one interface, and a sentence of the walkthrough.
  `CT.14`–`CT.16` from the third and last round: the proposal index fixed; the module
  map's line numbers left to its own reconciliation; and the command-line tool and MCP no
  longer reaching an image's own extensions of a C-imported type by name, fixed as the user
  chose by answering for every Swift extension and conformance entry of the name (unreviewed).
- [2026-12-14-ios-editor-tab-strip-review-findings.md](2026-12-14-ios-editor-tab-strip-review-findings.md) —
  multi-round self-review of proposal `0131-ios-editor-tab-strip` (the iOS family's tab strip under the
  content page's navigation bar) on `feature/ios-editor-tab-strip`. `TS.1`–`TS.12` from the first round:
  the strip kept inside the safe area, a drag reordered by the strip itself on drop, the unused width
  helpers removed, the tab keyboard commands made to keep the split view's own and to stay off while
  the settings are presented, and the proposal's test names and signatures put right. `TS.13`–`TS.17`
  from the second: the descriptions of the collapsed split view and of a drag made to match the code,
  the nesting measured again on iOS 26.5 (iOS 18–25 left unverified), and the pages' safe area set
  again on every layout. `TS.18`–`TS.22` from the third and last round (unreviewed): the single-tab
  test made to catch a missing guard, two members made private, image tabs drawn in their kind's
  colour, Dynamic Type capped on the strip, two descriptions of the nesting brought up to date.
- [2026-12-14-ios-sidebar-navigators-review-findings.md](2026-12-14-ios-sidebar-navigators-review-findings.md) —
  multi-round self-review of proposal `0132-ios-sidebar-navigators` (the iOS family's bookmarks, Find
  and Report navigators) on `feature/ios-sidebar-navigators`. `SN.1`–`SN.10` from the first round: a
  Find hit clicked again in one column brought forward again, a Report row's Cancel button kept current
  with its work, the scope chooser's rows and the Report's disclosures following their models, the
  navigator switcher keeping its activity mark, a recent query with patterns run again as it was, and
  the proposal brought in line with what was built. `SN.11`–`SN.24` from the second: the object
  bookmarks made one flat list in stored order with No Bookmarks when empty, the Report's openings
  carried out once and its Cancel button kept under a finger, Find's disclosures following their
  children, the background before iOS 26, an iPad told apart by its model, the settings footers
  written for each platform, and closures and access levels put to the project's rules. `SN.25`–`SN.31`
  from the third and last round (unreviewed): the empty states shown the first time a page opens, the
  recent queries opened in place, the outlines' rows configured again in place instead of through a
  flat snapshot, the accent following the tint, and the proposal's interfaces brought up to date.
- [2026-12-15-retire-pre-releases-review-findings.md](2026-12-15-retire-pre-releases-review-findings.md) —
  multi-round self-review of proposal `0130-delete-pre-releases-on-stable-release` (a stable
  release deletes its own pre-releases' GitHub Releases and appcast items, keeping the tags).
  `RP.1`–`RP.6` from the first round: four fixed (deleting the GitHub Releases only once the
  run has put the appcast on main, after a local release had deleted them while the live feed
  still offered one; the proposal page; the proposal's companion document; gh's stdin
  detached), two not (the GitHub Pages rebuild window; the wiki page and the script in
  separate commits of one merge). `RP.7`–`RP.10` from the second round, all fixed: a check of
  how the run decides the appcast is on main, and wording. `RP.11` from the third and last
  round, not fixed by design: `--dry-run` lists the deletions even for a local release.
- [2026-12-15-objc-struct-field-names-review-findings.md](2026-12-15-objc-struct-field-names-review-findings.md) —
  multi-round self-review of `feature/objc-struct-field-names-from-shared-cache` in RuntimeViewer and
  MachOObjCSection (proposal `objc-struct-field-names-from-shared-cache`: a struct or union whose own
  image names no field borrows the names the instance variables of the whole dyld shared cache give
  its tag and layout). `SF.1`–`SF.6` from the first round: three fixed (the acceptance test's checks,
  with ambiguity verified in the library on real Foundation; the proposal index; step 4's evidence),
  three not fixed (a log line without a count, a cancelled first corpus build waiting for the
  harvest, the harvest unmeasured on iOS). `SF.7`–`SF.10` from the second round, after the harvest
  became serial, started by the first section build and shared per cache within a process: three
  fixed (the acceptance child's report written line by line, two stale documents), one not fixed
  (each factory lists the cache's images once, under a hundredth of a second). `SF.11`–`SF.13` from
  the third and last round: the proposal's evidence and follow-ups fixed (unreviewed), and two opt-in
  acceptance tests that now count the harvest left as a follow-up.
- [2026-12-15-cross-references-official-builds-only-review-findings.md](2026-12-15-cross-references-official-builds-only-review-findings.md) —
  multi-round self-review of `feature/cross-references-official-builds-only` (proposal
  `cross-references-official-builds-only`: cross references come from the private
  swift-disassembler package behind the `SwiftDisassembler` trait, which only the official
  workspaces turn on; a build from `RuntimeViewer.xcworkspace` hides every cross-reference
  entry). `XO.1`–`XO.4` from the first round: the user manual and the CLI plugin skill
  updated in a commit of their own, not fixed (rewriting the pushed branch needs a force
  push; the branch merges into `next` as one merge); help and MCP tool descriptions still
  naming `swift-section`'s removed subcommands, the Indexing settings footer mentioning
  cross references in an open-source build, and the proposal's change map, all fixed.
  `XO.5`–`XO.11` from the second round: wording that still claimed RV's text matches
  swift-disassembler's own command line, the proposal's record of the first round's fixes, a
  lock-file test stricter than UpdatePackagesScript.sh keeps, the error message quoted in the
  manual, the switch package's test covering one trait of four, and the Troubleshooting entry
  forgetting SourceEditor, all fixed; recent queries of a hidden mode still counting toward the
  limit, not fixed. `XO.12`–`XO.16` from the third and last round, all fixed and unreviewed:
  the manual saying a self-built app's settings carry over to a release, the README not
  mentioning signing, RunScript.sh falling back to the open-source workspace whenever GitHub
  is unreachable, two test names in the proposal, and MCPService suspending before it records
  its transport.
- [2026-12-17-cplusplus-records-review-findings.md](2026-12-17-cplusplus-records-review-findings.md) —
  multi-round self-review of `feature/cplusplus-records-from-objc-encodings` in RuntimeViewer and
  MachOObjCSection (proposal `cplusplus-records-from-objc-encodings`: the C++ records of Objective-C
  type encodings move from the C list into the C++ list wherever C++ objects are listed). `CR.1`–`CR.3`
  from the first round: two fixed (answers that changed with which sections existed, kept stale by the
  interface cache; a test name in the proposal that did not exist), one not fixed (tests that pin
  macOS 27.2's cache contents, with no counterexample on macOS 26). `CR.4`–`CR.6` from the second round:
  a claim order that no encoding can make ambiguous (a false positive), a C union merged into a
  polymorphic class by name printing as `union … : Base` (not fixed, no real case), and an app test
  pinned to one record's name (fixed). `CR.7`–`CR.10` from the third and last round: three fixed and
  unreviewed (C records opened from Open Quickly, bookmarks or Find showing the C++ page under a C tab,
  so only link resolution asks for C++ now; a comment's reason; the rule moved out of the oversized root
  `AGENTS.md`), one not fixed (a borrowing engine building a borrowed image's Objective-C section for a
  base class page).
- [2026-12-18-sidebar-scrolling-new-row-cost-review-findings.md](2026-12-18-sidebar-scrolling-new-row-cost-review-findings.md) —
  multi-round self-review of `feature/sidebar-scroll-performance` (proposal `sidebar-scrolling-new-row-cost`:
  the runtime object row laid out by frame and bound without Rx, and the main window's key view loop
  recalculated on demand, so that dragging a long list's scroller knob stops dropping frames).
  `SS.1`–`SS.8` from the first round: seven fixed (an index row, missing evidence, a test for the key view
  loop switch, a `guard let self`, the benchmark's cell copies observing stale rows, the main-thread
  contract written down, the measurement tool starting twice), one not fixed (the tag click path, which
  lives in the app target that no test links). `SS.9`–`SS.16` from the second round, all fixed: the manual
  checks gathered into the checkpoint, the steps' evidence and test names, `hierarchy {}`, the minimum height
  kept inside the insets as before, line heights pinned across weights, a log category's place, and the
  lifecycle controller list. `SS.17`–`SS.19` from the third and last round, fixed and not reviewed again:
  test names in the proposal, frame origins rounded to whole points, a page count in `AGENTS.md`.
- [2026-12-21-kernelcache-support-review-findings.md](2026-12-21-kernelcache-support-review-findings.md) —
  three-round independent self-review of `feature/kernelcache-support` (proposal `kernelcache-support`:
  official-build Apple KernelCache and non-RTTI kernel C++ browsing behind the independent
  `MachOKernelCache` trait, **My Mac (Kernel)** on-demand system source, `.kext` auto-pairing,
  cross-kext C++ navigation, and CLI v7 C++ support). `KC.1`–`KC.12` from round 1 (11 fixed and
  verified in round 2; `KC.6` deferred to upstream `MachOKit` `next` and `MachOKitExtensions 3.9.0`
  release approval, confirmed by rounds 2 and 3); `KC.13`–`KC.22` from round 2 (all 10 fixed and
  verified in round 3: localized `RuntimeFileError.unreadableContent` for encrypted/corrupt containers,
  strict-weak-ordering bundle comparator, `.cPlusPlus(.class)` relationship guard, exploratory cache
  eviction and non-host `KernelCache` `deinit` cleanup, one-top-level-type split, Wiki/README/proposal
  sync, and neutral `dependencyCacheUnavailable` wording); `KC.23`–`KC.29` from the third and final
  round, all fixed with regression tests and not re-reviewed (non-kernel CLI C++ execution tests and
  kernel `search`/`relationships`, immediate open-source `--source kernel` failure without waiting out
  startup grace period, `Show in Finder` leading-slash guard, `runtimeImageDisplayName` in Naming Word
  Cloud and MCP, non-tautological `.kext` ancestor assertion, MCP/CLI `MachOKernelCache` trait
  forwarding tests, and remaining script/error copy).
- [2026-12-22-exclave-support-review-findings.md](2026-12-22-exclave-support-review-findings.md) —
  three-round independent self-review of `feature/exclave-support` (proposal `exclave-support`:
  official-build Apple Exclaves `ExclaveCore` bundle and `ExclaveKit` shared cache browsing behind the
  independent `MachOExclaveKit` trait, `SYSTEM`/`APP` two-level compartment trees, offline ExclaveKit
  DerivedData persistence and framework pairing, **My Mac (ExclaveKit)** on-demand system source, and
  CLI v8 `--source exclavekit`). All 19 findings across three rounds were fixed with red-before-green
  regression tests and verified on Ultra in both official and open-source configurations: `EX.1`–`EX.9`
  in round 1 (`RuntimeImageNode.preservesChildOrder`/`displayOrderedChildren`, virtual group
  `explicitPath` + Jump Bar leading-slash guard, host/offline ExclaveKit pairing, `OfficialBuildWorkspaceTests`
  upgraded to enforce all three private packages closing `KC.6`, proposal `.md`/`.html`/`README` sync,
  real-firmware test cleanup, FIFO `.isRegularFileKey` guard, and off-main-actor default cache lookup);
  `EX.10`–`EX.15` in round 2 (zero main-actor disk I/O in `RuntimeFileDependencyCaches.choices`,
  `DocumentController.openPanelMessage` narrowed to `private`, Wiki/Guide sync for sibling ExclaveKit
  cache menu item, malformed `IM4P(excl)` `unreadableContent` errors, dotted compartment names in
  `runtimeImageDisplayName`, and proposal signature/evidence sync); `EX.16`–`EX.19` in the third and
  final round, fixed and verified without a fourth review (accurate off-main sibling cache memory across
  `S -> R -> None` switches and reopens, `FileSettingsView.dependencyCachesFooterText` and
  `RuntimeExclaveKit.looksLikeExclaveCoreBundleHeader(_:)` narrowed to `private`, and proposal
  `RuntimeBookmarkScope` filter + test count sync).
- [2026-12-22-kernelcache-plugin-kext-groups-review-findings.md](2026-12-22-kernelcache-plugin-kext-groups-review-findings.md) —
  the self-review of grouping a kernelcache's plug-in kexts under their host (proposal
  `kernelcache-plugin-kext-groups`), RuntimeViewer and MachOKernelCache together. `KPG.1`–`KPG.5` in
  the first round, all fixed: a damaged `__PRELINK_INFO,__info` size that trapped before its bounds
  were checked, a test count in the proposal's evidence, a host kext named like an image, batch
  export's full path search missing the kexts in a host, and a settled entry (`KC.14`) naming a test
  that moved. `KPG.6`–`KPG.9` in the second, all fixed: a lone unpacked kernel listed by its whole
  path, the manual's page on batch export, anchored expressions the fix of `KPG.4` had stopped
  matching, and a method's name in the proposal. `KPG.10` in the third corrected the proposal, and
  `KPG.11` — two images that go by paths with one last component — is not fixed: a kernelcache names
  its images by bundle identifier.
- [2026-12-23-idekit-window-shell-review-findings.md](2026-12-23-idekit-window-shell-review-findings.md) —
  self-review of taking the window's shell from IDEKit (proposal `idekit-window-shell`). `IWS.1`–`IWS.7`
  in the first round: the proposal misdescribed the title's progress ring and left out a change of the
  switcher's icons before macOS 26, a test compared less than before, and two files trailed the change.
  `IWS.4` — the dependency cache page listing what was there when the list opened — is not fixed.
  `IWS.8`–`IWS.11` in the second, all fixed, the first in IDEKit `0.1.2`: filter fields that filtered at
  every key instead of after a pause, a Tuist test scheme that did not build, and two gaps in the documents.
  `IWS.12`–`IWS.18` in the third: documents that trailed the change; `IWS.15` — no test notices the app
  leaving out the picker's accessibility name — and `IWS.18` — the direction of an iOS page's animation,
  not looked at yet — are left as they are.
- [2026-12-25-filter-scope-global-review-findings.md](2026-12-25-filter-scope-global-review-findings.md) —
  self-review of the global Filter Scope and the images' overrides of it (proposal
  `filter-scope-global`). `FSG.1`–`FSG.6` in the first round, all fixed: a second build on the same
  settings file migrated the old scopes again, and the popover had no row for an overridden language
  group the image carries nothing of. `FSG.7`–`FSG.11` in the second, all fixed: ticking a language
  group went by kinds the popover does not show. `FSG.12` and `FSG.13` in the third, fixed and not
  reviewed again: a revert button that could end up at the far end of its row, and a gap in the
  proposal. `FSG.14`, found by the user on screen, fixed: the popover kept the height of the rows it had
  hidden, because a view controller's view never measures smaller once `preferredContentSize` is set.
- [2026-12-25-kernel-cplusplus-names-review-findings.md](2026-12-25-kernel-cplusplus-names-review-findings.md) —
  self-review of naming a kernel's C++ functions from the Kernel Debug Kit and from a table of this Mac's
  kernel (proposal `kernel-cplusplus-names`), over RuntimeViewer, MachOKernelCache and MachOKitExtensions.
  `KCN.1`–`KCN.10` in the first round, fixed but for one half of `KCN.2`: a table that could not be read is
  not asked for again in the same process, since every image asks. `KCN.11`–`KCN.20` in the second: a fix of
  the first round that dropped 80 names, a truncated debug kit that crashed the process, and `KCN.20`, a
  lock file committed with private packages' pins. `KCN.21`–`KCN.23` in the third and `KCN.25`, found while
  measuring, are fixed and not reviewed again.
- [2026-12-28-v3.1.0-release-findings.md](2026-12-28-v3.1.0-release-findings.md) —
  three minor issues found while releasing 3.1.0, all in it and none fixed: `R310.1`, the command line's
  `callers --image` refusing an image that is mapped but not indexed; `R310.2`, a type whose first export has a
  line the second lacks; `R310.3`, an export that failed to write leaving only Cancel.
