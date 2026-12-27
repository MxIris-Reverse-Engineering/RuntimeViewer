# Sparkle Release Runbook

This file documents the release process, EdDSA key management, and emergency
recovery for RuntimeViewer's Sparkle-based auto-updates. For the high-level
architecture and design rationale, see
`Documentations/Plans/2026-04-21-sparkle-integration-design.md`.

## Release cadence

A public release is cut by pushing an annotated git tag matching:

- `v<MAJOR>.<MINOR>.<PATCH>` — stable release.
- `v<MAJOR>.<MINOR>.<PATCH>-RC.<N>` / `-beta.<N>` / `-alpha.<N>` — pre-release.

`ArchiveScript.sh` (and the `release.yml` workflow) infer the Sparkle channel
from the tag: anything matching `*-RC*|*-beta*|*-alpha*` goes into the `beta`
channel, everything else goes into `stable`. Pass `--channel` explicitly to
override. Pre-releases are only offered to clients that opt in via
**Settings → Updates → Include pre-release versions**; stable releases go to
all users.

**A stable release retires its own pre-releases.** Publishing `vX.Y.Z`
(`ArchiveScript.sh` with a tag of exactly that form) removes every
`vX.Y.Z-*` pre-release from the feed and from GitHub:

- `--update-appcast` drops the `<item>`s downloaded from
  `…/releases/download/vX.Y.Z-…/` in the same update that adds the stable
  item, so they leave `main` together with the stable item's arrival (on CI,
  through the same pull request).
- `--upload-to-github` deletes the GitHub Releases marked pre-release whose
  tag starts with `vX.Y.Z-`, with their assets (zip, dSYMs, iOS Simulator
  app), as the run's last step — **only once the run has put the appcast on
  `main`**, which a tag-triggered CI run does through its pull request. Until
  the feed on `main` carries the stable item it still offers the newest
  pre-release to the beta channel, and deleting that Release would leave those
  clients a download that is gone. Their **tags stay**, and so do their notes
  in `Changelogs/`. A failure to list or delete them only warns (a GitHub
  Actions annotation on CI), since the stable release has already shipped;
  delete what is left with `gh release delete <tag> --yes`.
- **A local release deletes nothing** and warns instead: its appcast goes to
  the branch the run is on, not to `main`. Once `main`'s `docs/appcast.xml`
  carries the stable item, delete the pre-releases with the command under
  *Recovering when CI publishes but the appcast push fails*.

Nothing a client is offered changes once the stable item is live: a
pre-release was archived before its stable release, so its build number is
lower, and Sparkle offers only the highest. Between the pull request's merge
and GitHub Pages serving the rebuilt feed, a beta-channel client
that checks may still be offered the newest pre-release and fail to download
it; its next check offers the stable release. Pre-releases of other versions —
the next version's, or those of a version that never shipped — are left alone;
delete the latter by hand if they are no longer wanted.

Release notes live at `Changelogs/<tag>.md` and are picked up automatically by
`release.yml` when that file exists.

## Pre-flight: the helper daemon protocol version

`RuntimeViewerServiceVersion` in
`RuntimeViewerCore/Sources/RuntimeViewerCommunication/HelperService/RuntimeViewerMachService.swift`
is the **only** signal that makes an installed client replace its privileged
helper. `HelperServiceManager.checkServiceVersionAndReinstallIfNeeded()`
compares the running daemon's reported version against this constant on every
launch and reinstalls only on a mismatch. A new app build ships a new daemon
binary, but nothing installs it while the version string is unchanged.

So before cutting any release, diff the daemon-side sources against the commit
that last bumped the constant, and bump it (minor, e.g. `1.4.0` → `1.5.0`)
whenever anything there changed:

```bash
# -G, not -S: bumping the value leaves the number of occurrences unchanged, so
# a pickaxe search walks straight past every bump commit to the one that
# introduced the constant. -G also stops at a commit that only moved the
# constant to another file, so take the first commit whose value differs from
# its parent's. The search covers the whole module because the file has moved.
service_version_at() {
    git grep -h -o -E 'RuntimeViewerServiceVersion: String = "[^"]+"' "$1" \
        -- RuntimeViewerCore/Sources/RuntimeViewerCommunication
}
LAST_BUMP=$(git log --format=%H -G'RuntimeViewerServiceVersion: String = ' \
        -- RuntimeViewerCore/Sources/RuntimeViewerCommunication |
    while read -r commit; do
        if [ "$(service_version_at "$commit")" != "$(service_version_at "$commit^")" ]; then
            echo "$commit"
            break
        fi
    done)

# The daemon's entry point moved from RuntimeViewerPackages to RuntimeViewerCore;
# both paths stay listed so a last bump from before the move shows it as a
# rename with no changed lines rather than as a new file.
git diff --stat "$LAST_BUMP"..HEAD -- \
    RuntimeViewerCore/Sources/RuntimeViewerCommunication \
    RuntimeViewerCore/Sources/RuntimeViewerService \
    RuntimeViewerPackages/Sources/RuntimeViewerService \
    RuntimeViewerUsingAppKit/com.JH.RuntimeViewerService \
    RuntimeViewerServer
```

Ignore `Package.resolved` churn in that output; judge on source files. The
daemon's own dependencies are the exception: it links swift-helper-service (the
server and its services), swift-injection-peer (the injected-endpoint
registry), MachInjector and SwiftyXPC, so a new version of any of them changes
the daemon even when no source file above moved, and that diff does not show
it. Compare their pins in the Distribution workspace, which is what release
archives resolve; any difference between the two lists is a daemon change:

```bash
for revision in "$LAST_BUMP" HEAD; do
    echo "== $revision"
    git show "${revision}:RuntimeViewer-Distribution.xcworkspace/xcshareddata/swiftpm/Package.resolved" \
        | grep -A5 -E '"identity" : "(swift-helper-service|swift-injection-peer|machinjector|swiftyxpc)"' \
        | grep -E '"(identity|version|revision)"'
done
```

`1.9.0` is a bump this check would have asked for three times over. SwiftyXPC
went from 0.5.104 to 0.5.105 in `v3.0.0-beta.5` and MachInjector from 0.5.1 to
0.6.1 in `v3.0.0-beta.7`, both shipped with the constant still at `1.8.0`; then
swift-helper-service 0.4.0 made the daemon check a payload's architecture and
signature before injecting, in a commit whose daemon-side source changes were
comments only.

Getting this wrong fails silently in the worst direction: the release notes
describe a daemon-side fix, the build genuinely contains it, and no installed
client ever runs it. `v2.1.0-RC.3` shipped exactly that way — the injection
routing moved into the daemon while the constant stayed at `1.4.0`, so every RC
user kept running the old helper until `v2.1.0` bumped it to `1.5.0`.

Nothing enforces this, unlike `MARKETING_VERSION`, which `ArchiveScript.sh`
verifies against `--version-tag`. It is a manual check.

## Local release (manual)

Substitute the version tag in the example below for whichever release you are
cutting (e.g. `v2.0.0-RC.4`, `v2.0.0`, `v2.1.0`).

```bash
./ArchiveScript.sh --version-tag v2.0.0 \
                   --release-notes Changelogs/v2.0.0.md \
                   --update-appcast --upload-to-github --commit-push
```

A local stable release leaves its pre-releases on GitHub, since the appcast it
commits goes to the current branch rather than `main`; delete them once `main`
serves the stable item (see *Release cadence*).

Drop `--upload-to-github` and `--commit-push` (and optionally `--update-appcast`)
for a local dry-run that only produces the signed, notarized
`RuntimeViewer-macOS.zip` and its `RuntimeViewer-macOS-dSYMs.zip` at the
repository root (the archive itself is under `Products/Archives/`). Useful flags
for iteration:

- `--channel beta` — force a pre-release channel (otherwise inferred).
- `--skip-notarization` — skip the Apple notarization round-trip (dry-run only;
  must NOT be used for the actual release).
- `--skip-open-finder` — don't open Finder to the output on success.
- `--derived-data <dir>` — build in a DerivedData of your own instead of the
  shared `/Volumes/DerivedData/RuntimeViewer/Archive` (`./DerivedData` when
  that volume is absent), so a rehearsal does not share a build with another
  run of the script.
- `--ed-key-file <path>` — sign with an explicit PEM instead of the login
  Keychain; used by CI.

Run `./ArchiveScript.sh --help` for the full list.

## CI release (automatic)

Push an annotated `v*` tag, or dispatch the workflow manually:

```bash
gh workflow run release.yml -f tag=v2.0.0                           # stable, channel inferred
gh workflow run release.yml -f tag=v2.0.0-RC.4 -f channel=beta
gh workflow run release.yml -f tag=v2.0.0 -f create_release=false   # build only
```

CI watches `.github/workflows/release.yml`; it writes the
`SPARKLE_PRIVATE_KEY` secret to a tempfile and passes
`--ed-key-file` to `ArchiveScript.sh`. Tag pushes always create/upload the
GitHub Release and commit the updated `docs/appcast.xml` back to `main`; a
stable tag also retires its pre-releases (see *Release cadence*).

**After the appcast pull request has merged, merge `main` into `next`**
(`git fetch origin && git switch next && git merge origin/main`). Releases are
tagged on `next`: the next release appends its entry to `next`'s copy of
`docs/appcast.xml`, and that file then replaces `main`'s, so a `next` that lacks
the previous release's appcast commit drops that release from the live feed.

**After a stable release (`vX.Y.Z`), also merge `next` into `main`** at the
release's tag, through a pull request (`main`'s ruleset rejects direct pushes):
`main` carries the code of the latest stable release, so the repository's front
page and the agent plugin's marketplace match what users run. Pre-releases are
not merged into `main`.

Things that bite when dispatching by hand:

- **`gh workflow run` uses the workflow file from `--ref`, which defaults to
  `main`.** Releases are cut from `next`, whose `release.yml` can be newer than
  `main`'s copy (the last stable release's), so pass `--ref next`.
- **A dry run from a branch** builds, signs and notarizes without publishing:

  ```bash
  gh workflow run release.yml --ref next \
      -f tag=v3.0.0-beta.5 -f ref=next -f create_release=false
  ```

  Never combine a branch `ref` with `create_release=true`. `gh release create`
  is not given `--target`, so a tag that does not exist yet is created on the
  default branch; and a branch checkout is not a detached HEAD, so the appcast
  commit is pushed to that branch instead of going to `main` through a pull
  request. Publish from a pushed tag.
- **Releases run on the maintainer's Mac Studio Ultra**, a self-hosted runner
  (`JHs-Mac-Studio-Ultra`) registered to this repository with the single label
  `rv-release`, which only `release.yml` asks for. It is installed in
  `~/actions-runner-runtimeviewer`, works in
  `/Volumes/DerivedData/Agents.noindex/actions-runner/RuntimeViewer` and starts
  at login as a launchd agent (`./svc.sh status` there). The archive takes 16
  cores and does not wait in line with that Mac's other builds
  (`QUEUED_BUILD_ALLOW_LOCAL`); a job queues while the Mac is off or nobody is
  logged in.
- **Fall back to GitHub's image by hand**: a tag push always asks for
  `rv-release`, so cancel that run and dispatch the tag with
  `-f runner=xcode-27`. A release took that image 65 to 110 minutes, and on
  2026-12-15 it left two jobs unassigned until they were cancelled.
- **The repository is public, so never let a workflow that runs for pull
  requests use a self-hosted runner**: it would run a stranger's code as the
  maintainer. Every run of an outside contributor needs an approval (Settings ›
  Actions › General); read what its workflow files ask for before approving one.
- **The open-source build has a runner of its own**, the maintainer's MacBook Pro
  (`JHs-MacBook-Pro`, label `rv-open-source`, `~/actions-runner`).
  `open-source-build.yml` runs on it on every push to `next`.
- **On a self-hosted runner the Xcode switch is skipped** when `xcodebuild
  -version` already reports the wanted version. `setup-xcode` otherwise runs
  `sudo xcode-select -s` unconditionally, and without passwordless sudo the job
  waits on a password prompt in the runner's terminal.
- **A self-hosted runner must not sleep mid-job.** The job signs from a
  temporary `app-signing` keychain whose password is random and discarded.
  It no longer locks on sleep, and the archive step runs under `caffeinate -i`.
  If a "codesign wants to use the app-signing keychain" dialog ever appears
  anyway, no password will satisfy it: cancel it and rerun the job.
- **Archives keep Xcode 27's new package PIF builder off**
  (`-IDEEnableNewPackagePIFBuilder=NO` in `ArchiveScript.sh`); with it on, every
  package loses x86_64. See
  [`ResolvedIssues/2026-09-27-release-archive-packages-lost-x86-64.md`](ResolvedIssues/2026-09-27-release-archive-packages-lost-x86-64.md).

## EdDSA key management

**Identity scope:** this key is shared across other Sparkle-signed apps
published under the same developer identity. Rotating it (Key-loss recovery
below) affects every app that uses it — coordinate before regenerating.

**Daily use:** the private key lives in the macOS login Keychain as item
`"Private key for signing Sparkle updates"` (account `ed25519`, service
`https://sparkle-project.org`). `generate_appcast` reads it automatically
when invoked without `--ed-key-file`, which is what local runs of
`ArchiveScript.sh` rely on.

**CI use:** the same private key is stored as the organization secret
`SPARKLE_PRIVATE_KEY`, exactly as `generate_keys -x` exports it (no extra
base64 layer). It sits beside the other shared signing secrets
(`DEVELOPER_ID_CERTIFICATE_BASE64` and `_PASSWORD`, `NOTARY_KEY_BASE64`,
`NOTARY_KEY_IDENTIFIER`, `NOTARY_ISSUER_IDENTIFIER`), which every release
workflow of the owner's apps reads under the same names. The workflow writes it
to `$RUNNER_TEMP/sparkle_ed25519_priv.pem` and passes `--ed-key-file`
explicitly.

**Cold backup:** kept as a GPG-symmetric-encrypted PEM
(`sparkle_ed25519_priv.pem.gpg`, AES256) in at least two offline locations
(encrypted external drive + password-manager secure attachment). The GPG
passphrase is stored in the password manager only — never in plaintext, never
in git.

**Public key:** `SPARKLE_PUBLIC_ED_KEY` in
`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/{Debug,Release}.xcconfig`.
Gets baked into `Info.plist`'s `SUPublicEDKey` at build time. Sparkle uses it
client-side to verify every downloaded archive.

## Key-loss recovery

**If the login Keychain is wiped but offline backups are intact:**

```bash
gpg --decrypt sparkle_ed25519_priv.pem.gpg > sparkle_ed25519_priv.pem
/path/to/Sparkle-<version>/bin/generate_keys -f sparkle_ed25519_priv.pem
gshred -u sparkle_ed25519_priv.pem      # or: rm -P sparkle_ed25519_priv.pem
```

`-f` re-imports the key into the Keychain under the original item name. After
that, local `ArchiveScript.sh` runs work again without `--ed-key-file`.

**If both the Keychain copy and every offline backup are lost:**

1. Generate a new EdDSA key pair with `generate_keys` and re-export a PEM.
2. Replace `SPARKLE_PUBLIC_ED_KEY` in `Debug.xcconfig` and `Release.xcconfig`
   with the new public key; replace the `SPARKLE_PRIVATE_KEY` organization
   secret with the newly exported key.
3. Ship the next release with the new public key.
4. Publish a notice in the README and in the next GitHub Release explaining
   that **already-installed clients cannot auto-update to this release** and
   must manually download it once. Subsequent updates resume normally.

Because this key is shared, a full rotation must be coordinated with every
other app that trusts the current public key.

## Rolling back a bad release

Sparkle never downgrades: it offers only a build numbered higher than the
running one, and the app also turns down a release whose version
(`sparkle:shortVersionString`) is lower than its own (`UpdateEligibility` in
`RuntimeViewerSettings`). So:

- **Preferred:** ship a higher-versioned hotfix ASAP. Users auto-upgrade away
  from the broken build.
- **Fallback:** hide the bad release from the default channel — mark its
  GitHub Release as pre-release (`gh release edit <tag> --prerelease`), then
  delete its `<item>` from `docs/appcast.xml`, commit, and push. Users still
  on the good version stop seeing the broken update offer; already-upgraded
  users need the hotfix.

## Recovering when CI publishes but the appcast push fails

A tag-triggered run checks out a detached HEAD, and the `main` ruleset forbids
direct pushes, so `ArchiveScript.sh` routes the appcast through a branch and a
pull request. That push is the last thing the run does, which means it can fail
*after* the GitHub Release is already live: the archive is built, notarized, and
uploaded, but the feed still advertises the previous version, so no installed
client is ever offered the update.

Seen on `v2.1.0-RC.2` (2026-08-05), where GitHub answered the branch push with a
bare `500 Internal Server Error`. The ruleset had not changed since April and
`v2.1.0-RC.1` had gone through the same path two days earlier, so treat a 500
here as a GitHub-side hiccup, not a misconfiguration.

**Do not re-run the release job to recover the feed.** Nothing about the build
was wrong, and a re-run costs a full rebuild plus another notarization round
trip. Regenerate the appcast locally from the archive that was already
published:

```bash
gh release download <tag> --pattern "RuntimeViewer-macOS.zip" --dir /tmp/appcast-staging

/path/to/Sparkle/bin/generate_appcast /tmp/appcast-staging \
    -o docs/appcast.xml \
    --download-url-prefix "https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/download/<tag>/" \
    --release-notes-url-prefix "https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/tag/" \
    --channel beta            # omit for a stable release
```

The arguments must match what `ArchiveScript.sh` passes, or the entry will point
to the wrong URL or land in the wrong channel. `generate_appcast` reads the
private key from the login Keychain, so this only works on a machine that has
it — see **EdDSA key management** above.

Then check the result before pushing:

- The regenerated `<item>` must carry the CI build's `sparkle:version`, which
  comes from the archive's `CFBundleVersion` — not from the local clock.
- `pubDate` records when `generate_appcast` ran, so it will say "now" rather
  than when the release went out. Hand-correct it to the release timestamp.
- Verify the signature against the key embedded in the shipped app, not against
  the Keychain that just produced it — see the next section. A signature that
  only validates against itself proves nothing.

Commit `docs/appcast.xml` to `main` (a maintainer with ruleset bypass can push
directly), then confirm GitHub Pages actually serves it — the feed clients read
is the Pages copy, which lags the commit by a build:

```bash
curl -s https://mxiris-reverse-engineering.github.io/RuntimeViewer/appcast.xml | head -20
```

**For a stable release, finish what the run did not get to.** Retiring the
pre-releases is the run's last step, so a run that failed at the appcast left
them in place:

- Before committing, also delete from `docs/appcast.xml` every `<item>` whose
  enclosure URL is under `…/releases/download/<tag>-…/` (the stable item,
  under `…/<tag>/`, stays).
- After the feed is live, delete the GitHub Releases of those pre-releases;
  their tags stay:

  ```bash
  gh release list --limit 1000 --json tagName,isPrerelease \
      --jq '.[] | select(.isPrerelease and (.tagName | startswith("<tag>-"))) | .tagName' |
      while IFS= read -r preReleaseTag; do gh release delete "$preReleaseTag" --yes < /dev/null; done
  ```

## Verifying a signed archive locally

```bash
/path/to/Sparkle-<version>/bin/sign_update RuntimeViewer-macOS.zip
```

Prints the EdDSA signature. Use this if you ever need to hand-edit an
`<item>`'s `sparkle:edSignature` (e.g., after recovering the key from
backup).

This proves the archive and the signature agree, but not that clients will
accept them — it signs with whatever key the Keychain holds. To check the
signature against the key the shipped app actually trusts, read `SUPublicEDKey`
out of the archive and verify with it directly:

```bash
ditto -x -k RuntimeViewer-macOS.zip /tmp/verify-app
/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" /tmp/verify-app/RuntimeViewer.app/Contents/Info.plist
```

Then verify the enclosure's `sparkle:edSignature` against that key with any
Ed25519 implementation (CryptoKit's `Curve25519.Signing.PublicKey` over the raw
archive bytes is enough). This is the check that catches a signing key that has
drifted from the one baked into the build.

## Symbolicating a crash report

Every stable release from v3.0.0 on carries `RuntimeViewer-macOS-dSYMs.zip`
beside the app, and so does each pre-release until its stable release ships
and deletes it (see *Release cadence*): the dSYMs of every binary in the app that the archive built —
the executable, the service plugin, the XPC services, the Catalyst helper, the
helper daemon, the command-line tool, the injection payloads and the frameworks
built here. The archive's other dSYMs, those of the macro plugins, are left out:
they run inside the compiler and never ship. `ArchiveScript.sh` refuses to
publish when no dSYM matches the app's executable.

Archiving strips the app's executable, so without its dSYM a crash report shows
the frames of everything linked into it (the whole application layer) only as
`RuntimeViewer + <offset>`. The service plugin keeps its symbol table: the
frames of the processes it runs in (My Mac, files, Mac Catalyst, Load
Frameworks) come with function names, but no file or line. **Releases before
v3.0.0 kept no dSYMs, and a retired pre-release's went with it**; a rebuild of
their tag does not reproduce their UUIDs, so frames in their executable can only
be located by reverse engineering the released binary.

A dSYM serves only the build it came from. Compare the UUID the report lists for
the image (`Binary Images`, or `usedImages` in an `.ips` file) with the dSYM's,
then resolve the addresses with the image's load address from the same report:

```bash
gh release download <tag> --pattern RuntimeViewer-macOS-dSYMs.zip --dir /tmp/rv-dsyms
ditto -x -k /tmp/rv-dsyms/RuntimeViewer-macOS-dSYMs.zip /tmp/rv-dsyms
dwarfdump --uuid /tmp/rv-dsyms/dSYMs/RuntimeViewer.app.dSYM
atos -o /tmp/rv-dsyms/dSYMs/RuntimeViewer.app.dSYM -arch arm64 -l <load address> <address>...
```

Use the dSYM of the image the frame is in (`RuntimeViewerServicePlugin.bundle.dSYM`
for the plugin, and so on) and the report's architecture (`x86_64` on an Intel
Mac).

## Where things live

- Feed URL: `https://mxiris-reverse-engineering.github.io/RuntimeViewer/appcast.xml`
- Feed source: `docs/appcast.xml` on the `main` branch; served by GitHub Pages
  (source = `main` / `/docs`).
- Public key: `SPARKLE_PUBLIC_ED_KEY` in
  `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/{Debug,Release}.xcconfig`
  → baked into `Info.plist`'s `SUPublicEDKey`.
- Feed URL declaration: `Info.plist` key `SUFeedURL` (hardcoded because
  xcconfig's `//` comment rule mangles URLs).
- Release notes: `Changelogs/<tag>.md`.
- Symbols for crash reports: `RuntimeViewer-macOS-dSYMs.zip` on each stable
  GitHub Release from v3.0.0 on, and on the pre-releases not yet retired (see
  *Symbolicating a crash report*).
- CI workflow: `.github/workflows/release.yml`.
- Release driver: `ArchiveScript.sh`.
- Outstanding integration follow-ups:
  `Documentations/Plans/2026-04-21-sparkle-integration-followup.md`.
