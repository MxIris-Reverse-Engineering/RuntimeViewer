#!/usr/bin/env bash
# TuistScript.sh — RuntimeViewer-Tuist.xcworkspace, the development-only Tuist workspace: the macOS
# app and its tests, built with the four local packages and the often-changed third-party packages
# in SOURCE_DEPENDENCIES as source and every other third-party dependency taken from Tuist's
# binary cache on this machine. Release builds, CI and every other script use the native projects and
# are unaffected. Documentations/Guides/TuistDevelopment.md explains the setup.
#
# Usage:
#   ./TuistScript.sh install                      # resolve the dependencies (tuist install)
#   ./TuistScript.sh generate [--configuration <c>]
#                                                 # generate RuntimeViewer-Tuist.xcworkspace against
#                                                 # the binary cache of one configuration
#                                                 # (default: Debug)
#   ./TuistScript.sh warm [--configuration <c>]   # build the cached third-party dependencies into the
#                                                 # binary cache of one configuration (default:
#                                                 # Debug), then generate for Debug
#   ./TuistScript.sh build [--configuration <c>] [--launch]
#                                                 # generate for that configuration, then build the
#                                                 # app the way RunScript.sh does (default: Debug)
#   ./TuistScript.sh check [--build]              # compare the Tuist description with the native
#                                                 # projects; --build also builds both and compares
#                                                 # the apps they produce
#   ./TuistScript.sh watch                        # generate again whenever a file is added to,
#                                                 # removed from or renamed in a local package, or a
#                                                 # manifest changes: for the configuration and in
#                                                 # the mode the workspace was last generated in
#   ./TuistScript.sh <command> --local-dependencies
#                                                 # from now on take the upstream libraries
#                                                 # RuntimeViewer-Local.xcworkspace takes from beside
#                                                 # the checkout from those checkouts too
#   ./TuistScript.sh <command> --remote-dependencies
#                                                 # from now on take them at the lock file's pins
#                                                 # again (the default)
#   ./TuistScript.sh <command> --dry-run          # print what would run
#   ./TuistScript.sh --help
#
# The local dependency mode declares those libraries by path in Tuist/Package.swift, and SwiftPM lets
# that stand in for every other declaration of them, so they build from their checkouts, uncommitted
# edits included, and everything else still comes from the cache. The mode holds for the commands
# after the one that switched it ($LOCAL_DEPENDENCIES_MARKER records it), and each mode has its own
# dependency checkouts; switching resolves again, and so does any command after a manifest, the
# Debug workspace's lock file or the set of those libraries changed. The libraries are taken from the
# directory above the checkout, `.worktrees/` for a worktree, where that workspace finds them too, or
# from the directory TUIST_LOCAL_UPSTREAM_CHECKOUTS names when the mode is switched on. That mode has no tests
# of the local packages: Tuist would map the libraries' tests as well and rejects one of them. `warm`
# and `check` always work on the remote packages, the binaries being the same for both modes, and
# generate in the recorded mode on the way out.
#
# The generated projects link the cached binaries of one configuration. `build` and `check` generate
# for the configuration they build and, when that is not Debug, generate for Debug again on the way
# out, failed or not, so the workspace Xcode has open stays a Debug one; `warm` ends with a Debug
# generation too. Only `generate --configuration` leaves another configuration in place.
#
# In the Debug configurations the third-party packages build optimized and whole-module and the
# local packages' targets unoptimized, as RunScript.sh builds them (in the local dependency mode
# the upstream libraries Configurations/IncrementalLocalDependencies.txt lists, or
# TUIST_INCREMENTAL_DEPENDENCIES names for one command, comma separated, compile incrementally):
# Tuist/Package.swift writes that into the
# packages' settings, and `check --build` hands the native build Configurations/OptimizedDependencies.xcconfig
# as RunScript.sh does. With TUIST_UNOPTIMIZED_DEPENDENCIES=1 in the environment of a command, it
# generates and builds the third-party packages unoptimized, to step into them in lldb; the binary
# cache keeps the two kinds apart, so `warm` once with the variable set before relying on it.
#
# One command runs at a time in a checkout: one started meanwhile says so and waits for the first to
# finish (Tuist/.command.lock). `watch` runs until Ctrl-C, one per checkout. Every two seconds it
# lists the files Tuist expands into the local packages' projects and hashes the manifests, and once
# they differ from what Tuist/.generated-workspace says the workspace was generated from, and have
# stayed so for one look, it runs `generate`. Every generation writes that record, so a workspace
# already generated from the files is left alone; editing a file's contents changes nothing there.
#
# `generate`, `warm`, `build` and `check` start by running FetchSourceEditorScript.sh, which
# downloads the reconstructed SourceEditor frameworks official builds carry, as RunScript.sh does
# before it builds. The app's Embed SourceEditor Frameworks phase fails when the frameworks in place
# were downloaded for another pin, so after a move to another release a workspace generated without
# this would not build in Xcode either. A machine that cannot download them (no `gh`, no login, no
# access to the private release) carries on, and the app shows interfaces in the built-in text view.
#
# Every command uses the Xcode that DEVELOPER_DIR or xcode-select names. Resolve the dependencies
# with the Xcode the native lock files were resolved with: some packages pick their manifest by
# Swift version, so another Xcode resolves other packages.
#
# Tuist's dependency checkouts, its binary cache and the build products live under
# /Volumes/DerivedData/RuntimeViewer/Tuist when that volume is mounted, as RunScript.sh's DerivedData
# does, and inside the checkout otherwise. TUIST_SCRIPT_ROOT names another directory.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

WORKSPACE="RuntimeViewer-Tuist.xcworkspace"
# The workspace Tuist itself writes: Workspace.swift's name. Nobody opens it, and Finder hides it.
# The script makes $WORKSPACE out of it (assemble_workspace) and writes a file there only when its
# contents change, because Xcode asks whether to keep its version or use the one on disk every time
# the contents.xcworkspacedata of an open workspace is written, even with the same bytes. Not a dot
# name: Tuist orders the schemes in the scheme menu by name, its workspace scheme
# ("<name>-Workspace") included, and this name keeps that scheme where RuntimeViewer-Tuist put it.
GENERATED_WORKSPACE="RuntimeViewer-Tuist-Generated.xcworkspace"
SCHEME="RuntimeViewer macOS"
NATIVE_WORKSPACE="RuntimeViewer-Debug.xcworkspace"
TUIST_APP_PROJECT="RuntimeViewerUsingAppKit/RuntimeViewer-Tuist.xcodeproj"
NATIVE_APP_PROJECT="RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit.xcodeproj"
# Reads a native project whichever format it is saved in — a project.pbxproj or Xcode 27's
# project.xcproj — as the JSON plutil makes of a project.pbxproj. `check` and the navigator
# arrangement read the native projects through it.
NATIVE_PROJECT_READER="$PROJECT_DIR/Tuist/ReadNativeProject.py"
NATIVE_PACKAGE_RESOLVED="$NATIVE_WORKSPACE/xcshareddata/swiftpm/Package.resolved"
TUIST_PACKAGE_RESOLVED="Tuist/Package.resolved"
LOCAL_PACKAGES=("RuntimeViewerCore" "RuntimeViewerPackages" "RuntimeViewerMCP" "RuntimeViewerCommandLine")
# The third-party packages, by checkout directory, whose targets the cache profile keeps as source
# (sourceDependencyTargetNames in Tuist.swift); `check` compares that list with their manifests.
SOURCE_DEPENDENCIES=("MachOKitExtensions" "MachOKernelCache" "MachOExclaveKit" "MachOObjCSection" "MachOSwiftSection" "swift-disassembler" "swift-semantic-string" "swift-type-indexing")
# The configuration the workspace Xcode opens is generated for.
RESTING_CONFIGURATION="Debug"
# The local dependency mode: the workspace whose members beside the checkout (`group:../<name>`) are
# the libraries it takes locally, and the file recording the directory they are taken from (absent
# in the remote mode).
LOCAL_WORKSPACE="RuntimeViewer-Local.xcworkspace"
LOCAL_DEPENDENCIES_MARKER="Tuist/.local-dependencies"

COMMAND=""
CONFIGURATION="Debug"
LAUNCH=false
CHECK_BUILD=false
DRY_RUN=false
REQUESTED_DEPENDENCY_MODE=""

fail() { echo "error: $*" >&2; exit 1; }
log()  { echo "[TuistScript] $*"; }
warn() { echo "[TuistScript] warning: $*" >&2; }

run() {
    if $DRY_RUN; then
        printf '+ '; printf '%q ' "$@"; echo
    else
        "$@"
    fi
}

# Runs a command with its output in a log under $LOG_DIR, echoing only its errors and the last
# lines. For xcodebuild, whose output runs to thousands of lines. Returns the command's own exit
# code.
run_logged() {
    local log_name="$1"; shift
    if $DRY_RUN; then
        printf '+ '; printf '%q ' "$@"; printf '> %q\n' "$LOG_DIR/$log_name.log"
        return 0
    fi
    mkdir -p "$LOG_DIR"
    local log_path="$LOG_DIR/$log_name.log"
    log "  log: $log_path"
    local status=0
    "$@" > "$log_path" 2>&1 || status=$?
    if [[ $status -ne 0 ]]; then
        grep -E 'error:|✖' "$log_path" | head -20 | sed 's/^/    /' >&2 || true
        tail -5 "$log_path" | sed 's/^/    /' >&2
    fi
    return $status
}

# Runs a Tuist command with its output on the terminal as well as in a log under $LOG_DIR. Tuist's
# output is short, and the reason a step failed is often on a line no pattern would pick out of a
# log: a repository that fails to clone reports git's own error on the line after the "error:".
#
# On a terminal the command runs under script(1), which gives it a terminal of its own and records
# the session into the log: piped into tee, Tuist sees no terminal and drops its colors. Only when
# standard input is a terminal too, or script forwards the end of the input as a ^D. Anywhere else
# (UpdatePackagesScript.sh, Xcode's command plugin) the output goes through tee as plain text.
# Returns the command's own exit code either way.
run_tuist() {
    local log_name="$1"; shift
    if $DRY_RUN; then
        printf '+ '; printf '%q ' "$@"; printf '| tee %q\n' "$LOG_DIR/$log_name.log"
        return 0
    fi
    mkdir -p "$LOG_DIR"
    local log_path="$LOG_DIR/$log_name.log"
    log "  log: $log_path"
    local exit_code=0
    if [[ -t 0 && -t 1 ]]; then
        script -q "$log_path" "$@" || exit_code=$?
    else
        "$@" 2>&1 | tee "$log_path" || exit_code=${PIPESTATUS[0]}
    fi
    return $exit_code
}

# Writes the JSON `tuist dump <arguments>` prints to $1, and fails showing everything Tuist said
# when the dump fails.
dump_tuist_manifest() {
    local output_path="$1"; shift
    "${TUIST[@]}" dump "$@" > "$output_path" 2> "$output_path.err" || {
        cat "$output_path" "$output_path.err" >&2
        fail "tuist dump $* failed"
    }
}

# The arguments as given, for running this command again under its lock (run_again_under_lock).
ORIGINAL_ARGUMENTS=("$@")
CONFIGURATION_GIVEN=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        install|generate|warm|build|check|watch)
            [[ -z "$COMMAND" ]] || fail "one command at a time: $COMMAND, $1"
            COMMAND="$1"; shift;;
        --configuration)
            [[ $# -ge 2 ]] || fail "--configuration needs a name (Debug, Debug-arm64e or Release)"
            CONFIGURATION="$2"; CONFIGURATION_GIVEN=true; shift 2;;
        --launch) LAUNCH=true; shift;;
        --build) CHECK_BUILD=true; shift;;
        --local-dependencies|--remote-dependencies)
            [[ -z "$REQUESTED_DEPENDENCY_MODE" ]] || fail "one of --local-dependencies and --remote-dependencies at a time"
            REQUESTED_DEPENDENCY_MODE="${1#--}"; REQUESTED_DEPENDENCY_MODE="${REQUESTED_DEPENDENCY_MODE%-dependencies}"; shift;;
        --dry-run) DRY_RUN=true; shift;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0;;
        *) fail "unknown argument: $1 (see --help)";;
    esac
done
[[ -n "$COMMAND" ]] || fail "no command given (see --help)"
case "$CONFIGURATION" in
    Debug|Debug-arm64e|Release) ;;
    *) fail "unknown configuration: $CONFIGURATION (expected Debug, Debug-arm64e or Release)";;
esac
# watch follows the workspace rather than choosing for it: it generates for the configuration the
# workspace was last generated for and in the recorded mode, so that it never undoes what `build`,
# `check` or `generate --configuration` left in place.
if [[ "$COMMAND" == watch ]]; then
    ! $CONFIGURATION_GIVEN \
        || fail "watch generates for the configuration the workspace was last generated for; run ./TuistScript.sh generate --configuration $CONFIGURATION first"
    [[ -z "$REQUESTED_DEPENDENCY_MODE" ]] \
        || fail "watch keeps the recorded dependency mode; switch it with ./TuistScript.sh generate --$REQUESTED_DEPENDENCY_MODE-dependencies first"
fi

# One directory per checkout: two worktrees must not share Tuist's dependency checkouts, which
# record where the local packages are. The binary cache is shared; it is keyed by content.
CHECKOUT_NAME="$(basename "$PROJECT_DIR")-$(printf '%s' "$PROJECT_DIR" | shasum | cut -c1-8)"
if [[ -n "${TUIST_SCRIPT_ROOT:-}" ]]; then
    STORAGE_ROOT="$TUIST_SCRIPT_ROOT"
elif [[ -d "/Volumes/DerivedData" ]]; then
    STORAGE_ROOT="/Volumes/DerivedData/RuntimeViewer/Tuist"
else
    STORAGE_ROOT=""
fi
if [[ -n "$STORAGE_ROOT" ]]; then
    export TUIST_XDG_CACHE_HOME="$STORAGE_ROOT/Cache"
    export TUIST_CACHE_WARM_SCRATCH_DIRECTORY="$STORAGE_ROOT/WarmScratch/$CHECKOUT_NAME"
    WORK_ROOT="$STORAGE_ROOT/Work/$CHECKOUT_NAME"
else
    WORK_ROOT="$PROJECT_DIR/DerivedData/Tuist"
fi
LOG_DIR="${LOG_DIR:-$PROJECT_DIR/Products/Logs/Tuist}"
# The dependency mode Tuist/Package.resolved and SwiftPM's state were last resolved for. The two
# modes share that lock file, so running in the other one resolves again first.
INSTALLED_DEPENDENCIES_STAMP="$WORK_ROOT/InstalledDependencies"

# One command at a time in a checkout: `build` and `check` generate the workspace for the
# configuration they build and again for Debug on the way out, `warm` generates at the end and
# `watch` whenever files come or go, and two generations at once would leave the projects half
# written. The lock files live in the checkout, not under WORK_ROOT: an agent with a
# TUIST_SCRIPT_ROOT of its own generates into the same checkout. lockf(1) holds the lock for as long
# as the command runs and lets go however the command ends.
COMMAND_LOCK="$PROJECT_DIR/Tuist/.command.lock"
WATCH_LOCK="$PROJECT_DIR/Tuist/.watch.lock"

# Runs this command again under the lock at $1 and never returns, unless this process already holds
# that lock. $2 is "wait" to wait for another holder, after printing $3, or "refuse" to fail with $3.
# TUIST_SCRIPT_LOCK names the one lock the process holds: the `generate` a watch starts inherits the
# watch lock's path, and so still takes the command lock.
run_again_under_lock() {
    local lock_path="$1" when_held="$2" message="$3" timeout_arguments=()
    [[ "${TUIST_SCRIPT_LOCK:-}" == "$lock_path" ]] && return 0
    if ! lockf -k -s -t 0 "$lock_path" true; then
        [[ "$when_held" == wait ]] || fail "$message"
        log "$message"
    fi
    [[ "$when_held" == wait ]] || timeout_arguments=(-t 0)
    export TUIST_SCRIPT_LOCK="$lock_path"
    exec lockf -k -s ${timeout_arguments[@]+"${timeout_arguments[@]}"} "$lock_path" \
        "$PROJECT_DIR/$(basename "$0")" "${ORIGINAL_ARGUMENTS[@]}"
}

if ! $DRY_RUN; then
    if [[ "$COMMAND" == watch ]]; then
        run_again_under_lock "$WATCH_LOCK" refuse "./TuistScript.sh watch already runs for this checkout"
    else
        run_again_under_lock "$COMMAND_LOCK" wait \
            "waiting for the other ./TuistScript.sh command in this checkout to finish"
    fi
fi

# The manifests choose local checkouts or remote packages by this variable, for every package at
# once; the lock files and the Tuist description assume the remote ones. The upstream libraries come
# from their checkouts through --local-dependencies instead.
if [[ -n "${USING_LOCAL_DEPENDENCIES:-}" ]]; then
    warn "ignoring USING_LOCAL_DEPENDENCIES=$USING_LOCAL_DEPENDENCIES; --local-dependencies takes the upstream libraries from their checkouts"
    unset USING_LOCAL_DEPENDENCIES
fi

# The Tuist that mise.toml pins: through mise when it is installed, from PATH otherwise.
PINNED_TUIST_VERSION="$(sed -n 's/^tuist *= *"\(.*\)"$/\1/p' mise.toml)"
if command -v mise >/dev/null 2>&1; then
    TUIST=(mise exec -- tuist)
elif command -v tuist >/dev/null 2>&1; then
    TUIST=(tuist)
else
    fail "Tuist not found. Install mise (https://mise.jdx.dev) and run \`mise install\` here, or install Tuist $PINNED_TUIST_VERSION."
fi
if ! $DRY_RUN; then
    tuist_version="$("${TUIST[@]}" version 2>/dev/null | tail -1)" || fail "\`${TUIST[*]} version\` failed; run \`mise install\` here"
    [[ "$tuist_version" == "$PINNED_TUIST_VERSION" ]] \
        || fail "Tuist $tuist_version found, mise.toml pins $PINNED_TUIST_VERSION; run \`mise install\` here"
fi

command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found"
command -v python3 >/dev/null 2>&1 || fail "python3 not found (check compares the projects with it)"

# The libraries the local dependency mode takes from their checkouts: the members of
# $LOCAL_WORKSPACE beside the checkout (`group:../<name>`), so a library added there is local here too.
read_local_upstream_package_names() {
    python3 - "$PROJECT_DIR/$LOCAL_WORKSPACE/contents.xcworkspacedata" <<'PYTHON'
import sys
import xml.etree.ElementTree as ElementTree

prefix = "group:../"
for element in ElementTree.parse(sys.argv[1]).getroot().iter("FileRef"):
    location = element.get("location", "")
    if location.startswith(prefix) and "/" not in location[len(prefix):]:
        print(location[len(prefix):])
PYTHON
}

# The library and macro targets of those libraries, read from their manifests, for
# Tuist/Package.swift to give them back their warnings. Prints them separated by commas.
read_local_upstream_target_names() {
    local package_name manifest_path
    mkdir -p "$WORK_ROOT/LocalDependencies"
    for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
        manifest_path="$WORK_ROOT/LocalDependencies/$package_name.json"
        swift package --package-path "$LOCAL_DEPENDENCIES_DIRECTORY/$package_name" \
            --scratch-path "$WORK_ROOT/LocalDependencies/Scratch/$package_name" dump-package \
            > "$manifest_path" 2> "$manifest_path.err" \
            || { cat "$manifest_path.err" >&2; fail "swift package dump-package failed in $LOCAL_DEPENDENCIES_DIRECTORY/$package_name"; }
    done
    python3 - "$WORK_ROOT/LocalDependencies" "${LOCAL_UPSTREAM_PACKAGES[@]}" <<'PYTHON'
import json
import os
import sys

directory, package_names = sys.argv[1], sys.argv[2:]
target_names = []
for package_name in package_names:
    with open(os.path.join(directory, f"{package_name}.json")) as handle:
        target_names += [target["name"] for target in json.load(handle)["targets"] if target["type"] in ("regular", "macro")]
print(",".join(target_names))
PYTHON
}

# The targets of the local upstream libraries that compile incrementally: those of
# TUIST_INCREMENTAL_DEPENDENCIES (comma separated, empty for none) when it is set, else those of
# Configurations/IncrementalLocalDependencies.txt. Reads the manifests read_local_upstream_target_names
# dumped, so it runs after that.
read_incremental_upstream_target_names() {
    local requested_names
    if [[ -n "${TUIST_INCREMENTAL_DEPENDENCIES+set}" ]]; then
        requested_names="$(printf '%s' "$TUIST_INCREMENTAL_DEPENDENCIES" | tr ',' ' ')"
    else
        requested_names="$(sed -e 's/#.*//' "$PROJECT_DIR/Configurations/IncrementalLocalDependencies.txt" | tr '\n' ' ')"
    fi
    python3 - "$WORK_ROOT/LocalDependencies" "$requested_names" "${LOCAL_UPSTREAM_PACKAGES[@]}" <<'PYTHON'
import json
import os
import sys

directory, requested_names, local_package_names = sys.argv[1], sys.argv[2].split(), sys.argv[3:]
target_names = []
for package_name in requested_names:
    if package_name not in local_package_names:
        print(f"warning: {package_name} is not a local dependency, so nothing of it compiles incrementally", file=sys.stderr)
        continue
    with open(os.path.join(directory, f"{package_name}.json")) as handle:
        target_names += [target["name"] for target in json.load(handle)["targets"] if target["type"] in ("regular", "macro")]
print(",".join(target_names))
PYTHON
}

# Tuist writes a project of its own into every package declared by path — <name>.xcodeproj and
# Derived/ beside its Package.swift — which the libraries' repositories do not ignore, and which
# belongs to the one checkout that generated it. MachOSwiftSection's TuistScript.sh generates into
# the same checkouts (its own checkout always, the libraries in its local mode), so both scripts claim
# a checkout before generating into it, through one shared record: the claimed checkout's git
# directory holds $OWNER_RECORD_NAME — the owner checkout's path, the command that releases the claim
# there, and the project generated into the claimed checkout — and the owner lists the real paths it
# holds in its $CLAIMED_CHECKOUTS_FILE. A claim is live only while that list holds the checkout. The
# record this script wrote before, $LEGACY_OWNER_RECORD_NAME, counts while its owner's local mode takes
# the checkout. Claiming refuses a checkout another checkout holds and a project file git tracks, and
# keeps Tuist's files out of `git status` through the repository's info/exclude, which stays on this
# Mac.
OWNER_RECORD_NAME="tuist-generated-project-owner"
LEGACY_OWNER_RECORD_NAME="runtimeviewer-tuist-local-dependencies"
CLAIMED_CHECKOUTS_FILE="Tuist/.claimed-checkouts"
RELEASE_COMMAND="./TuistScript.sh generate --remote-dependencies"
LOCAL_CHECKOUT_EXCLUDE_COMMENT="# Generated by RuntimeViewer's TuistScript.sh --local-dependencies"
PROJECT_REAL_PATH="$(pwd -P)"

git_directory_of() {   # $1: a checkout; prints nothing when it is not a git checkout
    git -C "$1" rev-parse --absolute-git-dir 2>/dev/null || true
}

real_path_of() {
    (cd "$1" 2>/dev/null && pwd -P) || true
}

# Prints "<owner>\t<release command>" for a live claim another checkout holds on $1 (a checkout), $2
# being the package's name; prints nothing when none does.
foreign_live_claim() {
    local checkout="$1" package_name="$2" git_directory checkout_real_path owner release_command owner_directory
    git_directory="$(git_directory_of "$checkout")"
    [[ -n "$git_directory" ]] || return 0
    checkout_real_path="$(real_path_of "$checkout")"
    if [[ -f "$git_directory/$OWNER_RECORD_NAME" ]]; then
        owner="$(sed -n 1p "$git_directory/$OWNER_RECORD_NAME")"
        release_command="$(sed -n 2p "$git_directory/$OWNER_RECORD_NAME")"
        if [[ -n "$owner" && "$(real_path_of "$owner")" != "$PROJECT_REAL_PATH" ]] \
            && grep -qxF -- "$checkout_real_path" "$owner/$CLAIMED_CHECKOUTS_FILE" 2>/dev/null; then
            printf '%s\t%s\n' "$owner" "${release_command:-its TuistScript.sh}"
            return 0
        fi
    fi
    if [[ -f "$git_directory/$LEGACY_OWNER_RECORD_NAME" ]]; then
        owner="$(sed -n 1p "$git_directory/$LEGACY_OWNER_RECORD_NAME")"
        if [[ -n "$owner" && "$(real_path_of "$owner")" != "$PROJECT_REAL_PATH" ]]; then
            owner_directory="$(cat "$owner/$LOCAL_DEPENDENCIES_MARKER" 2>/dev/null || true)"
            if [[ -n "$owner_directory" && "$(real_path_of "$owner_directory/$package_name")" == "$checkout_real_path" ]]; then
                printf '%s\t%s\n' "$owner" "./TuistScript.sh generate --remote-dependencies"
            fi
        fi
    fi
}

claim_local_checkouts() {
    local package_name package_directory git_directory claim checkout_real_path exclude_file pattern
    for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
        package_directory="$LOCAL_DEPENDENCIES_DIRECTORY/$package_name"
        git_directory="$(git_directory_of "$package_directory")"
        [[ -n "$git_directory" ]] || continue
        claim="$(foreign_live_claim "$package_directory" "$package_name")"
        if [[ -n "$claim" ]]; then
            fail "$package_directory is in the Tuist workspace of ${claim%%$'\t'*}, and generating here would replace the project that workspace uses; run \`${claim#*$'\t'}\` there first"
        fi
        if git -C "$package_directory" ls-files --error-unmatch "$package_name.xcodeproj" >/dev/null 2>&1; then
            fail "$package_directory tracks $package_name.xcodeproj, which Tuist would overwrite"
        fi
        if $DRY_RUN; then
            log "would claim $package_directory for this checkout and exclude /$package_name.xcodeproj/ and /Derived/ there"
            continue
        fi
        checkout_real_path="$(real_path_of "$package_directory")"
        printf '%s\n%s\n%s\n' "$PROJECT_DIR" "$RELEASE_COMMAND" "$package_name.xcodeproj" > "$git_directory/$OWNER_RECORD_NAME"
        rm -f "$git_directory/$LEGACY_OWNER_RECORD_NAME"
        grep -qxF -- "$checkout_real_path" "$CLAIMED_CHECKOUTS_FILE" 2>/dev/null \
            || printf '%s\n' "$checkout_real_path" >> "$CLAIMED_CHECKOUTS_FILE"
        exclude_file="$(git -C "$package_directory" rev-parse --path-format=absolute --git-path info/exclude)"
        mkdir -p "$(dirname "$exclude_file")"
        for pattern in "$LOCAL_CHECKOUT_EXCLUDE_COMMENT" "/$package_name.xcodeproj/" "/Derived/"; do
            grep -qxF -- "$pattern" "$exclude_file" 2>/dev/null || printf '%s\n' "$pattern" >> "$exclude_file"
        done
    done
}

# Gives up the libraries in $1 this checkout claimed: removes the project Tuist generated into each,
# so that opening the library's folder in Xcode opens its Package.swift again, and the record. Derived/
# stays, excluded: five of the repositories ignore a Derived/ of their own anyway, and it changes
# nothing for Xcode.
release_local_checkouts() {
    local package_name package_directory git_directory checkout_real_path owns remaining
    for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
        package_directory="$1/$package_name"
        [[ -d "$package_directory" ]] || continue
        git_directory="$(git_directory_of "$package_directory")"
        [[ -n "$git_directory" ]] || continue
        owns=false
        if [[ -f "$git_directory/$OWNER_RECORD_NAME" ]] \
            && [[ "$(real_path_of "$(sed -n 1p "$git_directory/$OWNER_RECORD_NAME")")" == "$PROJECT_REAL_PATH" ]]; then
            owns=true
        fi
        if [[ -f "$git_directory/$LEGACY_OWNER_RECORD_NAME" ]] \
            && [[ "$(real_path_of "$(sed -n 1p "$git_directory/$LEGACY_OWNER_RECORD_NAME")")" == "$PROJECT_REAL_PATH" ]]; then
            owns=true
        fi
        $owns || continue
        if ! git -C "$package_directory" ls-files --error-unmatch "$package_name.xcodeproj" >/dev/null 2>&1; then
            run rm -rf "$package_directory/$package_name.xcodeproj"
        fi
        run rm -f "$git_directory/$OWNER_RECORD_NAME" "$git_directory/$LEGACY_OWNER_RECORD_NAME"
        checkout_real_path="$(real_path_of "$package_directory")"
        if [[ -f "$CLAIMED_CHECKOUTS_FILE" ]] && ! $DRY_RUN; then
            remaining="$(grep -vxF -- "$checkout_real_path" "$CLAIMED_CHECKOUTS_FILE" || true)"
            if [[ -n "$remaining" ]]; then
                printf '%s\n' "$remaining" > "$CLAIMED_CHECKOUTS_FILE"
            else
                rm -f "$CLAIMED_CHECKOUTS_FILE"
            fi
        fi
    done
}

# Points this process at the dependencies of one mode ($1: local or remote). Each mode resolves into
# a directory of its own, so switching back and forth keeps both sets of checkouts. Tuist/Package.swift
# and Workspace.swift learn the mode from the TUIST_LOCAL_UPSTREAM_* variables.
LOCAL_UPSTREAM_TARGET_NAMES=""
INCREMENTAL_UPSTREAM_TARGET_NAMES=""
INCREMENTAL_UPSTREAM_TARGET_NAMES_READ=false
use_dependency_mode() {
    CURRENT_DEPENDENCY_MODE="$1"
    local directory_suffix=""
    if [[ "$1" == local ]]; then
        directory_suffix="-LocalDependencies"
        if [[ -z "$LOCAL_UPSTREAM_TARGET_NAMES" ]] && ! $DRY_RUN; then
            LOCAL_UPSTREAM_TARGET_NAMES="$(read_local_upstream_target_names)" || fail "cannot read the targets of the local dependencies"
        fi
        if ! $INCREMENTAL_UPSTREAM_TARGET_NAMES_READ && ! $DRY_RUN; then
            INCREMENTAL_UPSTREAM_TARGET_NAMES="$(read_incremental_upstream_target_names)" || fail "cannot read which local dependencies compile incrementally"
            INCREMENTAL_UPSTREAM_TARGET_NAMES_READ=true
        fi
        export TUIST_LOCAL_UPSTREAM_CHECKOUTS="$LOCAL_DEPENDENCIES_DIRECTORY"
        export TUIST_LOCAL_UPSTREAM_PACKAGES
        TUIST_LOCAL_UPSTREAM_PACKAGES="$(IFS=,; printf '%s' "${LOCAL_UPSTREAM_PACKAGES[*]}")"
        export TUIST_LOCAL_UPSTREAM_TARGETS="$LOCAL_UPSTREAM_TARGET_NAMES"
        export TUIST_INCREMENTAL_UPSTREAM_TARGETS="$INCREMENTAL_UPSTREAM_TARGET_NAMES"
        LAYOUT_WORKSPACE="$LOCAL_WORKSPACE"
    else
        unset TUIST_LOCAL_UPSTREAM_CHECKOUTS TUIST_LOCAL_UPSTREAM_PACKAGES TUIST_LOCAL_UPSTREAM_TARGETS TUIST_INCREMENTAL_UPSTREAM_TARGETS
        LAYOUT_WORKSPACE="$NATIVE_WORKSPACE"
    fi
    if [[ -n "$STORAGE_ROOT" ]]; then
        export SWIFTPM_BUILD_DIR="$STORAGE_ROOT/Dependencies/$CHECKOUT_NAME$directory_suffix"
    elif [[ -n "$directory_suffix" ]]; then
        export SWIFTPM_BUILD_DIR="$PROJECT_DIR/Tuist/.build$directory_suffix"
    else
        unset SWIFTPM_BUILD_DIR
    fi
    DEPENDENCIES_DIRECTORY="${SWIFTPM_BUILD_DIR:-$PROJECT_DIR/Tuist/.build}"
}

LOCAL_UPSTREAM_PACKAGES=()
local_upstream_package_names_output="$(read_local_upstream_package_names)" \
    || fail "cannot read which libraries $LOCAL_WORKSPACE takes from beside the checkout"
for package_name in $local_upstream_package_names_output; do
    LOCAL_UPSTREAM_PACKAGES+=("$package_name")
done
[[ ${#LOCAL_UPSTREAM_PACKAGES[@]} -gt 0 ]] || fail "$LOCAL_WORKSPACE takes no library from beside the checkout"

# The mode from now on: what --local-dependencies or --remote-dependencies asks for, or what
# $LOCAL_DEPENDENCIES_MARKER recorded the last time.
RECORDED_LOCAL_DEPENDENCIES_DIRECTORY="$(cat "$LOCAL_DEPENDENCIES_MARKER" 2>/dev/null || true)"
case "$REQUESTED_DEPENDENCY_MODE" in
    local) LOCAL_DEPENDENCIES_DIRECTORY="${TUIST_LOCAL_UPSTREAM_CHECKOUTS:-$(dirname "$PROJECT_DIR")}";;
    remote) LOCAL_DEPENDENCIES_DIRECTORY="";;
    *) LOCAL_DEPENDENCIES_DIRECTORY="$RECORDED_LOCAL_DEPENDENCIES_DIRECTORY";;
esac
if [[ -n "$LOCAL_DEPENDENCIES_DIRECTORY" ]]; then
    resolved_directory="$(cd "$LOCAL_DEPENDENCIES_DIRECTORY" 2>/dev/null && pwd)" \
        || fail "no directory $LOCAL_DEPENDENCIES_DIRECTORY to take the local dependencies from (./TuistScript.sh <command> --remote-dependencies goes back to the remote packages)"
    LOCAL_DEPENDENCIES_DIRECTORY="$resolved_directory"
    for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
        [[ -f "$LOCAL_DEPENDENCIES_DIRECTORY/$package_name/Package.swift" ]] \
            || fail "no package $package_name in $LOCAL_DEPENDENCIES_DIRECTORY. The local dependency mode takes the libraries $LOCAL_WORKSPACE takes from beside the checkout, under the same names; Documentations/Guides/LocalDependencies.md sets up the links."
    done
    DEPENDENCY_MODE=local
else
    DEPENDENCY_MODE=remote
fi

# A switch gives up the libraries the old mode generated Tuist projects into and records the new
# mode; ensure_dependencies resolves again before Tuist next runs.
if [[ "$LOCAL_DEPENDENCIES_DIRECTORY" != "$RECORDED_LOCAL_DEPENDENCIES_DIRECTORY" ]]; then
    log "switching to the $DEPENDENCY_MODE dependencies"
    # A package that comes from the binary cache in one mode and is built from source in the other
    # writes the same products into the build folder either way. The first build after a switch can
    # delete the old mode's copy as stale without building the new one: the iOS Simulator payload
    # then fails with `ld: framework 'Ccapstone' not found`, its framework holding headers only.
    warn "the build folders still hold what the other mode built. If the next build fails with \"ld: framework '…' not found\", choose Product › Clean Build Folder in Xcode, or delete $WORK_ROOT/DerivedData for ./TuistScript.sh build."
    if [[ -n "$RECORDED_LOCAL_DEPENDENCIES_DIRECTORY" ]]; then
        release_local_checkouts "$RECORDED_LOCAL_DEPENDENCIES_DIRECTORY"
    fi
    if $DRY_RUN; then
        log "would record the $DEPENDENCY_MODE mode in $LOCAL_DEPENDENCIES_MARKER"
    elif [[ "$DEPENDENCY_MODE" == local ]]; then
        printf '%s\n' "$LOCAL_DEPENDENCIES_DIRECTORY" > "$LOCAL_DEPENDENCIES_MARKER"
    else
        rm -f "$LOCAL_DEPENDENCIES_MARKER"
    fi
fi
use_dependency_mode "$DEPENDENCY_MODE"

log "command=$COMMAND configuration=$CONFIGURATION tuist=$PINNED_TUIST_VERSION"
log "xcode: $(xcodebuild -version | tr '\n' ' ')(${DEVELOPER_DIR:-$(xcode-select -p)})"
log "storage: ${STORAGE_ROOT:-inside the checkout} (dependencies: $DEPENDENCIES_DIRECTORY)"
if [[ "$DEPENDENCY_MODE" == local ]]; then
    log "upstream libraries: the checkouts in $LOCAL_DEPENDENCIES_DIRECTORY (${LOCAL_UPSTREAM_PACKAGES[*]})"
else
    log "upstream libraries: the lock file's pins (--local-dependencies takes them from their checkouts)"
fi

# Compares the pins of Tuist/Package.resolved with those of the native Debug workspace, leaving out
# the packages named in the arguments: the local mode's libraries, which have no pin when they are
# declared by path. LookInside-Release is always left out: RuntimeViewerPackages' manifest gives the
# native workspaces the LookInside monorepo's local override whenever it exists, which has no pin,
# while Tuist/Package.swift always takes the release. Prints the differences and returns 1 when there
# are any.
compare_lock_files() {
    python3 - "$TUIST_PACKAGE_RESOLVED" "$NATIVE_PACKAGE_RESOLVED" LookInside-Release "$@" <<'PYTHON'
import json
import sys

def read_pins(path):
    with open(path) as handle:
        document = json.load(handle)
    pins = {}
    for pin in document.get("pins", []):
        state = pin.get("state", {})
        pins[pin["identity"]] = state.get("version") or f"{state.get('branch')}@{state.get('revision', '')[:8]}"
    return pins

tuist_path, native_path = sys.argv[1:3]
left_out = {package_name.lower() for package_name in sys.argv[3:]}
try:
    tuist_pins, native_pins = read_pins(tuist_path), read_pins(native_path)
except OSError as error:
    print(f"    cannot compare the lock files: {error}")
    sys.exit(1)
differences = [
    f"    {identity}: Tuist {tuist_pins.get(identity, 'absent')}, native {native_pins.get(identity, 'absent')}"
    for identity in sorted((tuist_pins.keys() | native_pins.keys()) - left_out)
    if tuist_pins.get(identity) != native_pins.get(identity)
]
if differences:
    print("\n".join(differences))
    sys.exit(1)
PYTHON
}

LOCK_FILE_HINT="Run ./TuistScript.sh install with the Xcode the native lock files were resolved with (DEVELOPER_DIR): some packages pick their manifest by Swift version, so another Xcode resolves other packages."

install_dependencies() {
    # Tuist/Package.resolved is not committed. Every install starts it from the Debug workspace's
    # lock file, so Tuist resolves the versions the native workspaces pin rather than the newest
    # ones, and the comparison below shows whether it resolved the same.
    run cp "$NATIVE_PACKAGE_RESOLVED" "$TUIST_PACKAGE_RESOLVED"
    log "Resolving the $CURRENT_DEPENDENCY_MODE dependencies (tuist install)"
    run_tuist "install" "${TUIST[@]}" install || fail "tuist install failed"
    if ! $DRY_RUN; then
        local lock_files_agree=true
        if [[ "$CURRENT_DEPENDENCY_MODE" == local ]]; then
            compare_lock_files "${LOCAL_UPSTREAM_PACKAGES[@]}" || lock_files_agree=false
        else
            compare_lock_files || lock_files_agree=false
        fi
        if ! $lock_files_agree; then
            warn "$TUIST_PACKAGE_RESOLVED now differs from $NATIVE_PACKAGE_RESOLVED (above). $LOCK_FILE_HINT"
        fi
        mkdir -p "$WORK_ROOT"
        installed_dependencies_description > "$INSTALLED_DEPENDENCIES_STAMP"
    fi
}

# What $INSTALLED_DEPENDENCIES_STAMP says once the current mode's dependencies are resolved: the mode
# on the first line, then a digest of what decides what `tuist install` resolves.
installed_dependencies_description() {
    if [[ "$CURRENT_DEPENDENCY_MODE" == local ]]; then
        echo "local $LOCAL_DEPENDENCIES_DIRECTORY"
    else
        echo "remote"
    fi
    resolution_inputs_digest
}

# A digest of the inputs of `tuist install`: Tuist/Package.swift, the four local packages' manifests,
# the Debug workspace's lock file the install starts from and, in the local mode, the libraries taken
# from their checkouts with their own manifests. SwiftPM's state is only as new as the last install:
# a package one of those manifests gains, or a library added to $LOCAL_WORKSPACE, reaches Tuist only
# through another install, and `tuist generate` fails before it with "`<product>` is not a valid
# configured external dependency".
resolution_inputs_digest() {
    local input_paths=("Tuist/Package.swift" "$NATIVE_PACKAGE_RESOLVED") package_name
    for package_name in "${LOCAL_PACKAGES[@]}"; do
        input_paths+=("$package_name"/Package*.swift)
    done
    if [[ "$CURRENT_DEPENDENCY_MODE" == local ]]; then
        for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
            input_paths+=("$LOCAL_DEPENDENCIES_DIRECTORY/$package_name"/Package*.swift)
        done
    fi
    # The paths count as well as the contents: a library added to the local mode changes the digest
    # even when its manifest happens to equal another's.
    { printf '%s\n' "${input_paths[@]}"; cat "${input_paths[@]}"; } | shasum -a 256 | cut -d ' ' -f 1
}

# Resolves the dependencies unless they were last resolved for the current mode and the same
# manifests. A checkout without the stamp was resolved before the local mode existed, which means for
# the remote packages.
ensure_dependencies() {
    local installed expected installed_mode
    installed="$(cat "$INSTALLED_DEPENDENCIES_STAMP" 2>/dev/null || true)"
    expected="$(installed_dependencies_description)"
    installed_mode="${installed%%$'\n'*}"
    if [[ ! -d "$DEPENDENCIES_DIRECTORY/checkouts" ]]; then
        install_dependencies
    elif [[ -z "$installed" && "$CURRENT_DEPENDENCY_MODE" == remote ]]; then
        return 0
    elif [[ "$installed_mode" != "${expected%%$'\n'*}" ]]; then
        log "$TUIST_PACKAGE_RESOLVED was last resolved for the ${installed_mode%% *} dependencies"
        install_dependencies
    elif [[ "$installed" != "$expected" ]]; then
        log "a manifest, the Debug workspace's lock file or the libraries taken locally changed since the last install"
        install_dependencies
    fi
}

# What the workspace was last generated from, for `watch` to compare the files with: the
# configuration, and the digest of the watched inputs taken before Tuist ran. A generation removes it
# just before Tuist generates and writes it once the workspace is complete: one that fails from there
# leaves none, while one that fails earlier (resolving the dependencies, say) leaves the workspace and
# its record as they were.
GENERATED_WORKSPACE_RECORD="Tuist/.generated-workspace"
# The directories Tuist treats as one file (isOpaqueDirectory in Tuist 4.210): what changes inside
# them leaves the generated projects as they are.
OPAQUE_DIRECTORY_EXTENSIONS=(xcassets scnassets xcdatamodel xcdatamodeld docc playground bundle mlmodelc xcmappingmodel icon nib)
WATCHED_ROOTS=()
WATCHED_MANIFESTS=()

# Sets WATCHED_ROOTS and WATCHED_MANIFESTS for one dependency mode ($1: local or remote; $2: the
# directory the local mode takes the upstream libraries from, empty in the remote mode): the
# directories whose files Tuist lists in the projects it generates, and the manifests it reads. The
# app project needs neither, its targets being synchronized folders Xcode follows by itself. The
# local mode maps no tests, and maps the upstream libraries' sources from their checkouts.
collect_watched_inputs() {
    local mode="$1" local_directory="$2" package_name root candidate_roots=()
    for package_name in "${LOCAL_PACKAGES[@]}"; do
        candidate_roots+=("$package_name/Sources")
        if [[ "$mode" != local ]]; then
            candidate_roots+=("$package_name/Tests")
        fi
    done
    if [[ "$mode" == local ]]; then
        for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
            candidate_roots+=("$local_directory/$package_name/Sources")
        done
    fi
    WATCHED_ROOTS=()
    for root in "${candidate_roots[@]}"; do
        if [[ -d "$root" ]]; then
            WATCHED_ROOTS+=("$root")
        fi
    done
    WATCHED_MANIFESTS=(Tuist.swift Workspace.swift Tuist/Package.swift RuntimeViewerUsingAppKit/Project.swift)
    WATCHED_MANIFESTS+=(Tuist/ProjectDescriptionHelpers/*.swift)
    for package_name in "${LOCAL_PACKAGES[@]}"; do
        WATCHED_MANIFESTS+=("$package_name"/Package*.swift)
    done
    if [[ "$mode" == local ]]; then
        for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
            WATCHED_MANIFESTS+=("$local_directory/$package_name"/Package*.swift)
        done
    fi
}

# Prints, sorted, what a generation in that mode ($1, $2 as above) takes from the file system: the
# mode, one line per file below the watched roots (an opaque directory as one line; hidden files and
# `~` backups left out) and one "<sha256>  <path>" line per manifest. Only the paths of the source
# files count, so editing a file changes nothing here, while adding, removing or renaming one does. A
# directory that vanishes during the walk (a branch switch) only makes find complain; the next poll
# sees the settled tree.
watched_inputs_listing() {
    collect_watched_inputs "$1" "$2"
    local extension opaque_tests=()
    for extension in "${OPAQUE_DIRECTORY_EXTENSIONS[@]}"; do
        opaque_tests+=(-o -name "*.$extension")
    done
    {
        printf 'mode %s %s\n' "$1" "$2"
        if [[ ${#WATCHED_ROOTS[@]} -gt 0 ]]; then
            find "${WATCHED_ROOTS[@]}" -name '.*' -prune \
                -o -type d \( "${opaque_tests[@]:1}" \) -print -prune \
                -o -type f ! -name '*~' -print 2>/dev/null || true
        fi
        shasum -a 256 "${WATCHED_MANIFESTS[@]}" 2>/dev/null || true
    } | LC_ALL=C sort
}

# The digest of what a generation in the current mode takes from the file system.
current_watched_inputs_digest() {
    local local_directory=""
    if [[ "$CURRENT_DEPENDENCY_MODE" == local ]]; then
        local_directory="$LOCAL_DEPENDENCIES_DIRECTORY"
    fi
    watched_inputs_listing "$CURRENT_DEPENDENCY_MODE" "$local_directory" | shasum -a 256 | cut -d ' ' -f 1
}

# Records that the workspace was generated for configuration $1 from the inputs whose digest, taken
# before Tuist ran, is $2.
record_generated_workspace() {
    $DRY_RUN && return 0
    printf 'configuration %s\ninputs %s\n' "$1" "$2" > "$GENERATED_WORKSPACE_RECORD"
}

# Generates the workspace against the binary cache of one configuration ($1, $CONFIGURATION by
# default). Building another configuration with it mixes the two: Debug's binaries have no arm64e
# slice, for one, and a Debug-arm64e build against them fails to compile.
generate_workspace() {
    local configuration="${1:-$CONFIGURATION}" inputs_digest
    ensure_dependencies
    if [[ "$CURRENT_DEPENDENCY_MODE" == local ]]; then
        claim_local_checkouts
    fi
    log "Generating $WORKSPACE ($configuration, $CURRENT_DEPENDENCY_MODE dependencies)"
    inputs_digest="$(current_watched_inputs_digest)"
    $DRY_RUN || rm -f "$GENERATED_WORKSPACE_RECORD"
    run_tuist "generate-$configuration" "${TUIST[@]}" generate --no-open --configuration "$configuration" \
        || fail "tuist generate failed"
    assemble_workspace || fail "could not make $WORKSPACE out of $GENERATED_WORKSPACE (above)"
    arrange_project_like_native
    record_generated_workspace "$configuration" "$inputs_digest"
}

# Generates the workspace Xcode opens again on the way out of `build`, `check` and `warm`: for Debug
# and in the recorded dependency mode, whatever this command built or compared.
restore_resting_generation() {
    local inputs_digest
    use_dependency_mode "$DEPENDENCY_MODE"
    log "Generating $WORKSPACE for $RESTING_CONFIGURATION again ($DEPENDENCY_MODE dependencies)"
    inputs_digest="$(current_watched_inputs_digest)"
    $DRY_RUN || rm -f "$GENERATED_WORKSPACE_RECORD"
    if (ensure_dependencies && { [[ "$CURRENT_DEPENDENCY_MODE" != local ]] || claim_local_checkouts; }) \
        && run_tuist "generate-$RESTING_CONFIGURATION" "${TUIST[@]}" generate --no-open --configuration "$RESTING_CONFIGURATION" \
        && assemble_workspace; then
        arrange_project_like_native
        record_generated_workspace "$RESTING_CONFIGURATION" "$inputs_digest"
    else
        warn "generating $WORKSPACE for $RESTING_CONFIGURATION failed; run ./TuistScript.sh generate"
    fi
}

# Makes $WORKSPACE, the workspace Xcode opens, out of $GENERATED_WORKSPACE, the one Tuist writes,
# and writes a file of it only when the file's contents change. Xcode asks "Use Version on Disk" or
# "Keep Xcode Version" every time an open workspace's contents.xcworkspacedata is written, even with
# the same bytes (-[IDEDocumentController responseToExternalChangesToBackingFileForContainer:fileWasRemoved:]
# asks for every IDEWorkspace, and for a project only when it was edited in Xcode). Tuist itself
# leaves a file alone when it would write the same contents, but the layout below is never what it
# would write, so with both writing to one workspace every generation wrote that file twice, changes
# or not. Documentations/ResolvedIssues/2026-12-03-tuist-workspace-reload-prompt-on-every-generation.md.
#
# The layout is the native workspaces': the local packages and the app project at the top level, in
# the order $LAYOUT_WORKSPACE lists their directories, and the third-party projects in the
# Dependencies group Tuist puts them in. That workspace is the Debug one, or in the local dependency
# mode RuntimeViewer-Local.xcworkspace, whose libraries come first. Tuist offers no say in this: it
# sorts the projects by path and nests them in a group per directory below the common ancestor of
# every project, dependencies included (WorkspaceStructureGenerator in Tuist 4.210), so with the
# dependencies outside the checkout the local projects sat under groups for /Volumes and down. The
# workspace takes Tuist's own layout, with a warning, if Tuist's contents are not what this expects.
#
# Besides contents.xcworkspacedata, what Tuist writes into xcshareddata (the shared schemes and the
# workspace settings, not Xcode's swiftpm directory) and each user's xcschememanagement.plist are
# copied, with Tuist's workspace scheme named after $WORKSPACE as before; a shared scheme Tuist no
# longer writes is deleted, as Tuist deletes it. Everything else in $WORKSPACE is Xcode's and stays.
# Both workspaces sit in the checkout's root, so every container: path means the same in either.
assemble_workspace() {
    if $DRY_RUN; then
        log "would make $WORKSPACE out of $GENERATED_WORKSPACE, laid out like $LAYOUT_WORKSPACE"
        return 0
    fi
    # Out of Finder's and the Open panel's sight: opening it would show Tuist's layout and bring the
    # question back.
    chflags hidden "$PROJECT_DIR/$GENERATED_WORKSPACE" 2>/dev/null || true
    python3 - "$PROJECT_DIR" "$GENERATED_WORKSPACE" "$WORKSPACE" "$LAYOUT_WORKSPACE" <<'PYTHON'
import os
import sys
import tempfile
import xml.etree.ElementTree as ElementTree
from xml.sax.saxutils import quoteattr

project_directory, generated_workspace_name, workspace_name, native_workspace_name = sys.argv[1:5]
generated_directory = os.path.join(project_directory, generated_workspace_name)
workspace_directory = os.path.join(project_directory, workspace_name)
CONTENTS = "contents.xcworkspacedata"
# The scheme Tuist makes for the whole workspace is named after it.
generated_workspace_scheme = generated_workspace_name.removesuffix(".xcworkspace") + "-Workspace.xcscheme"
workspace_scheme = workspace_name.removesuffix(".xcworkspace") + "-Workspace.xcscheme"

class ArrangementError(Exception):
    pass

def resolve(location, base):
    """The absolute path of a workspace location: group: is relative to the enclosing group,
    container: to the directory holding the workspace."""
    kind, _, value = location.partition(":")
    if kind == "group":
        return os.path.normpath(os.path.join(base, value))
    if kind == "container":
        return os.path.normpath(os.path.join(project_directory, value))
    if kind == "absolute":
        return os.path.normpath(value)
    raise ArrangementError(f"unexpected location {location!r}")

def file_paths(element, base):
    """The absolute paths of the file references in an element and the groups below it."""
    if element.tag == "FileRef":
        return [resolve(element.get("location", ""), base)]
    if element.tag == "Group":
        directory = resolve(element.get("location", ""), base)
        return [path for child in element for path in file_paths(child, directory)]
    raise ArrangementError(f"unexpected element <{element.tag}>")

def is_dependencies_group(element):
    return element.tag == "Group" and element.get("name") == "Dependencies" and element.get("location") == "container:"

def location_of(path):
    relative = os.path.relpath(path, project_directory)
    return f"absolute:{path}" if relative.startswith("..") else f"group:{relative}"

def file_reference(path, indentation):
    return [f"{indentation}<FileRef", f"{indentation}   location = {quoteattr(location_of(path))}>", f"{indentation}</FileRef>"]

def arranged_contents(generated_contents):
    """Tuist's contents.xcworkspacedata laid out like the native workspace's, and a summary."""
    try:
        generated = ElementTree.fromstring(generated_contents)
        native = ElementTree.parse(os.path.join(project_directory, native_workspace_name, CONTENTS)).getroot()
    except (OSError, ElementTree.ParseError) as error:
        raise ArrangementError(str(error))
    # A native reference is a package directory or a project; either way it names the directory the
    # Tuist project of the same code is generated in.
    native_directories = [os.path.dirname(path) if path.endswith(".xcodeproj") else path
                          for element in native for path in file_paths(element, project_directory)]
    local_paths, dependency_paths = [], []
    for element in generated:
        paths = file_paths(element, project_directory)
        (dependency_paths if is_dependencies_group(element) else local_paths).extend(paths)

    def native_rank(path):
        directory = os.path.dirname(path)
        return native_directories.index(directory) if directory in native_directories else len(native_directories)

    lines = ['<?xml version="1.0" encoding="UTF-8"?>', "<Workspace", '   version = "1.0">']
    # A stable sort: projects in no native directory keep Tuist's order, after the others.
    for path in sorted(local_paths, key=native_rank):
        lines += file_reference(path, "   ")
    if dependency_paths:
        lines += ["   <Group", '      location = "container:"', '      name = "Dependencies">']
        for path in dependency_paths:
            lines += file_reference(path, "      ")
        lines.append("   </Group>")
    lines.append("</Workspace>")
    summary = f"{len(local_paths)} projects in {native_workspace_name}'s order, {len(dependency_paths)} under Dependencies"
    return ("\n".join(lines) + "\n").encode(), summary

def is_copied(relative_path):
    """Whether a file of Tuist's workspace is one Tuist writes, rather than one Xcode would write
    there if somebody opened it."""
    parts = relative_path.split(os.sep)
    if parts[-1] == ".DS_Store":
        return False
    if parts[0] == "xcshareddata":
        return len(parts) > 1 and parts[1] != "swiftpm"
    if parts[0] == "xcuserdata":
        return len(parts) == 4 and parts[2] == "xcschemes" and parts[3] == "xcschememanagement.plist"
    return False

def renamed(relative_path, data):
    """A copied file under its place and with its contents in $WORKSPACE: Tuist's workspace scheme
    keeps the name it had when Tuist wrote it there."""
    directory, name = os.path.split(relative_path)
    if name == generated_workspace_scheme:
        relative_path = os.path.join(directory, workspace_scheme)
    elif name == "xcschememanagement.plist":
        data = data.replace(generated_workspace_scheme.encode(), workspace_scheme.encode())
    return relative_path, data

def write_if_changed(relative_path, data):
    destination = os.path.join(workspace_directory, relative_path)
    try:
        with open(destination, "rb") as handle:
            if handle.read() == data:
                return False
    except FileNotFoundError:
        pass
    os.makedirs(os.path.dirname(destination), exist_ok=True)
    handle = tempfile.NamedTemporaryFile(dir=os.path.dirname(destination), prefix=".TuistScript-", delete=False)
    try:
        with handle:
            handle.write(data)
        os.chmod(handle.name, 0o644)
        os.replace(handle.name, destination)
    finally:
        if os.path.exists(handle.name):
            os.remove(handle.name)
    return True

def assemble():
    try:
        with open(os.path.join(generated_directory, CONTENTS), "rb") as handle:
            generated_contents = handle.read()
    except OSError as error:
        print(f"    {error}; is {generated_workspace_name} still Workspace.swift's name?", file=sys.stderr)
        sys.exit(1)
    try:
        contents, summary = arranged_contents(generated_contents)
    except ArrangementError as error:
        print(f"    {error}", file=sys.stderr)
        print(f"[TuistScript] warning: could not lay {workspace_name} out like {native_workspace_name} (above); it takes Tuist's layout",
              file=sys.stderr)
        contents, summary = generated_contents, "Tuist's layout"

    files = {CONTENTS: contents}
    for directory, _, names in os.walk(generated_directory):
        for name in names:
            relative_path = os.path.relpath(os.path.join(directory, name), generated_directory)
            if is_copied(relative_path):
                with open(os.path.join(generated_directory, relative_path), "rb") as handle:
                    destination, data = renamed(relative_path, handle.read())
                files[destination] = data

    written = [relative_path for relative_path, data in sorted(files.items()) if write_if_changed(relative_path, data)]
    schemes_directory = os.path.join("xcshareddata", "xcschemes")
    removed = []
    if os.path.isdir(os.path.join(workspace_directory, schemes_directory)):
        for name in sorted(os.listdir(os.path.join(workspace_directory, schemes_directory))):
            relative_path = os.path.join(schemes_directory, name)
            if name.endswith(".xcscheme") and relative_path not in files:
                os.remove(os.path.join(workspace_directory, relative_path))
                removed.append(relative_path)

    print(f"    {summary}")
    if written or removed:
        changes = [f"wrote {path}" for path in written] + [f"removed {path}" for path in removed]
        print(f"    {workspace_name}: " + ", ".join(changes))
    else:
        print(f"    {workspace_name}: unchanged, nothing written")

assemble()
PYTHON
}

# Lays the generated app project's navigator out the way $NATIVE_APP_PROJECT's is, and lists the
# targets in its order. Tuist puts every folder in a group called Project, lists the xcconfig files
# it was given instead of the Configurations folder, files the app icons under a Resources group,
# leaves out what no target builds (the test plan, the old service's folder) and sorts the targets by
# name. Each item of the native navigator is matched by where it points and moved to the native
# place; what the native project has and this one does not is added for browsing only, never to a
# target, and a project file never, or Xcode would load it as a subproject. RuntimeViewerServer.xcodeproj,
# whose targets this project builds, is stood in for by the group of their sources. The build
# configurations then name their xcconfig files through the Configurations folder, as the native
# ones do, rather than through file references of their own. What the native project lacks — the
# server targets, the dependencies' products, the frameworks — stays as Tuist made it, after the
# native items, with the referenced projects collected in a Dependencies group. Nothing but the
# navigator, the target order and that one way of naming xcconfig files changes, every file is still
# where it was, and the project keeps Tuist's layout, with a warning, when any of that would not hold.
arrange_project_like_native() {
    if $DRY_RUN; then
        log "would arrange $TUIST_APP_PROJECT like $NATIVE_APP_PROJECT"
        return 0
    fi
    local arranged=true
    python3 - "$PROJECT_DIR/$NATIVE_APP_PROJECT" "$PROJECT_DIR/$TUIST_APP_PROJECT" "$NATIVE_PROJECT_READER" <<'PYTHON' || arranged=false
import copy
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile

native_project, generated_project, native_project_reader = sys.argv[1:4]
# Both projects sit in the same directory, so a path means the same in either.
root_directory = os.path.dirname(native_project)
native_name = os.path.basename(native_project)

NAVIGATION_TYPES = {"PBXGroup", "PBXVariantGroup", "PBXFileReference", "PBXFileSystemSynchronizedRootGroup"}
GROUP_TYPES = {"PBXGroup", "PBXVariantGroup"}
LAYOUT_KEYS = {"children", "name", "path", "sourceTree"}
BROWSING_KEYS = {"isa", "name", "path", "sourceTree", "lastKnownFileType", "explicitFileType", "includeInIndex",
                 "fileEncoding", "indentWidth", "tabWidth", "usesTabs", "wrapsLines", "lineEnding",
                 "explicitFileTypes", "explicitFolders"}

class ArrangementError(Exception):
    pass

def read_project(path):
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", path]))

def is_navigation(item):
    return item.get("isa") in NAVIGATION_TYPES

def label(item):
    return item.get("name") or os.path.basename(item.get("path", ""))

def is_project_file(item, location):
    return item.get("lastKnownFileType") == "wrapper.pb-project" or location[1].endswith(".xcodeproj")

def derived_identifier(seed):
    return hashlib.sha256(f"TuistScript:{seed}".encode()).hexdigest()[:24].upper()

def parents_of(objects):
    parents = {}
    for identifier, item in objects.items():
        if is_navigation(item):
            for child in item.get("children", []):
                if child in parents:
                    raise ArrangementError(f"navigator item {child} has two parents")
                parents[child] = identifier
    return parents

def locations_of(objects):
    """Where every navigator item points: ("local", absolute path) for the file system, (source
    tree, path) for a place only the build knows, such as a product's."""
    parents = parents_of(objects)
    locations = {}
    def resolve(identifier):
        if identifier not in locations:
            item = objects[identifier]
            path = item.get("path", "")
            source_tree = item.get("sourceTree", "<group>")
            if source_tree == "<group>":
                parent = parents.get(identifier)
                kind, base = resolve(parent) if parent else ("local", root_directory)
                locations[identifier] = (kind, os.path.normpath(os.path.join(base, path)))
            elif source_tree in ("SOURCE_ROOT", "<absolute>"):
                locations[identifier] = ("local", os.path.normpath(os.path.join(root_directory, path)))
            else:
                locations[identifier] = (source_tree, path)
        return locations[identifier]
    for identifier, item in objects.items():
        if is_navigation(item):
            resolve(identifier)
    return locations

def node_key(item, location):
    return (item["isa"], location, label(item)) if item["isa"] in GROUP_TYPES else (item["isa"], location)

def strings_outside_navigation(objects):
    """Every string the project holds outside the navigator's parent-child links: whatever names an
    object there still needs it."""
    found = set()
    def collect(value):
        if isinstance(value, dict):
            for child in value.values():
                collect(child)
        elif isinstance(value, list):
            for child in value:
                collect(child)
        else:
            found.add(value)
    for item in objects.values():
        collect({key: value for key, value in item.items() if key != "children"} if is_navigation(item) else item)
    return found

UNQUOTED = re.compile(r"[A-Za-z0-9_.]+")
ESCAPES = {"\\": "\\\\", '"': '\\"', "\n": "\\n", "\t": "\\t", "\r": "\\r"}

def quoted(string):
    if UNQUOTED.fullmatch(string):
        return string
    return '"' + "".join(ESCAPES.get(character, f"\\U{ord(character):04x}" if ord(character) < 0x20 else character)
                         for character in string) + '"'

def serialized(value, indentation=""):
    inner = indentation + "\t"
    if isinstance(value, dict):
        keys = sorted(value, key=lambda key: (key != "isa", key))
        return "{\n" + "".join(f"{inner}{quoted(key)} = {serialized(value[key], inner)};\n" for key in keys) + indentation + "}"
    if isinstance(value, list):
        return "(\n" + "".join(f"{inner}{serialized(element, inner)},\n" for element in value) + indentation + ")"
    if isinstance(value, str):
        return quoted(value)
    raise ArrangementError(f"unexpected value {value!r} in the project file")

def arrange():
    # The native project may be a project.pbxproj or Xcode 27's project.xcproj; the reader hands
    # either over in the shape plutil makes of a project.pbxproj.
    native = json.loads(subprocess.check_output([sys.executable, "-I", native_project_reader, native_project]))
    document = read_project(os.path.join(generated_project, "project.pbxproj"))
    baseline = copy.deepcopy(document)
    native_objects = native["objects"]
    native_root = native_objects[native["rootObject"]]
    objects = document["objects"]
    root = objects[document["rootObject"]]
    for project_root in (native_root, root):
        if project_root.get("projectDirPath") or project_root.get("projectRoot"):
            raise ArrangementError("a project with a projectDirPath or projectRoot of its own")
    native_locations = locations_of(native_objects)
    baseline_locations = locations_of(objects)
    intended_locations = dict(baseline_locations)

    # The targets in the native order; the ones the native project does not have (the server
    # targets, which live in RuntimeViewerServer.xcodeproj) after them, in Tuist's.
    native_target_names = [native_objects[identifier]["name"] for identifier in native_root["targets"]]
    targets_by_name = {objects[identifier]["name"]: identifier for identifier in root["targets"]}
    if len(targets_by_name) != len(root["targets"]):
        raise ArrangementError("two targets share a name")
    root["targets"] = ([targets_by_name[name] for name in native_target_names if name in targets_by_name]
                       + [identifier for identifier in root["targets"] if objects[identifier]["name"] not in native_target_names])

    main_group = objects[root["mainGroup"]]
    for identifier in list(main_group["children"]):
        item = objects[identifier]
        if item["isa"] == "PBXGroup" and item.get("name") == "Project" and "path" not in item:
            position = main_group["children"].index(identifier)
            main_group["children"][position:position + 1] = item.get("children", [])
            del objects[identifier]

    previous_children = {identifier: list(item.get("children", [])) for identifier, item in objects.items() if is_navigation(item)}
    candidates, groups_by_location = {}, {}
    for identifier, item in objects.items():
        if is_navigation(item):
            candidates.setdefault(node_key(item, baseline_locations[identifier]), []).append(identifier)
            if item["isa"] in GROUP_TYPES:
                groups_by_location.setdefault(baseline_locations[identifier], []).append(identifier)
    native_products = {native_objects[identifier].get("productReference"): native_objects[identifier]["name"] for identifier in native_root["targets"]}
    products = {objects[identifier]["name"]: objects[identifier].get("productReference") for identifier in root["targets"]}
    claimed, restored_children, added, stand_ins, left_out = set(), {}, [], [], []

    def unclaimed(identifiers):
        return next((identifier for identifier in identifiers if identifier not in claimed), None)

    def match(native_identifier, native_item, native_location):
        if native_identifier == native_root.get("productRefGroup"):
            return root.get("productRefGroup")
        if native_identifier in native_products:
            return products.get(native_products[native_identifier])
        found = unclaimed(candidates.get(node_key(native_item, native_location), []))
        if found is None and native_location[0] == "local" and is_project_file(native_item, native_location):
            found = unclaimed(groups_by_location.get(("local", os.path.dirname(native_location[1])), []))
            if found:
                stand_ins.append(f"{label(objects[found])} stands in for {label(native_item)}")
        return found

    def add_for_browsing(native_identifier, native_item, native_location):
        if native_item["isa"] not in GROUP_TYPES and (native_location[0] != "local" or not os.path.exists(native_location[1])
                                                      or is_project_file(native_item, native_location)):
            return None
        identifier = derived_identifier(native_identifier)
        if identifier in objects:
            raise ArrangementError(f"identifier {identifier} for {label(native_item)} is taken")
        objects[identifier] = {key: value for key, value in native_item.items() if key in BROWSING_KEYS}
        if "children" in native_item:
            objects[identifier]["children"] = []
        intended_locations[identifier] = native_location
        added.append(label(native_item))
        return identifier

    def restore(native_identifier, identifier=None):
        native_item = native_objects[native_identifier]
        if not is_navigation(native_item):
            return None
        native_location = native_locations[native_identifier]
        identifier = (identifier or match(native_identifier, native_item, native_location)
                      or add_for_browsing(native_identifier, native_item, native_location))
        if identifier is None:
            left_out.append(label(native_item) + (" (product)" if native_location[0] == "BUILT_PRODUCTS_DIR" else ""))
            return None
        if identifier in claimed:
            raise ArrangementError(f"{label(native_item)} matches an item already placed")
        claimed.add(identifier)
        if "children" in native_item:
            restored_children[identifier] = [child for child in map(restore, native_item["children"]) if child]
        return identifier

    restore(native_root["mainGroup"], root["mainGroup"])
    for identifier, item in objects.items():
        if is_navigation(item) and "children" in item:
            item["children"] = restored_children.get(identifier, []) + [child for child in previous_children.get(identifier, []) if child not in claimed]

    # The build configurations name their xcconfig files through the Configurations folder, the
    # way the native ones do, so the folder shows them and no file reference lists them twice.
    folders = [(intended_locations[identifier][1], identifier) for identifier in claimed
               if objects[identifier]["isa"] == "PBXFileSystemSynchronizedRootGroup" and intended_locations[identifier][0] == "local"]
    converted = {}
    for identifier, item in objects.items():
        if item.get("isa") != "XCBuildConfiguration" or "baseConfigurationReference" not in item:
            continue
        kind, path = intended_locations.get(item["baseConfigurationReference"], (None, ""))
        enclosing = [folder for folder in folders if path.startswith(folder[0] + os.sep)]
        if kind != "local" or not enclosing:
            continue
        folder_path, folder = max(enclosing, key=lambda folder: len(folder[0]))
        converted[identifier] = item.pop("baseConfigurationReference")
        item["baseConfigurationReferenceAnchor"] = folder
        item["baseConfigurationReferenceRelativePath"] = os.path.relpath(path, folder_path)
    still_named = strings_outside_navigation(objects)
    removed = {reference for reference in converted.values() if reference not in still_named}
    for identifier in removed:
        del objects[identifier]
    for item in objects.values():
        if is_navigation(item) and "children" in item:
            item["children"] = [child for child in item["children"] if child not in removed]

    project_references = [reference["ProjectRef"] for reference in root.get("projectReferences", [])]
    if project_references:
        group_identifier = derived_identifier("Dependencies")
        group = objects.setdefault(group_identifier, {"isa": "PBXGroup", "children": [], "name": "Dependencies", "sourceTree": "<group>"})
        if group.get("isa") != "PBXGroup" or group.get("name") != "Dependencies":
            raise ArrangementError(f"identifier {group_identifier} for the Dependencies group is taken")
        intended_locations.setdefault(group_identifier, ("local", root_directory))
        for item in objects.values():
            if is_navigation(item) and "children" in item:
                item["children"] = [child for child in item["children"] if child not in project_references and child != group_identifier]
        group["children"] = sorted(project_references, key=lambda identifier: label(objects[identifier]).lower())
        main_group["children"].append(group_identifier)

    def prune(identifier):
        kept = []
        for child in objects[identifier].get("children", []):
            if objects[child]["isa"] == "PBXGroup":
                prune(child)
                if not objects[child]["children"] and child not in restored_children:
                    del objects[child]
                    continue
            kept.append(child)
        objects[identifier]["children"] = kept
    prune(root["mainGroup"])

    display_names = {identifier: label(item) for identifier, item in objects.items() if is_navigation(item)}
    for identifier, parent in parents_of(objects).items():
        item = objects[identifier]
        if item.get("sourceTree", "<group>") != "<group>":
            continue
        kind, path = intended_locations[identifier]
        parent_kind, parent_path = intended_locations[parent]
        if kind != "local" or parent_kind != "local":
            raise ArrangementError(f"cannot move {display_names[identifier]} into a group of another source tree")
        relative_path = os.path.relpath(path, parent_path)
        if relative_path == "." and "path" not in item:
            continue
        item["path"] = relative_path
        if "/" in relative_path and "name" not in item:
            item["name"] = display_names[identifier]

    # Everything but the navigator, the target order and the xcconfig naming is as Tuist wrote it,
    # and every item still points where it did.
    locations = locations_of(objects)
    for identifier, previous in baseline["objects"].items():
        current = objects.get(identifier)
        if identifier in removed:
            continue
        if is_navigation(previous):
            if current is None:
                if previous["isa"] == "PBXGroup":
                    continue
                raise ArrangementError(f"{label(previous)} would go missing")
            if {key: value for key, value in previous.items() if key not in LAYOUT_KEYS} != {key: value for key, value in current.items() if key not in LAYOUT_KEYS}:
                raise ArrangementError(f"{label(previous)} would change more than its place")
            if locations[identifier] != baseline_locations[identifier]:
                raise ArrangementError(f"{label(previous)} would point elsewhere")
        elif identifier == document["rootObject"]:
            if sorted(current["targets"]) != sorted(previous["targets"]) or {**current, "targets": previous["targets"]} != previous:
                raise ArrangementError("the project object would change more than its target order")
        elif identifier in converted:
            unchanged = {key: value for key, value in current.items() if not key.startswith("baseConfigurationReference")}
            anchor_kind, anchor_path = locations[current["baseConfigurationReferenceAnchor"]]
            if (unchanged != {key: value for key, value in previous.items() if key != "baseConfigurationReference"}
                    or os.path.normpath(os.path.join(anchor_path, current["baseConfigurationReferenceRelativePath"])) != baseline_locations[converted[identifier]][1]):
                raise ArrangementError(f"build configuration {current.get('name')} would get another base xcconfig")
        elif current != previous:
            raise ArrangementError(f"{previous.get('isa')} {identifier} would change")
    for identifier in objects.keys() - baseline["objects"].keys():
        if not is_navigation(objects[identifier]) or locations[identifier] != intended_locations[identifier]:
            raise ArrangementError(f"added item {display_names.get(identifier, identifier)} would point elsewhere")
    gone = baseline["objects"].keys() - objects.keys()
    if gone & (strings_outside_navigation(objects) | {child for item in objects.values() for child in item.get("children", [])}):
        raise ArrangementError("an object still in use would be deleted")
    parents, baseline_parents = parents_of(objects), parents_of(baseline["objects"])
    if any(identifier not in parents and identifier in baseline_parents for identifier, item in objects.items() if is_navigation(item)):
        raise ArrangementError("an item would drop out of the navigator")

    summary = [f"targets and navigator in {native_name}'s order" + (" (unchanged)" if document == baseline else "")]
    if added:
        summary.append(f"added for browsing: {', '.join(added)}")
    summary += stand_ins
    if left_out:
        summary.append(f"not in this project: {', '.join(left_out)}")
    if document == baseline:
        print("\n".join(f"    {line}" for line in summary))
        return
    project_file = os.path.join(generated_project, "project.pbxproj")
    handle = tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=generated_project, prefix=".project-", suffix=".pbxproj", delete=False)
    try:
        with handle:
            handle.write("// !$*UTF8*$!\n" + serialized(document) + "\n")
        if read_project(handle.name) != document:
            raise ArrangementError("the rewritten project file does not read back the same")
        os.chmod(handle.name, os.stat(project_file).st_mode & 0o777)
        os.replace(handle.name, project_file)
    finally:
        if os.path.exists(handle.name):
            os.remove(handle.name)
    print("\n".join(f"    {line}" for line in summary))

try:
    arrange()
except (OSError, subprocess.CalledProcessError, json.JSONDecodeError, KeyError, ArrangementError) as error:
    print(f"    {type(error).__name__}: {error}", file=sys.stderr)
    sys.exit(1)
PYTHON
    if ! $arranged; then
        warn "could not arrange $TUIST_APP_PROJECT like $NATIVE_APP_PROJECT (above); it keeps Tuist's layout"
    fi
}

# For the commands that build: generate for $CONFIGURATION, and for Debug in the recorded dependency
# mode again when the script exits, if either differs from what this command generates.
generate_for_this_command() {
    if [[ "$CONFIGURATION" != "$RESTING_CONFIGURATION" || "$CURRENT_DEPENDENCY_MODE" != "$DEPENDENCY_MODE" ]] && ! $DRY_RUN; then
        trap restore_resting_generation EXIT
    fi
    generate_workspace "$CONFIGURATION"
}

# Warms the remote mode's graph whatever the recorded mode: no other third-party package depends on
# the libraries the local mode takes from their checkouts, so that mode uses the same binaries for
# everything else.
warm_cache() {
    use_dependency_mode remote
    ensure_dependencies
    if [[ -n "$STORAGE_ROOT" ]]; then
        # Tuist refuses to start with anything left in it from an earlier run, and never empties it.
        run rm -rf "$TUIST_CACHE_WARM_SCRATCH_DIRECTORY"
        run mkdir -p "$TUIST_CACHE_WARM_SCRATCH_DIRECTORY"
    fi
    log "Building the third-party dependencies into the binary cache ($CONFIGURATION)"
    # Without --cache-profile, `tuist cache warm` ignores the default profile in Tuist.swift and
    # caches every target it can, local ones and SOURCE_DEPENDENCIES included; the simulator
    # payload then breaks its device build.
    run_tuist "warm-$CONFIGURATION" "${TUIST[@]}" cache warm --configuration "$CONFIGURATION" \
        --cache-profile development --no-upload \
        || fail "tuist cache warm failed"
    # A workspace generated before the warm-up still builds the dependencies from source.
    use_dependency_mode "$DEPENDENCY_MODE"
    generate_workspace "$RESTING_CONFIGURATION"
}

# The metadata RunScript.sh stamps into the app, worked out once per run: the two builds of
# `check --build` then carry the same values, even when the first one touches a tracked file.
BUILD_GIT_COMMIT=""
BUILD_GIT_BRANCH=""
BUILD_DATE=""
BUILD_NUMBER=""
stamp_build_metadata() {
    [[ -z "$BUILD_DATE" ]] || return 0
    BUILD_GIT_COMMIT="$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
    BUILD_GIT_BRANCH="$(git symbolic-ref --short HEAD 2>/dev/null || git describe --tags --exact-match 2>/dev/null || echo unknown)"
    BUILD_DATE="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
    BUILD_NUMBER="$(date +"%Y%m%d.%H.%M")"
    if [[ "$BUILD_GIT_COMMIT" != "unknown" ]] && [[ -n "$(git status --porcelain 2>/dev/null || true)" ]]; then
        BUILD_GIT_COMMIT="${BUILD_GIT_COMMIT}-dirty"
    fi
}

# Builds the app from $1 (a workspace) into the DerivedData $2, with the build metadata and the
# architecture setting of RunScript.sh; $3 names the log. The native workspace also gets the
# dependency optimization RunScript.sh gives it, which the Tuist workspace has in its packages'
# settings (Tuist/Package.swift), so that `check --build` compares the same kind of build.
build_app_in() {
    local workspace="$1" derived_data="$2" log_name="$3"
    local dependency_optimization_arguments=()
    if [[ "$workspace" == "$NATIVE_WORKSPACE" && "${TUIST_UNOPTIMIZED_DEPENDENCIES:-}" != 1 ]]; then
        dependency_optimization_arguments=(-xcconfig "$PROJECT_DIR/Configurations/OptimizedDependencies.xcconfig")
    fi
    stamp_build_metadata
    # The ${array[@]+...} form keeps an empty array from tripping `set -u` in the bash 3.2 macOS
    # ships.
    run_logged "$log_name" xcodebuild build \
        -workspace "$workspace" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -destination 'generic/platform=macOS' \
        -derivedDataPath "$derived_data" \
        -skipPackagePluginValidation -skipMacroValidation \
        ${dependency_optimization_arguments[@]+"${dependency_optimization_arguments[@]}"} \
        "CURRENT_PROJECT_VERSION=$BUILD_NUMBER" \
        "RUNTIME_VIEWER_BUILD_DATE=$BUILD_DATE" \
        "RUNTIME_VIEWER_GIT_BRANCH=$BUILD_GIT_BRANCH" \
        "RUNTIME_VIEWER_GIT_COMMIT=$BUILD_GIT_COMMIT" \
        "EXCLUDED_ARCHS=x86_64" \
        || return 1
}

built_app_path() {
    local products_directory="$1/Build/Products/$CONFIGURATION"
    find "$products_directory" -maxdepth 1 -type d -name 'RuntimeViewer*.app' -not -name 'RuntimeViewerCatalystHelper.app' 2>/dev/null | head -1
}

build_command() {
    generate_for_this_command
    local derived_data="$WORK_ROOT/DerivedData/$CONFIGURATION"
    log "Building $SCHEME ($CONFIGURATION)"
    build_app_in "$WORKSPACE" "$derived_data" "build-$CONFIGURATION" || fail "the build failed"
    $DRY_RUN && return 0
    local app_path
    app_path="$(built_app_path "$derived_data")"
    [[ -n "$app_path" ]] || fail "no app under $derived_data/Build/Products/$CONFIGURATION"
    log "app: $app_path"
    if $LAUNCH; then
        run open "$app_path"
    fi
}

# Everything `check` compares is read from evaluated manifests and generated project files, never
# from the Swift sources of the manifests. It compares the remote mode, whatever the recorded one:
# the native projects resolve the libraries at their pins.
check_command() {
    local work_directory="$WORK_ROOT/Check"
    local findings=0
    use_dependency_mode remote
    generate_for_this_command
    $DRY_RUN && { log "would compare the projects, the target lists, the lock files and the trait settings"; return 0; }
    rm -rf "$work_directory"
    mkdir -p "$work_directory/Manifests" "$work_directory/Dependencies"

    log "Reading the manifests"
    dump_tuist_manifest "$work_directory/Manifests/TuistConfig.json" config
    dump_tuist_manifest "$work_directory/Manifests/PackageSettings.json" package --path Tuist
    dump_tuist_manifest "$work_directory/Manifests/Workspace.json" workspace
    local package_directory
    for package_directory in "${LOCAL_PACKAGES[@]}" Tuist; do
        swift package --package-path "$package_directory" --scratch-path "$work_directory/Scratch/$package_directory" \
            dump-package > "$work_directory/Manifests/$package_directory.json" 2> "$work_directory/Manifests/$package_directory.err" \
            || { cat "$work_directory/Manifests/$package_directory.err" >&2; fail "swift package dump-package failed in $package_directory"; }
    done
    # Every dependency's manifest, as the selected Xcode's SwiftPM reads it.
    find "$DEPENDENCIES_DIRECTORY/checkouts" -mindepth 1 -maxdepth 1 -type d -print0 \
        | DUMP_DIRECTORY="$work_directory/Dependencies" xargs -0 -P 8 -n 1 sh -c \
            'swift package --package-path "$1" --scratch-path "$DUMP_DIRECTORY/Scratch/${1##*/}" dump-package > "$DUMP_DIRECTORY/${1##*/}.json" 2>/dev/null || echo "$1" >> "$DUMP_DIRECTORY/failures"' dump
    if [[ -s "$work_directory/Dependencies/failures" ]]; then
        warn "could not read these dependencies' manifests; their trait settings are not checked:"
        sed 's/^/    /' "$work_directory/Dependencies/failures" >&2
    fi

    log "Comparing the projects, the target lists and the trait settings"
    python3 - "$PROJECT_DIR" "$work_directory" "${SOURCE_DEPENDENCIES[@]}" <<'PYTHON' || findings=1
import glob
import json
import os
import re
import subprocess
import sys

project_directory, work_directory = sys.argv[1:3]
source_dependencies = sys.argv[3:]
manifests = os.path.join(work_directory, "Manifests")
findings = []

def finding(message):
    findings.append(message)

def load_json(path):
    with open(path) as handle:
        return json.load(handle)

# MARK: - Project files

class ProjectFile:
    """A project file, its targets and their configurations, with base xcconfig files as paths
    relative to the repository. A native project may be saved as a project.pbxproj or in Xcode 27's
    project.xcproj format; Tuist/ReadNativeProject.py hands either over in the shape plutil makes of
    a project.pbxproj."""

    def __init__(self, relative_path):
        self.relative_path = relative_path
        self.directory = os.path.dirname(os.path.join(project_directory, relative_path))
        output = subprocess.check_output([sys.executable, "-I", os.path.join(project_directory, "Tuist", "ReadNativeProject.py"),
                                          os.path.join(project_directory, relative_path)])
        document = json.loads(output)
        self.objects = document["objects"]
        self.root = self.objects[document["rootObject"]]
        self.parents = {}
        for identifier, item in self.objects.items():
            for child in item.get("children", []):
                self.parents[child] = identifier

    def element_path(self, identifier):
        item = self.objects[identifier]
        path = item.get("path", "")
        source_tree = item.get("sourceTree", "<group>")
        if source_tree == "<absolute>":
            return path
        if source_tree == "SOURCE_ROOT":
            return os.path.normpath(os.path.join(self.directory, path))
        parent = self.parents.get(identifier)
        base = self.element_path(parent) if parent else self.directory
        return os.path.normpath(os.path.join(base, path))

    def configurations(self, configuration_list):
        result = {}
        for identifier in self.objects[configuration_list]["buildConfigurations"]:
            configuration = self.objects[identifier]
            base = None
            if "baseConfigurationReference" in configuration:
                base = self.element_path(configuration["baseConfigurationReference"])
            elif "baseConfigurationReferenceAnchor" in configuration:
                anchor = self.element_path(configuration["baseConfigurationReferenceAnchor"])
                base = os.path.normpath(os.path.join(anchor, configuration["baseConfigurationReferenceRelativePath"]))
            if base:
                base = os.path.relpath(base, project_directory)
            result[configuration["name"]] = (base, configuration["buildSettings"])
        return result

    def project_configurations(self):
        return self.configurations(self.root["buildConfigurationList"])

    def targets(self):
        return {self.objects[identifier]["name"]: self.configurations(self.objects[identifier]["buildConfigurationList"])
                for identifier in self.root["targets"]}

native_projects = {
    "RuntimeViewerUsingAppKit": ProjectFile("RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit.xcodeproj"),
    "RuntimeViewerServer": ProjectFile("RuntimeViewerServer/RuntimeViewerServer.xcodeproj"),
}
tuist_project = ProjectFile("RuntimeViewerUsingAppKit/RuntimeViewer-Tuist.xcodeproj")

# Native targets the Tuist workspace leaves out on purpose.
NOT_MIRRORED = {
    "com.JH.RuntimeViewerService": "the old privileged helper, no longer embedded",
    "RuntimeViewerMobileServer": "the iOS-family payload for the iOS apps and the XCFramework",
}
TUIST_CONFIGURATIONS = ["Debug", "Debug-arm64e", "Release"]

native_targets = {}
for project_name, project in native_projects.items():
    for target_name, configurations in project.targets().items():
        if target_name not in NOT_MIRRORED:
            native_targets[target_name] = (project_name, configurations)

# The native targets set nothing in their project files: every setting is in their xcconfig, which
# the Tuist targets share.
for target_name, (project_name, configurations) in sorted(native_targets.items()):
    for configuration_name, (base, settings) in configurations.items():
        if settings:
            finding(f"{project_name}.xcodeproj: target {target_name} ({configuration_name}) sets {', '.join(sorted(settings))} "
                    f"in the project file. Move it to {base or 'an xcconfig under Configurations/'}, which the Tuist project shares.")
        if not base or not base.startswith("Configurations/"):
            finding(f"{project_name}.xcodeproj: target {target_name} ({configuration_name}) has no base xcconfig under Configurations/.")

appkit_project_configurations = native_projects["RuntimeViewerUsingAppKit"].project_configurations()
for configuration_name, (base, settings) in appkit_project_configurations.items():
    if settings:
        finding(f"RuntimeViewerUsingAppKit.xcodeproj sets {', '.join(sorted(settings))} at the project level ({configuration_name}). "
                f"Move it to {base}, which the Tuist project shares.")

# The Tuist project uses the same files, configuration by configuration.
tuist_project_configurations = tuist_project.project_configurations()
for configuration_name in TUIST_CONFIGURATIONS:
    native_base = appkit_project_configurations.get(configuration_name, (None, {}))[0]
    tuist_base, tuist_settings = tuist_project_configurations.get(configuration_name, (None, {}))
    if tuist_base != native_base:
        finding(f"Project level, {configuration_name}: the Tuist project uses {tuist_base}, the native one {native_base}.")
    if tuist_settings:
        finding(f"Project level, {configuration_name}: the Tuist project sets {', '.join(sorted(tuist_settings))} itself.")

def read_xcconfig(relative_path, values=None, optional=False):
    """The assignments of an xcconfig and the files it includes, as written (not expanded)."""
    values = {} if values is None else values
    path = os.path.join(project_directory, relative_path)
    if not os.path.exists(path):
        if not optional:
            finding(f"{relative_path} does not exist.")
        return values
    with open(path) as handle:
        for line in handle:
            include = re.match(r'\s*#include(\?)?\s+"([^"]+)"', line)
            if include:
                read_xcconfig(os.path.normpath(os.path.join(os.path.dirname(relative_path), include.group(2))), values, bool(include.group(1)))
                continue
            line = line.split("//")[0].strip()
            if "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key.strip()] = " ".join(value.split())
    return values

def normalized(value):
    return " ".join(value) if isinstance(value, list) else " ".join(str(value).split())

# Settings the Tuist targets may set themselves, and how.
HANDED_BACK = {"SDKROOT", "TARGETED_DEVICE_FAMILY", "SUPPORTS_MACCATALYST", "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD", "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD"}
TUIST_ONLY = {
    "DISABLE_MANUAL_TARGET_ORDER_BUILD_WARNING": "YES",
    "SWIFT_INSTALL_MODULE": "NO",
    "SWIFT_INSTALL_OBJC_HEADER": "NO",
    "ONLY_ACTIVE_ARCH": "YES",
}
# Tuist's own linking settings. Wherever the xcconfig files also set one, Tuist's value has to add
# to theirs ($(inherited) first) rather than replace it.
APPENDED = {"FRAMEWORK_SEARCH_PATHS", "HEADER_SEARCH_PATHS", "LIBRARY_SEARCH_PATHS", "SWIFT_INCLUDE_PATHS", "OTHER_SWIFT_FLAGS",
            "OTHER_CFLAGS", "OTHER_LDFLAGS", "LD_RUNPATH_SEARCH_PATHS", "EXCLUDED_SOURCE_FILE_NAMES", "SWIFT_LOAD_BINARY_MACROS",
            "GCC_PREPROCESSOR_DEFINITIONS", "SWIFT_ACTIVE_COMPILATION_CONDITIONS"}

def configured_values(target_base, configuration_name):
    """What the xcconfig files of a target configuration and of its project level assign."""
    project_base = tuist_project_configurations.get(configuration_name, (None, {}))[0]
    values = dict(read_xcconfig(project_base)) if project_base else {}
    if target_base:
        values.update(read_xcconfig(target_base))
    return values

def first_element(value):
    if isinstance(value, list):
        return value[0] if value else ""
    return value.split()[0] if value.split() else ""

tuist_targets = tuist_project.targets()
for target_name in sorted(set(native_targets) - set(tuist_targets)):
    finding(f"Target {target_name} of {native_targets[target_name][0]}.xcodeproj has no counterpart in RuntimeViewerUsingAppKit/Project.swift.")
for target_name in sorted(set(tuist_targets) - set(native_targets)):
    finding(f"Target {target_name} of RuntimeViewerUsingAppKit/Project.swift has no counterpart in the native projects.")
for target_name in sorted(set(native_targets) & set(tuist_targets)):
    native_configurations = native_targets[target_name][1]
    for configuration_name in TUIST_CONFIGURATIONS:
        native_base = native_configurations.get(configuration_name, (None, {}))[0]
        tuist_base, settings = tuist_targets[target_name].get(configuration_name, (None, {}))
        if tuist_base != native_base:
            finding(f"Target {target_name} ({configuration_name}): the Tuist project uses {tuist_base}, the native one {native_base}.")
        for key, value in sorted(settings.items()):
            name = key.split("[")[0]
            if name in HANDED_BACK or (name == "PRODUCT_NAME" and value == "${inherited}"):
                if value != "${inherited}":
                    finding(f"Target {target_name} ({configuration_name}): the Tuist project sets {key} = {value}; expected ${{inherited}}.")
            elif name == "PRODUCT_NAME":
                if "$(" in value:
                    finding(f"Target {target_name} ({configuration_name}): PRODUCT_NAME = {value}.")
            elif name == "PRODUCT_BUNDLE_IDENTIFIER":
                if value != "$(inherited)":
                    finding(f"Target {target_name} ({configuration_name}): PRODUCT_BUNDLE_IDENTIFIER = {value}; expected $(inherited).")
            elif name in TUIST_ONLY:
                if value != TUIST_ONLY[name]:
                    finding(f"Target {target_name} ({configuration_name}): {key} = {value}; expected {TUIST_ONLY[name]}.")
            elif name in APPENDED:
                if first_element(value) != "$(inherited)" and key in configured_values(tuist_base, configuration_name):
                    finding(f"Target {target_name} ({configuration_name}): the Tuist project's {key} replaces the xcconfig's value instead of adding to it.")
            else:
                finding(f"Target {target_name} ({configuration_name}): the Tuist project sets {key} = {value}, which the native target does not.")

# Tuist links the packages as static libraries; without -ObjC the linker leaves out code the runtime
# looks up by name (packageLinkingSettings in RuntimeViewerUsingAppKit/Project.swift).
def linker_flags(value):
    return value if isinstance(value, list) else str(value).split()

for target_name, configurations in sorted(tuist_targets.items()):
    for configuration_name in TUIST_CONFIGURATIONS:
        settings = configurations.get(configuration_name, (None, {}))[1]
        if "-ObjC" not in linker_flags(settings.get("OTHER_LDFLAGS", [])):
            finding(f"Target {target_name} ({configuration_name}): OTHER_LDFLAGS lacks -ObjC; see packageLinkingSettings in RuntimeViewerUsingAppKit/Project.swift.")

# MARK: - The two project levels

# The Tuist project builds the two payloads under RuntimeViewerUsingAppKit's project level; the
# native one under RuntimeViewerServer's. Whatever the two levels set differently, the payloads'
# own xcconfig has to settle.
SETTLED_ELSEWHERE = {
    ("RuntimeViewerSimulatorServer", "MACOSX_DEPLOYMENT_TARGET"): "an iOS Simulator product does not use it",
}
server_project_configurations = native_projects["RuntimeViewerServer"].project_configurations()
for configuration_name in TUIST_CONFIGURATIONS:
    server_base, server_settings = server_project_configurations[configuration_name]
    server_level = read_xcconfig(server_base) if server_base else {}
    server_level.update({key: normalized(value) for key, value in server_settings.items()})
    appkit_level = read_xcconfig(appkit_project_configurations[configuration_name][0])
    differing = {key for key in server_level.keys() | appkit_level.keys() if server_level.get(key) != appkit_level.get(key)}
    for target_name in ("RuntimeViewerServer", "RuntimeViewerSimulatorServer"):
        target_base = native_targets[target_name][1][configuration_name][0]
        target_level = read_xcconfig(target_base)
        for key in sorted(differing - set(target_level)):
            if (target_name, key) in SETTLED_ELSEWHERE:
                continue
            finding(f"{key} ({configuration_name}) is {server_level.get(key, 'unset')} at RuntimeViewerServer.xcodeproj's project level and "
                    f"{appkit_level.get(key, 'unset')} at RuntimeViewerUsingAppKit.xcodeproj's, and {target_base} does not settle it; "
                    f"the Tuist project builds {target_name} under the latter.")

# MARK: - Target lists

def package_manifest(name):
    return load_json(os.path.join(manifests, f"{name}.json"))

local_packages = {name: package_manifest(name) for name in ("RuntimeViewerCore", "RuntimeViewerPackages", "RuntimeViewerMCP", "RuntimeViewerCommandLine")}
expected_source_targets, expected_bundles, expected_tests, expected_macos_products = set(), set(), set(), set()
for directory, manifest in local_packages.items():
    for target in manifest["targets"]:
        if target["type"] == "regular":
            expected_source_targets.add(target["name"])
            if target.get("resources"):
                expected_bundles.add(f"{manifest['name']}_{target['name']}")
        elif target["type"] == "test":
            expected_tests.add(target["name"])
    if directory != "RuntimeViewerCore":
        for product in manifest["products"]:
            if "library" in product["type"]:
                expected_macos_products.add(product["name"])

def compare(description, actual, expected):
    for name in sorted(expected - actual):
        finding(f"{description}: {name} is missing.")
    for name in sorted(actual - expected):
        finding(f"{description}: {name} is not a target of the local packages any more.")

# The third-party packages the cache profile keeps as source: every library and macro target of
# theirs (and the bundle Tuist makes for one with resources), as the selected Xcode's SwiftPM reads
# their checked-out manifests.
expected_dependency_targets, unread_source_dependencies = set(), []
for directory in source_dependencies:
    try:
        manifest = load_json(os.path.join(work_directory, "Dependencies", f"{directory}.json"))
    except (OSError, ValueError):
        unread_source_dependencies.append(directory)
        finding(f"Tuist.swift, sourceDependencyTargetNames: the manifest of {directory} could not be read; "
                f"is it still a dependency? (SOURCE_DEPENDENCIES in TuistScript.sh names the packages)")
        continue
    for target in manifest["targets"]:
        if target["type"] in ("regular", "macro"):
            expected_dependency_targets.add(target["name"])
            if target.get("resources"):
                expected_dependency_targets.add(f"{manifest['name']}_{target['name']}")

configuration = load_json(os.path.join(manifests, "TuistConfig.json"))
profiles = configuration["project"]["tuist"]["cacheOptions"]["profiles"]["profileByName"]
cache_exceptions = {query["named"] for query in profiles["development"]["exceptTargetQueries"] if "named" in query}
# Tuist.swift hands the profile both lists as one, so a name no package has any more is reported
# against Tuist.swift as a whole.
for name in sorted((expected_source_targets | expected_bundles) - cache_exceptions):
    finding(f"Tuist.swift, localPackageTargetNames: {name} is missing.")
for name in sorted(expected_dependency_targets - cache_exceptions):
    finding(f"Tuist.swift, sourceDependencyTargetNames: {name} is missing.")
if not unread_source_dependencies:
    for name in sorted(cache_exceptions - expected_source_targets - expected_bundles - expected_dependency_targets):
        finding(f"Tuist.swift: the cache exception {name} is no longer a target of the local packages or of "
                f"{', '.join(source_dependencies)}.")

# Exceptions match target names in every package, so a dependency outside SOURCE_DEPENDENCIES with a
# target of the same name would quietly be kept as source too.
for path in sorted(glob.glob(os.path.join(work_directory, "Dependencies", "*.json"))):
    if os.path.basename(path)[:-5] in source_dependencies:
        continue
    try:
        manifest = load_json(path)
    except (OSError, ValueError):
        continue
    for target in manifest.get("targets", []):
        if target["type"] != "test" and target["name"] in expected_dependency_targets:
            finding(f"Tuist.swift, sourceDependencyTargetNames: {target['name']} is also a target of {manifest['name']}, "
                    f"which the cache profile then keeps as source as well.")

package_settings = load_json(os.path.join(manifests, "PackageSettings.json"))
warning_targets = {name for name, settings in package_settings["targetSettings"].items()
                   if settings.get("base", {}).get("SWIFT_SUPPRESS_WARNINGS")}
compare("LocalPackages.sourceTargetNames (Tuist/ProjectDescriptionHelpers)", warning_targets, expected_source_targets)
compare("LocalPackages.macOSOnlyProductNames (Tuist/ProjectDescriptionHelpers)", set(package_settings["productDestinations"]), expected_macos_products)

workspace = load_json(os.path.join(manifests, "Workspace.json"))
tested = set()
for scheme in workspace["schemes"]:
    for testable in (scheme.get("testAction") or {}).get("targets", []):
        tested.add(testable["target"]["targetName"])
compare("Workspace.swift, the test scheme", tested, expected_tests | {"RuntimeViewerSourceEditorBridgeTests"})

# SwiftPM builds test targets for at least macOS 14.0 (what XCTest and Swift Testing require);
# Tuist keeps the package's own minimum, so a package declaring less needs its tests raised.
def version_tuple(version):
    return tuple(int(part) for part in str(version).split(".") if part.isdigit())

for directory, manifest in local_packages.items():
    declared = next((platform["version"] for platform in manifest.get("platforms") or [] if platform["platformName"] == "macos"), "10.13")
    if version_tuple(declared) >= (14, 0):
        continue
    for target in manifest["targets"]:
        if target["type"] != "test":
            continue
        value = (package_settings["targetSettings"].get(target["name"], {}).get("base", {}).get("MACOSX_DEPLOYMENT_TARGET") or {})
        raised = (value.get("string") or {}).get("_0")
        if not raised or version_tuple(raised) < (14, 0):
            finding(f"{target['name']} ({directory} declares macOS {declared}) needs MACOSX_DEPLOYMENT_TARGET 14.0 in Tuist/Package.swift's targetSettings, as SwiftPM gives it.")

for target_name in sorted(expected_tests):
    value = package_settings["targetSettings"].get(target_name, {}).get("base", {}).get("OTHER_LDFLAGS") or {}
    flags = (value.get("array") or {}).get("_0") or ((value.get("string") or {}).get("_0") or "").split()
    if "-ObjC" not in flags:
        finding(f"{target_name}: OTHER_LDFLAGS lacks -ObjC in Tuist/Package.swift's targetSettings; see localTestTargetSettings.")

# MARK: - Settings the packages condition on traits alone

# Tuist drops every package setting whose only condition is a trait. Work out which traits are
# enabled, the way SwiftPM does, from Tuist/Package.swift down; every such setting of an enabled
# trait has to be restated in PackageSettings.targetSettings.
dependency_manifests = {}
for path in glob.glob(os.path.join(work_directory, "Dependencies", "*.json")):
    try:
        manifest = load_json(path)
    except (OSError, ValueError):
        continue
    dependency_manifests[os.path.basename(path)[:-5].lower()] = manifest
for directory, manifest in local_packages.items():
    dependency_manifests[directory.lower()] = manifest
root_manifest = package_manifest("Tuist")

def expand(manifest, traits):
    """A package's enabled traits, with "default" and the traits each one enables."""
    definitions = {trait["name"]: trait.get("enabledTraits", []) for trait in manifest.get("traits") or []}
    pending, enabled = list(traits), set()
    while pending:
        trait = pending.pop()
        if trait in enabled:
            continue
        enabled.add(trait)
        pending.extend(definitions.get(trait, []))
    return enabled

def requested_traits(dependency, enabled):
    traits = dependency.get("traits")
    if traits is None:
        return {"default"}
    requested = set()
    for trait in traits:
        condition = (trait.get("condition") or {}).get("traits")
        if not condition or enabled & set(condition):
            requested.add(trait["name"])
    return requested

def dependencies_of(manifest):
    for dependency in manifest.get("dependencies", []):
        for entries in dependency.values():
            for entry in entries:
                if isinstance(entry, dict) and entry.get("identity"):
                    yield entry

enabled_traits = {}
pending = [(entry["identity"], requested_traits(entry, set())) for entry in dependencies_of(root_manifest)]
while pending:
    identity, traits = pending.pop()
    manifest = dependency_manifests.get(identity)
    if manifest is None:
        continue
    enabled = expand(manifest, traits)
    if enabled <= enabled_traits.get(identity, set()):
        continue
    enabled_traits[identity] = enabled_traits.get(identity, set()) | enabled
    for entry in dependencies_of(manifest):
        pending.append((entry["identity"], requested_traits(entry, enabled_traits[identity])))

restated = package_settings["targetSettings"]
def restated_values(target_name, key):
    value = (restated.get(target_name, {}).get("base", {}).get(key) or {})
    if "array" in value:
        return value["array"]["_0"]
    if "string" in value:
        return value["string"]["_0"].split()
    return []

for identity, manifest in sorted(dependency_manifests.items()):
    for target in manifest.get("targets", []):
        if target["type"] == "test":
            continue
        for setting in target.get("settings") or []:
            condition = setting.get("condition") or {}
            traits = set(condition.get("traits") or [])
            if not traits or condition.get("platformNames") or condition.get("config"):
                continue
            if not traits & enabled_traits.get(identity, set()):
                continue
            kind = setting.get("kind", {})
            definition = (kind.get("define") or {}).get("_0")
            if definition is None:
                finding(f"{manifest['name']}, target {target['name']}: a {setting.get('tool')} setting conditioned on the enabled "
                        f"trait(s) {', '.join(sorted(traits))} ({json.dumps(kind)}) is dropped by Tuist; restate it in Tuist/Package.swift.")
                continue
            name = definition.split("=")[0]
            key = "SWIFT_ACTIVE_COMPILATION_CONDITIONS" if setting.get("tool") == "swift" else "GCC_PREPROCESSOR_DEFINITIONS"
            values = restated_values(target["name"], key)
            if not any(value == definition or value.split("=")[0] == name for value in values):
                finding(f"{manifest['name']}, target {target['name']}: {name} ({setting.get('tool')}), defined when the enabled trait(s) "
                        f"{', '.join(sorted(traits))} are on, is missing from Tuist/Package.swift's targetSettings[\"{target['name']}\"] {key}.")

if findings:
    print("\n".join(f"    {message}" for message in findings))
    sys.exit(1)
print("    the projects, the target lists and the trait settings agree")
PYTHON

    log "Comparing the lock files"
    if compare_lock_files; then
        echo "    $TUIST_PACKAGE_RESOLVED agrees with $NATIVE_PACKAGE_RESOLVED"
    else
        echo "    $LOCK_FILE_HINT"
        findings=1
    fi

    if $CHECK_BUILD; then
        check_builds || findings=1
    fi

    if [[ $findings -ne 0 ]]; then
        fail "the Tuist description and the native projects disagree (above)"
    fi
    log "Done: the Tuist description agrees with the native projects."
}

# Fails when an object file of one of our own targets in a Debug build defines an async back deployment
# thunk, which its async function pointer (a symbol ending in TwBTu) gives away. In the Debug
# configurations our targets build for the systems that carry the Swift 6.0 runtime and should define
# none: beside the third-party packages' -O copies of a thunk, the linker can pair our -Onone thunk code
# with their smaller context size, and the thunk then overruns its context
# (Configurations/OptimizedDependencies.xcconfig, proposal debug-concurrency-thunk-deployment-floor).
# A synchronous thunk has no context size of its own to disagree with, and Release builds every package
# -O, so neither is checked; nor is a build with TUIST_UNOPTIMIZED_DEPENDENCIES=1, where every package
# is -Onone too and every copy of a thunk is alike. An object file nm cannot read fails the check
# rather than passing it.
check_back_deployment_thunks() {
    local derived_data="$1" label="$2"
    [[ "$CONFIGURATION" == Debug* ]] || return 0
    if [[ "${TUIST_UNOPTIMIZED_DEPENDENCIES:-}" == 1 ]]; then
        log "    $label: the packages build unoptimized, so every copy of a back deployment thunk is alike; not checked"
        return 0
    fi
    local intermediates="$derived_data/Build/Intermediates.noindex"
    # Our targets' object directories, by the targets' names as Configurations/OptimizedDependencies.xcconfig
    # lists them.
    local our_objects_directory='/(RuntimeViewer[^/]*|runtime-viewer-cli|com\.mxiris\.runtimeviewer\.service|com\.JH\.RuntimeViewerService)\.build/Objects-normal/[^/]+/'
    # The objects the last build linked, as each target's LinkFileList names them: an object of a source
    # since deleted or renamed stays in the directory and is no part of the product. A list also names
    # what the target links from elsewhere (a native target's lists the packages' objects), so only the
    # entries in our targets' own object directories count.
    local link_file_lists objects=""
    link_file_lists=$(find -E "$intermediates" -regex ".*${our_objects_directory}[^/]+\.LinkFileList" 2>/dev/null)
    if [[ -n "$link_file_lists" ]]; then
        objects=$(tr '\n' '\0' <<<"$link_file_lists" | xargs -0 cat | grep -E "${our_objects_directory}[^/]+\.o$" | sort -u || true)
    fi
    if [[ -z "$objects" ]]; then
        warn "$label: found no object file of our targets in the link file lists under $intermediates to look for back deployment thunks in"
        return 1
    fi
    local symbols nm_status
    symbols=$(tr '\n' '\0' <<<"$objects" | xargs -0 nm -A 2>&1)
    nm_status=$?
    if [[ $nm_status -ne 0 ]]; then
        warn "$label: nm could not read every object file of our targets (exit status $nm_status):"
        grep -E '^(nm|.*error)' <<<"$symbols" | head -5 | sed 's/^/    /' >&2
        return 1
    fi
    # `<path>: <address> <type> <name>`, with the path whole even when it holds spaces.
    local definitions
    definitions=$(sed -nE 's/^(.*): [0-9a-f]+ [sSdD] (_\$s.*TwBTu)$/\1: \2/p' <<<"$symbols" \
        | sed "s|^$intermediates/||" | sort -u)
    if [[ -n "$definitions" ]]; then
        warn "$label: object files of our own targets define async back deployment thunks; in the Debug configurations they build for macOS 15.0, iOS 18.0, tvOS 18.0 and visionOS 2.0 (Configurations/AGENTS.md):"
        sed 's/^/    /' <<<"$definitions" >&2
        return 1
    fi
    log "    $label: none of the $(wc -l <<<"$objects" | tr -d ' ') object files of our targets defines an async back deployment thunk"
}

# Builds the app with both workspaces and compares what they produce: the files in the bundle, the
# Info.plist of every bundle in it, and the platform and architectures of every executable; then looks
# for async back deployment thunks in our own object files (check_back_deployment_thunks).
check_builds() {
    local native_derived_data="$WORK_ROOT/DerivedData/Check-Native-$CONFIGURATION"
    local tuist_derived_data="$WORK_ROOT/DerivedData/Check-Tuist-$CONFIGURATION"
    local findings=0
    log "Building $SCHEME ($CONFIGURATION) with $NATIVE_WORKSPACE"
    build_app_in "$NATIVE_WORKSPACE" "$native_derived_data" "check-native-$CONFIGURATION" || { warn "the native build failed"; return 1; }
    log "Building $SCHEME ($CONFIGURATION) with $WORKSPACE"
    build_app_in "$WORKSPACE" "$tuist_derived_data" "check-tuist-$CONFIGURATION" || { warn "the Tuist build failed"; return 1; }
    log "Looking for back deployment thunks in our object files"
    check_back_deployment_thunks "$native_derived_data" "the native build" || findings=1
    check_back_deployment_thunks "$tuist_derived_data" "the Tuist build" || findings=1
    log "Comparing the two apps"
    python3 - "$(built_app_path "$native_derived_data")" "$(built_app_path "$tuist_derived_data")" <<'PYTHON' || findings=1
import os
import plistlib
import subprocess
import sys

native_app, tuist_app = sys.argv[1:3]
findings = []

# Known differences, each compared some other way or not at all:
# - the service plugin is a framework in the Tuist project (Tuist does not link static packages
#   into a bundle), so it has a versioned layout instead of a flat one;
# - RxSwift also declares a dynamic product, and Tuist builds it as a dynamic framework where
#   SwiftPM links it statically, so its privacy manifest moves from a resource bundle into it;
# - third-party frameworks are built by SwiftPM in one and by Tuist in the other: their slices
#   and identifiers differ, so only their presence is compared;
# - Tuist writes the Info.plist of the packages' resource bundles itself;
# - SwiftPM's Bundle.module accessor defines a <package>_<target>_SWIFTPM_MODULE_BUNDLER_FINDER class,
#   which Tuist's own resource accessors do without;
# - on a Mac with the LookInside monorepo the native build links the server from its local override,
#   statically, while the Tuist build always embeds the release's LookInsideServer.framework.
PLUGIN = "Contents/PlugIns/RuntimeViewerServicePlugin.bundle/"
ONLY_NATIVE = ("Contents/Resources/RxSwift_RxSwift.bundle/",)
ONLY_TUIST = ("Contents/Frameworks/RxSwift.framework/", "Contents/Frameworks/LookInsideServer.framework/")
THIRD_PARTY_FRAMEWORKS = "Contents/Frameworks/"
RESOURCE_BUNDLE_KEYS = {"CFBundleIdentifier", "CFBundleShortVersionString", "NSHumanReadableCopyright"}

def is_package_resource_bundle(relative):
    parts = relative.split("/")
    return len(parts) > 2 and parts[1] == "Resources" and parts[2].endswith(".bundle") and "_" in parts[2]

def files(app):
    result = set()
    for directory, directories, names in os.walk(app):
        for name in names + [d for d in directories if os.path.islink(os.path.join(directory, d))]:
            relative = os.path.relpath(os.path.join(directory, name), app)
            if relative.startswith(PLUGIN) or "/_CodeSignature/" in f"/{relative}" or relative.endswith(".DS_Store"):
                continue
            result.add(relative)
    return result

native_files, tuist_files = files(native_app), files(tuist_app)
for relative in sorted(native_files - tuist_files):
    if not relative.startswith(ONLY_NATIVE):
        findings.append(f"only the native app has {relative}")
for relative in sorted(tuist_files - native_files):
    if not relative.startswith(ONLY_TUIST):
        findings.append(f"only the Tuist app has {relative}")

IGNORED_KEYS = {"CFBundleVersion", "BuildMachineOSBuild", "RuntimeViewerBuildDate"}
for relative in sorted(native_files & tuist_files):
    if relative.startswith(THIRD_PARTY_FRAMEWORKS):
        continue
    if relative.endswith("Info.plist") or relative.endswith(".plist"):
        try:
            with open(os.path.join(native_app, relative), "rb") as handle:
                native_plist = plistlib.load(handle)
            with open(os.path.join(tuist_app, relative), "rb") as handle:
                tuist_plist = plistlib.load(handle)
        except Exception:
            continue
        if isinstance(native_plist, dict) and isinstance(tuist_plist, dict):
            ignored = IGNORED_KEYS | (RESOURCE_BUNDLE_KEYS if is_package_resource_bundle(relative) else set())
            for key in sorted((native_plist.keys() | tuist_plist.keys()) - ignored):
                if native_plist.get(key) != tuist_plist.get(key):
                    findings.append(f"{relative}: {key} is {native_plist.get(key)!r} in the native app and {tuist_plist.get(key)!r} in the Tuist app")

def objective_c_classes(path):
    """The Objective-C classes a Mach-O file defines, read from its first architecture."""
    try:
        architecture = subprocess.check_output(["lipo", "-archs", path], stderr=subprocess.DEVNULL, text=True).split()[0]
    except (subprocess.CalledProcessError, IndexError):
        return set()
    output = subprocess.run(["nm", "-m", "-arch", architecture, path], capture_output=True, text=True).stdout
    return {line.split("_OBJC_CLASS_$_", 1)[1] for line in output.splitlines()
            if "_OBJC_CLASS_$_" in line and "(undefined)" not in line}

def framework_binary(framework_path):
    name = os.path.basename(framework_path.rstrip("/"))[:-len(".framework")]
    for candidate in (os.path.join(framework_path, "Versions/A", name), os.path.join(framework_path, name)):
        if os.path.isfile(candidate) and not os.path.islink(candidate):
            return candidate
    return None

# The classes of the frameworks only the Tuist build embeds (RxSwift's, LookInsideServer's) moved
# there, so they are not missing from the binaries that linked them statically before.
classes_in_tuist_only_frameworks = set()
for prefix in ONLY_TUIST:
    binary = framework_binary(os.path.join(tuist_app, prefix))
    if binary:
        classes_in_tuist_only_frameworks |= objective_c_classes(binary)

# Code the runtime looks up by name is what a static link can leave out without failing the link.
def compare_objective_c_classes(relative, native_path, tuist_path):
    missing = sorted(name for name in objective_c_classes(native_path) - objective_c_classes(tuist_path) - classes_in_tuist_only_frameworks
                     if not name.endswith("_SWIFTPM_MODULE_BUNDLER_FINDER"))
    if missing:
        findings.append(f"{relative}: the Tuist build leaves out {len(missing)} Objective-C class(es) the native one links, "
                        f"such as {', '.join(missing[:8])}")

def describe_binary(path):
    """Architectures, platforms, signing identifier and entitlements of a Mach-O file."""
    try:
        architectures = subprocess.check_output(["lipo", "-archs", path], stderr=subprocess.DEVNULL, text=True).split()
        platforms = subprocess.check_output(["vtool", "-show-build", path], stderr=subprocess.DEVNULL, text=True)
    except subprocess.CalledProcessError:
        return None
    signature = subprocess.run(["codesign", "-dv", path], capture_output=True, text=True).stderr
    identifier = next((line.split("=", 1)[1] for line in signature.splitlines() if line.startswith("Identifier=")), None)
    entitlements_output = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", path], capture_output=True).stdout
    try:
        entitlements = plistlib.loads(entitlements_output) if entitlements_output.strip() else {}
    except Exception:
        entitlements = {"unreadable": True}
    return (sorted(architectures), sorted({line.split()[-1] for line in platforms.splitlines() if line.strip().startswith("platform")}),
            identifier, entitlements)

for relative in sorted(native_files & tuist_files):
    native_path = os.path.join(native_app, relative)
    if relative.startswith(THIRD_PARTY_FRAMEWORKS):
        continue
    if os.path.islink(native_path) or not os.access(native_path, os.X_OK) or os.path.isdir(native_path):
        continue
    native_description = describe_binary(native_path)
    if native_description is None:
        continue
    tuist_description = describe_binary(os.path.join(tuist_app, relative))
    if native_description != tuist_description:
        findings.append(f"{relative}: {native_description} in the native app, {tuist_description} in the Tuist app")
    compare_objective_c_classes(relative, native_path, os.path.join(tuist_app, relative))

# The plugin, whose layout differs: its executable and the Info.plist keys the shells rely on.
def plugin_parts(app, executable, info_plist):
    executable_path, info_plist_path = os.path.join(app, PLUGIN, executable), os.path.join(app, PLUGIN, info_plist)
    if not os.path.exists(executable_path) or not os.path.exists(info_plist_path):
        return None, None
    with open(info_plist_path, "rb") as handle:
        plist = plistlib.load(handle)
    return describe_binary(executable_path), {key: plist.get(key) for key in ("CFBundleIdentifier", "CFBundleExecutable", "NSPrincipalClass", "CFBundleShortVersionString")}

native_plugin = plugin_parts(native_app, "Contents/MacOS/RuntimeViewerServicePlugin", "Contents/Info.plist")
tuist_plugin = plugin_parts(tuist_app, "Versions/A/RuntimeViewerServicePlugin", "Versions/A/Resources/Info.plist")
if native_plugin[0] is None or tuist_plugin[0] is None:
    findings.append(f"the service plugin is missing (native: {native_plugin[0] is not None}, Tuist: {tuist_plugin[0] is not None})")
else:
    if native_plugin != tuist_plugin:
        findings.append(f"the service plugin: {native_plugin} in the native app, {tuist_plugin} in the Tuist app")
    compare_objective_c_classes("the service plugin",
                                os.path.join(native_app, PLUGIN, "Contents/MacOS/RuntimeViewerServicePlugin"),
                                os.path.join(tuist_app, PLUGIN, "Versions/A/RuntimeViewerServicePlugin"))

if findings:
    print("\n".join(f"    {message}" for message in findings))
    sys.exit(1)
print("    the two apps agree")
PYTHON
    return $findings
}

# Puts the pinned SourceEditor release in place before a command generates or builds; see the top of
# this file. Once per command, not in generate_workspace: `build` and `check` generate a second time
# on the way out, and the warning would come twice.
fetch_source_editor() {
    if ! run "$PROJECT_DIR/FetchSourceEditorScript.sh" --platform macos; then
        warn "going on without SourceEditor: the app will show interfaces in the built-in text view"
    fi
}

# How often `watch` looks at the files. Listing the four packages takes a few hundredths of a second;
# a generation takes several seconds, and half a minute or more when it resolves the dependencies first.
WATCH_POLL_SECONDS=2

# Generates the workspace again whenever what it is generated from changes: a file added to, removed
# from or renamed in a local package (or, in the local mode, an upstream library), or an edited
# manifest. It runs `generate` as a child for the configuration $GENERATED_WORKSPACE_RECORD names
# and in the mode $LOCAL_DEPENDENCIES_MARKER records, both read on every poll, once the files have
# stayed the same for one poll, so that a branch switch or a burst of edits generates once. A
# workspace already generated from these files is left alone, whoever generated it; while another
# command runs here, which may generate this very state, it waits to compare again. A generation
# that fails is not retried until the files change again.
watch_command() {
    local mode local_directory listing digest recorded_configuration recorded_inputs configuration
    local previous_digest="" failed_digest="" baseline_listing="" started message waiting_for_command=false
    local watch_log="$LOG_DIR/watch-generate.log"
    if $DRY_RUN; then
        local_directory=""
        [[ "$DEPENDENCY_MODE" != local ]] || local_directory="$LOCAL_DEPENDENCIES_DIRECTORY"
        collect_watched_inputs "$DEPENDENCY_MODE" "$local_directory"
        log "would look every $WATCH_POLL_SECONDS s at the files below: ${WATCHED_ROOTS[*]-}"
        log "and at the contents of: ${WATCHED_MANIFESTS[*]-}"
        log "and run ./TuistScript.sh generate --configuration <the recorded one> when they change"
        return 0
    fi
    mkdir -p "$LOG_DIR"
    log "Watching the local packages for files added, removed or renamed, and the manifests for edits; Ctrl-C stops"
    while true; do
        local_directory="$(cat "$LOCAL_DEPENDENCIES_MARKER" 2>/dev/null || true)"
        if [[ -n "$local_directory" ]]; then mode=local; else mode=remote; fi
        listing="$(watched_inputs_listing "$mode" "$local_directory")"
        digest="$(printf '%s\n' "$listing" | shasum -a 256 | cut -d ' ' -f 1)"
        recorded_configuration="$(sed -n 's/^configuration //p' "$GENERATED_WORKSPACE_RECORD" 2>/dev/null || true)"
        recorded_inputs="$(sed -n 's/^inputs //p' "$GENERATED_WORKSPACE_RECORD" 2>/dev/null || true)"
        if [[ "$digest" == "$recorded_inputs" ]]; then
            baseline_listing="$listing"
            failed_digest=""
            waiting_for_command=false
        elif [[ "$digest" == "$previous_digest" && "$digest" != "$failed_digest" ]]; then
            if ! lockf -k -s -t 0 "$COMMAND_LOCK" true; then
                if ! $waiting_for_command; then
                    log "$(date +%H:%M:%S) the workspace is out of date; waiting for the other ./TuistScript.sh command here to finish"
                    waiting_for_command=true
                fi
            else
                waiting_for_command=false
                configuration="${recorded_configuration:-$RESTING_CONFIGURATION}"
                log "$(date +%H:%M:%S) $(describe_input_changes "$baseline_listing" "$listing"): generating for $configuration ($mode dependencies)"
                started=$SECONDS
                if "$PROJECT_DIR/$(basename "$0")" generate --configuration "$configuration" > "$watch_log" 2>&1; then
                    log "$(date +%H:%M:%S) generated in $((SECONDS - started)) s"
                    failed_digest=""
                else
                    tail -n 20 "$watch_log" >&2
                    message="generating $WORKSPACE failed; the next change tries again (full output: $watch_log)"
                    warn "$message"
                    notify_watch_failure "$message"
                    failed_digest="$digest"
                fi
            fi
        fi
        previous_digest="$digest"
        sleep "$WATCH_POLL_SECONDS"
    done
}

# Says what changed between two listings ($1 the one last generated from, $2 the current one), such
# as "2 added, 1 removed (Foo.swift, Bar.swift)". An edited manifest counts as one line removed and
# one added. The same files with no record mean a generation started from them and did not finish.
describe_input_changes() {
    [[ -n "$1" ]] || { echo "the workspace was generated from other files, or not at all"; return 0; }
    local added removed names
    added="$(LC_ALL=C comm -13 <(printf '%s\n' "$1") <(printf '%s\n' "$2"))"
    removed="$(LC_ALL=C comm -23 <(printf '%s\n' "$1") <(printf '%s\n' "$2"))"
    [[ -n "$added$removed" ]] || { echo "the last generation did not finish"; return 0; }
    names="$(printf '%s\n%s\n' "$added" "$removed" | sed -e 's/.* //' -e 's|.*/||' -e '/^$/d' \
        | sort -u | head -3 | paste -s -d ',' - | sed 's/,/, /g')"
    printf '%s added, %s removed (%s)' \
        "$(printf '%s' "$added" | grep -c . || true)" "$(printf '%s' "$removed" | grep -c . || true)" "$names"
}

# Shows $1 as a notification: `watch` runs in a terminal nobody may be looking at.
notify_watch_failure() {
    osascript -e 'on run arguments' \
        -e 'display notification (item 1 of arguments) with title "TuistScript.sh watch"' \
        -e 'end run' "$1" >/dev/null 2>&1 || true
}

case "$COMMAND" in
    install) install_dependencies;;
    generate) fetch_source_editor; generate_workspace; log "Open $WORKSPACE";;
    warm) fetch_source_editor; warm_cache;;
    build) fetch_source_editor; build_command;;
    check) fetch_source_editor; check_command;;
    # No fetch_source_editor here: every generate the watch runs does that itself.
    watch) watch_command;;
esac
