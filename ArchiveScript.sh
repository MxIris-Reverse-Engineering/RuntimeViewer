#!/usr/bin/env bash
# ArchiveScript.sh — Archive, notarize, sign, and (optionally) publish a
# RuntimeViewer release. Used by both local developers and CI.
#
# Usage:
#   ./ArchiveScript.sh --version-tag vX.Y.Z \
#                      [--configuration Release|Debug] \
#                      [--release-notes Changelogs/vX.Y.Z.md] \
#                      [--update-packages] [--local-deps] \
#                      [--derived-data <dir>] \
#                      [--update-appcast] [--upload-to-github] [--commit-push]
#   ./ArchiveScript.sh --verify-cross-references <RuntimeViewer.app>
#   ./ArchiveScript.sh --verify-kernel-cache <RuntimeViewer.app>
#   ./ArchiveScript.sh --verify-exclave-kit <RuntimeViewer.app>
#   ./ArchiveScript.sh --help
#
# Run without --update-appcast / --upload-to-github / --commit-push for a
# local build that only produces the signed, notarized zip and its dSYMs. The
# default configuration is Release; pass --configuration Debug (or any other
# configuration name defined in the workspace) for local validation. Pass
# --update-packages to refresh SwiftPM pins before archiving. Pass
# --local-deps to build against local dependency checkouts. Pass
# --derived-data to build in a DerivedData of your own instead of the
# script's shared one. --verify-cross-references, --verify-kernel-cache, and
# --verify-exclave-kit run the checks every official archive ends with on an
# app built elsewhere: that its service plugin carries the cross-reference
# analysis, kernelcache support, and Exclave support, which official builds
# must. Any combination of these flags may be passed together.
#
# Publishing a stable release (--version-tag vX.Y.Z) also retires its
# pre-releases (vX.Y.Z-*): --update-appcast drops their appcast items, and
# --upload-to-github deletes their GitHub Releases once the stable one is out.
# Their tags stay.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

# Defaults
WORKSPACE="RuntimeViewer-Distribution.xcworkspace"
SCHEME="RuntimeViewer macOS"
CONFIGURATION="Release"
BUILD_NUMBER="$(date +"%Y%m%d.%H.%M")"

# DerivedData prefers the dedicated /Volumes/DerivedData cache volume so the
# SwiftPM checkouts under DerivedData/SourcePackages stay OUT of the project
# tree (otherwise git clients like Fork index them). Falls back to a
# project-relative path when the volume is absent (e.g. CI). Override with
# --derived-data.
if [[ -d "/Volumes/DerivedData" ]]; then
    DERIVED_DATA="/Volumes/DerivedData/RuntimeViewer/Archive"
else
    DERIVED_DATA="$PROJECT_DIR/DerivedData"
fi

VERSION_TAG=""
CHANNEL=""
RELEASE_NOTES=""
ED_KEY_FILE=""
UPDATE_PACKAGES=false
LOCAL_DEPENDENCIES=false
UPDATE_APPCAST=false
UPLOAD_TO_GITHUB=false
COMMIT_PUSH=false
INCLUDE_IOS_SIMULATOR=false
SKIP_NOTARIZATION=false
SKIP_OPEN_FINDER=false
KEEP_INTERMEDIATE=false
DRY_RUN=false
CROSS_REFERENCES_APP_TO_VERIFY=""
KERNEL_CACHE_APP_TO_VERIFY=""
EXCLAVE_KIT_APP_TO_VERIFY=""

NOTARY_PROFILE="notarytool-password"
NOTARY_API_KEY=""
NOTARY_KEY_ID=""
NOTARY_ISSUER_ID=""

FEED_PAGES_URL="https://mxiris-reverse-engineering.github.io/RuntimeViewer/appcast.xml"
DOWNLOAD_URL_PREFIX_BASE="https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/download"
RELEASE_NOTES_URL_PREFIX="https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/tag/"

fail() { echo "error: $*" >&2; exit 1; }
log()  { echo "[ArchiveScript] $*"; }
# A problem that must not fail the run; on GitHub Actions it also shows up in
# the run's summary.
warn() {
    log "warning: $*"
    if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
        echo "::warning::$*"
    fi
}

# Pipe xcodebuild output through xcbeautify when it is installed; otherwise
# fall back to cat so that neither CI nor local runs depend on the tool.
pretty() {
    if command -v xcbeautify >/dev/null 2>&1; then
        xcbeautify
    else
        cat
    fi
}

run() {
    if $DRY_RUN; then
        printf '+ '; printf '%q ' "$@"; echo
    else
        "$@"
    fi
}

# Run a command with its stdout+stderr piped through pretty(). The raw
# (un-pretty-printed) output is also tee'd to $LOG_DIR so CI/devs can
# recover the full xcodebuild log when xcbeautify drops error lines.
# `set -o pipefail` ensures a failure in the leading command still propagates.
run_piped() {
    if $DRY_RUN; then
        printf '+ '; printf '%q ' "$@"; printf '| tee <log> | pretty\n'
        return 0
    fi
    mkdir -p "$LOG_DIR"
    XCODEBUILD_LOG_INDEX=$((XCODEBUILD_LOG_INDEX + 1))
    local slug="${XCODEBUILD_LOG_NAME:-step}"
    local log_path
    log_path="$LOG_DIR/$(printf '%02d' "$XCODEBUILD_LOG_INDEX")-${slug}.log"
    log "Raw xcodebuild log: $log_path"
    "$@" 2>&1 | tee "$log_path" | pretty
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --workspace) WORKSPACE="$2"; shift 2;;
        --scheme) SCHEME="$2"; shift 2;;
        --local-deps) LOCAL_DEPENDENCIES=true; shift;;
        --derived-data) DERIVED_DATA="$2"; shift 2;;
        --configuration) CONFIGURATION="$2"; shift 2;;
        --build-number) BUILD_NUMBER="$2"; shift 2;;
        --version-tag) VERSION_TAG="$2"; shift 2;;
        --channel) CHANNEL="$2"; shift 2;;
        --release-notes) RELEASE_NOTES="$2"; shift 2;;
        --ed-key-file) ED_KEY_FILE="$2"; shift 2;;
        --update-packages) UPDATE_PACKAGES=true; shift;;
        --update-appcast) UPDATE_APPCAST=true; shift;;
        --upload-to-github) UPLOAD_TO_GITHUB=true; shift;;
        --commit-push) COMMIT_PUSH=true; shift;;
        --include-ios-simulator) INCLUDE_IOS_SIMULATOR=true; shift;;
        --skip-notarization) SKIP_NOTARIZATION=true; shift;;
        --skip-open-finder) SKIP_OPEN_FINDER=true; shift;;
        --keep-intermediate) KEEP_INTERMEDIATE=true; shift;;
        --dry-run) DRY_RUN=true; shift;;
        --verify-cross-references)
            [[ $# -ge 2 ]] || fail "--verify-cross-references needs the path of a built RuntimeViewer app"
            CROSS_REFERENCES_APP_TO_VERIFY="$2"; shift 2;;
        --verify-kernel-cache)
            [[ $# -ge 2 ]] || fail "--verify-kernel-cache needs the path of a built RuntimeViewer app"
            KERNEL_CACHE_APP_TO_VERIFY="$2"; shift 2;;
        --verify-exclave-kit)
            [[ $# -ge 2 ]] || fail "--verify-exclave-kit needs the path of a built RuntimeViewer app"
            EXCLAVE_KIT_APP_TO_VERIFY="$2"; shift 2;;
        --notary-profile) NOTARY_PROFILE="$2"; shift 2;;
        --notary-api-key) NOTARY_API_KEY="$2"; shift 2;;
        --notary-key-id) NOTARY_KEY_ID="$2"; shift 2;;
        --notary-issuer-id) NOTARY_ISSUER_ID="$2"; shift 2;;
        -h|--help) sed -n '2,33p' "$0" | sed 's/^# *//'; exit 0;;
        *) fail "unknown argument: $1";;
    esac
done

# Official builds carry cross references, which are built on the private package
# swift-disassembler: the official workspaces turn RuntimeViewerCore's
# SwiftDisassembler trait on, and RuntimeViewer.xcworkspace, the open-source one,
# leaves it off and builds without them. The analysis runs in the service
# plugin, so look there. swift-disassembler's Swift symbols carry the name of its
# CrossReferenceAnalysis module, and they survive the archive's stripping, so an
# app without one of them was built without the trait. Same rule as the
# SourceEditor check below: stop rather than ship an app that silently lacks
# the feature.
verify_cross_references() {
    local app="$1"
    local plugin_binary="$app/Contents/PlugIns/RuntimeViewerServicePlugin.bundle/Contents/MacOS/RuntimeViewerServicePlugin"
    local analysis_symbol_count
    [[ -f "$plugin_binary" ]] || fail "$app carries no service plugin at ${plugin_binary#"$app"/}"
    # grep -c reads all of nm's output: grep -q would stop early and fail the
    # pipeline on nm's SIGPIPE under pipefail.
    analysis_symbol_count=$(nm -U "$plugin_binary" 2>/dev/null | grep -c "22CrossReferenceAnalysis" || true)
    [[ "$analysis_symbol_count" -gt 0 ]] \
        || fail "official builds must carry cross references, and the service plugin has no CrossReferenceAnalysis code; build an official workspace (RuntimeViewer-Distribution or RuntimeViewer-Debug), which resolves swift-disassembler"
    log "Verified the service plugin carries cross references ($analysis_symbol_count CrossReferenceAnalysis symbols)"
}

# Official builds also carry kernelcache support, built on the private package
# MachOKernelCache behind RuntimeViewerCore's MachOKernelCache trait. The file
# service shell loads RuntimeViewerServicePlugin, which links RuntimeViewerCore
# and MachOKernelCache, so verify that plugin binary carries MachOKernelCache
# Swift symbols.
verify_kernel_cache() {
    local app="$1"
    local plugin_binary="$app/Contents/PlugIns/RuntimeViewerServicePlugin.bundle/Contents/MacOS/RuntimeViewerServicePlugin"
    local kernel_cache_symbol_count
    [[ -f "$plugin_binary" ]] || fail "$app carries no service plugin at ${plugin_binary#"$app"/}"
    kernel_cache_symbol_count=$(nm -U "$plugin_binary" 2>/dev/null | grep -c "16MachOKernelCache" || true)
    [[ "$kernel_cache_symbol_count" -gt 0 ]] \
        || fail "official builds must carry kernelcache support, and the service plugin has no MachOKernelCache code; build an official workspace (RuntimeViewer-Distribution or RuntimeViewer-Debug), which resolves MachOKernelCache"
    log "Verified the service plugin carries kernelcache support ($kernel_cache_symbol_count MachOKernelCache symbols)"
}

# Official builds also carry Exclave support, built on the private package
# MachOExclaveKit behind RuntimeViewerCore's MachOExclaveKit trait. The file
# service shell loads RuntimeViewerServicePlugin, which links RuntimeViewerCore
# and MachOExclaveKit, so verify that plugin binary carries MachOExclaveKit
# Swift symbols.
verify_exclave_kit() {
    local app="$1"
    local plugin_binary="$app/Contents/PlugIns/RuntimeViewerServicePlugin.bundle/Contents/MacOS/RuntimeViewerServicePlugin"
    local exclave_kit_symbol_count
    [[ -f "$plugin_binary" ]] || fail "$app carries no service plugin at ${plugin_binary#"$app"/}"
    exclave_kit_symbol_count=$(nm -U "$plugin_binary" 2>/dev/null | grep -c "15MachOExclaveKit" || true)
    [[ "$exclave_kit_symbol_count" -gt 0 ]] \
        || fail "official builds must carry Exclave support, and the service plugin has no MachOExclaveKit code; build an official workspace (RuntimeViewer-Distribution or RuntimeViewer-Debug), which resolves MachOExclaveKit"
    log "Verified the service plugin carries Exclave support ($exclave_kit_symbol_count MachOExclaveKit symbols)"
}

if [[ -n "$CROSS_REFERENCES_APP_TO_VERIFY" || -n "$KERNEL_CACHE_APP_TO_VERIFY" || -n "$EXCLAVE_KIT_APP_TO_VERIFY" ]]; then
    if [[ -n "$CROSS_REFERENCES_APP_TO_VERIFY" ]]; then
        [[ -d "$CROSS_REFERENCES_APP_TO_VERIFY" ]] || fail "app not found: $CROSS_REFERENCES_APP_TO_VERIFY"
        verify_cross_references "$CROSS_REFERENCES_APP_TO_VERIFY"
    fi
    if [[ -n "$KERNEL_CACHE_APP_TO_VERIFY" ]]; then
        [[ -d "$KERNEL_CACHE_APP_TO_VERIFY" ]] || fail "app not found: $KERNEL_CACHE_APP_TO_VERIFY"
        verify_kernel_cache "$KERNEL_CACHE_APP_TO_VERIFY"
    fi
    if [[ -n "$EXCLAVE_KIT_APP_TO_VERIFY" ]]; then
        [[ -d "$EXCLAVE_KIT_APP_TO_VERIFY" ]] || fail "app not found: $EXCLAVE_KIT_APP_TO_VERIFY"
        verify_exclave_kit "$EXCLAVE_KIT_APP_TO_VERIFY"
    fi
    exit 0
fi

PUBLISHING=false
if $UPLOAD_TO_GITHUB || $UPDATE_APPCAST || $COMMIT_PUSH; then
    PUBLISHING=true
    [[ -z "$VERSION_TAG" ]] && fail "--version-tag required when --upload-to-github / --update-appcast / --commit-push is set"
fi

if [[ -z "$CHANNEL" && -n "$VERSION_TAG" ]]; then
    case "$VERSION_TAG" in
        *-RC*|*-beta*|*-alpha*) CHANNEL="beta";;
        v[0-9]*) CHANNEL="stable";;
        *) fail "cannot infer channel from tag '$VERSION_TAG'; pass --channel explicitly";;
    esac
fi

# A stable release vX.Y.Z retires its own pre-releases, the tags vX.Y.Z-*. A
# tag with a suffix forced into the stable channel has no pre-releases of its
# own to retire.
RETIRES_PRE_RELEASES=false
if [[ "$CHANNEL" == "stable" && "$VERSION_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    RETIRES_PRE_RELEASES=true
elif [[ "$CHANNEL" == "stable" && -n "$VERSION_TAG" ]]; then
    log "Tag $VERSION_TAG is not vX.Y.Z; no pre-releases are retired"
fi
# Whether this run put the appcast on main, the branch the live feed is served
# from. Only the detached-HEAD (tag-triggered CI) path does: a local run
# pushes the appcast to the branch it is on.
APPCAST_REACHED_MAIN=false

if ! $SKIP_NOTARIZATION; then
    if [[ -n "$NOTARY_API_KEY" ]]; then
        [[ -n "$NOTARY_KEY_ID" && -n "$NOTARY_ISSUER_ID" ]] \
            || fail "--notary-api-key requires --notary-key-id and --notary-issuer-id"
    fi
fi

log "workspace=$WORKSPACE scheme=$SCHEME configuration=$CONFIGURATION build=$BUILD_NUMBER derived_data=$DERIVED_DATA"
log "version_tag=${VERSION_TAG:-<none>} channel=${CHANNEL:-<none>}"
log "update_packages=$UPDATE_PACKAGES update_appcast=$UPDATE_APPCAST upload_to_github=$UPLOAD_TO_GITHUB commit_push=$COMMIT_PUSH retires_pre_releases=$RETIRES_PRE_RELEASES"

BUILD_PATH="$PROJECT_DIR/Products/Archives"
EXPORT_PATH="$BUILD_PATH/Products/Export"
MAIN_ARCHIVE="$BUILD_PATH/RuntimeViewer.xcarchive"
# Build against the local sibling checkouts of the dependency repos rather
# than the pinned remote versions. Needed whenever a change under test lives
# in one of those repos and has not been tagged yet — MachInjector reached
# through swift-helper-service is the usual case. Without it the build
# silently uses the remote pin, and the symptom is "I changed it and nothing
# happened", which is hard to self-diagnose.
#
# Releases should normally NOT use this: main has to compile against the
# released pins. It is here for validating a release build locally before the
# dependency ships.
if $LOCAL_DEPENDENCIES; then
    export USING_LOCAL_DEPENDENCIES=1
    log "Using local dependency checkouts (USING_LOCAL_DEPENDENCIES=1)"
fi

LOG_DIR="${LOG_DIR:-$PROJECT_DIR/Products/Logs}"

XCODEBUILD_LOG_INDEX=0

mkdir -p "$BUILD_PATH" "$LOG_DIR"

# Snapshot any xcdistributionlogs bundles (from exportArchive) into $LOG_DIR
# on exit so CI can upload them as artifacts when a run fails.
collect_xcdistributionlogs() {
    local tmp="${TMPDIR:-/tmp}"
    local dest="$LOG_DIR/xcdistributionlogs"
    local any=0
    while IFS= read -r -d '' bundle; do
        any=1
        mkdir -p "$dest"
        cp -R "$bundle" "$dest/" 2>/dev/null || true
    done < <(find "$tmp" -maxdepth 2 -type d -name '*.xcdistributionlogs' -print0 2>/dev/null)
    if [[ $any -eq 1 ]]; then
        log "Collected xcdistributionlogs into $dest"
    fi
}
trap collect_xcdistributionlogs EXIT

log "xcodebuild logs: $LOG_DIR"

# Keep Xcode 27's new package PIF builder off for every xcodebuild that resolves
# or builds the package graph. Xcode builds every package for arm64e as well
# (the helper daemons are arm64e and link package products). The old builder
# expresses that as `ARCHS = $(inherited) arm64e`; the new one writes the literal
# `arm64 arm64e arm64e.x1` on macOS, and x86_64 drops out of every package while
# the app's own targets still build it. The first universal target to import a
# package, RuntimeViewerServicePlugin, then fails with "Unable to resolve
# module dependency". The builder is chosen by a per-machine Xcode default, so
# the same commit archived on one Mac and failed on another; passing the default
# here takes the machine out of it. Background:
# Documentations/ResolvedIssues/2026-09-27-release-archive-packages-lost-x86-64.md
XCODEBUILD_USER_DEFAULTS=(-IDEEnableNewPackagePIFBuilder=NO)

# Resolve and fetch packages with the system's git rather than Xcode's built-in
# one, as CI does: the official workspaces resolve the private package
# swift-disassembler, and CI reaches it only through a git `insteadOf` rule with
# a token, which only the system's git reads. Locally the system's git uses the
# same credentials as RunScript.sh's access check.
XCODEBUILD_SOURCE_CONTROL_ARGUMENTS=(-scmProvider system)

# Update package pins through the workspace ONLY. Do not run
# `swift package update` on RuntimeViewerCore / RuntimeViewerPackages
# individually: the workspace unifies swift-syntax via the local
# RuntimeViewerPrecompiledLibraries/swift-syntax checkout, so resolving each
# package standalone picks incompatible upstream constraints (e.g. SwiftMCP
# wants 602.x while RxSwiftPlus wants 601.x) and writes per-package
# Package.resolved files that the workspace build never reads.
#
# Deleting the workspace's Package.resolved before -resolvePackageDependencies
# is what turns "resolve" into a real update: SPM then picks the newest
# versions matching the workspace constraints instead of replaying the old
# pins. BuildRuntimeViewerServerXCFramework.sh does the same thing.
update_packages() {
    local workspace_path="$WORKSPACE"
    if [[ "$workspace_path" != /* ]]; then
        workspace_path="$PROJECT_DIR/$workspace_path"
    fi

    local workspace_package_resolved="$workspace_path/xcshareddata/swiftpm/Package.resolved"
    log "Refreshing workspace package pins"
    run rm -f "$workspace_package_resolved"

    # Deleting Package.resolved alone does not force an update: SourcePackages/
    # workspace-state.json records the previously resolved versions and SPM reads
    # them straight back, so `from:` dependencies stay on the old version even when
    # a newer matching tag already sits in the local repository cache. Dropping the
    # state file is enough -- checkouts/ and repositories/ are still reused, which
    # keeps this far cheaper than wiping SourcePackages wholesale.
    run rm -f "$DERIVED_DATA/SourcePackages/workspace-state.json"

    XCODEBUILD_LOG_NAME="resolve-main-packages" run_piped xcodebuild -resolvePackageDependencies \
        -workspace "$WORKSPACE" \
        -scheme "$SCHEME" \
        -derivedDataPath "$DERIVED_DATA" \
        -skipPackagePluginValidation -skipMacroValidation \
        "${XCODEBUILD_USER_DEFAULTS[@]}" \
        "${XCODEBUILD_SOURCE_CONTROL_ARGUMENTS[@]}"
}

# Resolve the generate_appcast binary. Prefer PATH (CI installs Sparkle there);
# fall back to the Sparkle SPM binary artifact that Xcode already downloads into
# DerivedData, so local devs don't need a separate Sparkle install.
resolve_generate_appcast() {
    if command -v generate_appcast >/dev/null 2>&1; then
        command -v generate_appcast
        return
    fi
    local candidate
    # Prefer the DerivedData this script archived into.
    candidate="$DERIVED_DATA/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"
    if [[ -x "$candidate" ]]; then
        echo "$candidate"
        return
    fi
    # Fall back to the default per-workspace DerivedData location.
    local workspace_name="${WORKSPACE%.xcworkspace}"
    workspace_name="${workspace_name##*/}"
    candidate=$(ls -dt "$HOME/Library/Developer/Xcode/DerivedData/${workspace_name}-"*/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast 2>/dev/null | head -1)
    if [[ -n "$candidate" && -x "$candidate" ]]; then
        echo "$candidate"
        return
    fi
    fail "generate_appcast not found on PATH, under $DERIVED_DATA/SourcePackages/artifacts/sparkle, or DerivedData/${workspace_name}-*/SourcePackages/artifacts/sparkle. Install Sparkle (brew install --cask sparkle) or run xcodebuild -resolvePackageDependencies first."
}

# Drops every appcast <item> downloaded from one of the stable release's
# pre-releases (…/releases/download/vX.Y.Z-…/). The stable item itself
# (…/releases/download/vX.Y.Z/) and every other version's items stay.
# A pre-release item is never chosen once the stable item is in the feed: its
# build number is older, and Sparkle offers only the highest one.
remove_pre_release_items_from_appcast() {
    local appcast_path="$1"
    local stable_tag="$2"
    local item_count_before
    item_count_before=$(grep -c '^[[:space:]]*<item>' "$appcast_path" || true)
    run env STABLE_TAG="$stable_tag" perl -0777 -i -pe '
        my $download_prefix = quotemeta("/releases/download/$ENV{STABLE_TAG}-");
        s{\n[ \t]*<item>(?:(?!</item>).)*?$download_prefix(?:(?!</item>).)*?</item>}{}gs;
    ' "$appcast_path"
    if $DRY_RUN; then
        return 0
    fi
    local item_count_after
    item_count_after=$(grep -c '^[[:space:]]*<item>' "$appcast_path" || true)
    log "Removed $((item_count_before - item_count_after)) pre-release item(s) of $stable_tag from the appcast"
}

# Deletes the GitHub Releases of the stable release's pre-releases: those
# marked pre-release whose tag starts with "vX.Y.Z-". Their tags stay, so a
# Release page can be recreated from one. Runs once the stable release is
# published, so a failure only warns: failing the run would report a release
# that did go out as failed.
delete_pre_releases_on_github() {
    local stable_tag="$1"
    local pre_release_tags
    if ! pre_release_tags=$(gh release list --limit 1000 --json tagName,isPrerelease \
            --jq ".[] | select(.isPrerelease and (.tagName | startswith(\"${stable_tag}-\"))) | .tagName"); then
        warn "Could not list the GitHub Releases; delete the pre-releases of $stable_tag by hand (gh release delete <tag> --yes)"
        return 0
    fi
    if [[ -z "$pre_release_tags" ]]; then
        log "No pre-releases of $stable_tag on GitHub"
        return 0
    fi
    # A string, not an array: bash 3.2 treats an empty array as unbound under set -u.
    local undeleted_tags=""
    local pre_release_tag
    while IFS= read -r pre_release_tag; do
        log "Deleting the GitHub Release $pre_release_tag (its tag stays)"
        # stdin is the list being read; gh must not consume the tags still to delete.
        run gh release delete "$pre_release_tag" --yes < /dev/null || undeleted_tags="$undeleted_tags $pre_release_tag"
    done <<< "$pre_release_tags"
    if [[ -n "$undeleted_tags" ]]; then
        warn "Could not delete the GitHub Releases of:$undeleted_tags; run gh release delete <tag> --yes for each"
    fi
}

# The run's last step for a published stable release. Its pre-releases are
# deleted only once the feed on main carries the stable item: until then the
# feed still offers the newest pre-release to the beta channel, and deleting
# it would leave those clients a download that is gone. A local run pushes the
# appcast to its own branch, so it leaves the deletion for later and says so.
retire_pre_releases_on_github() {
    if ! $UPLOAD_TO_GITHUB || ! $RETIRES_PRE_RELEASES; then
        return 0
    fi
    if $DRY_RUN || $APPCAST_REACHED_MAIN; then
        delete_pre_releases_on_github "$VERSION_TAG"
    else
        warn "The appcast for $VERSION_TAG did not reach main in this run, so its pre-releases stay on GitHub; delete them once main's docs/appcast.xml carries $VERSION_TAG (Documentations/SparkleRelease.md, Release cadence)"
    fi
}

# Catch version drift early: --version-tag vX.Y.Z[-beta.N] must agree with the
# MARKETING_VERSION set in Configurations/Version.xcconfig. Otherwise the archive self-reports
# the old version and the generated appcast advertises a download whose internal
# shortVersionString never bumps — Sparkle then never offers the update. Skipped
# when no tag is given (local debug builds).
verify_marketing_version() {
    [[ -z "$VERSION_TAG" ]] && return 0
    local expected="${VERSION_TAG#v}"
    expected="${expected%%-*}"
    # The first xcodebuild of a run, so the one that resolves the packages: a private repository that
    # cannot be read fails here, and only its error output says which.
    local build_settings error_output xcodebuild_status=0
    error_output=$(mktemp)
    build_settings=$(xcodebuild -workspace "$WORKSPACE" -scheme "$SCHEME" -configuration "$CONFIGURATION" -derivedDataPath "$DERIVED_DATA" "${XCODEBUILD_USER_DEFAULTS[@]}" "${XCODEBUILD_SOURCE_CONTROL_ARGUMENTS[@]}" -showBuildSettings 2>"$error_output") \
        || xcodebuild_status=$?
    if [[ $xcodebuild_status -ne 0 ]]; then
        tail -n 60 "$error_output" >&2
        rm -f "$error_output"
        fail "xcodebuild could not read the build settings of scheme '$SCHEME' (exit $xcodebuild_status); its errors are above."
    fi
    rm -f "$error_output"
    local actual
    actual=$(awk -F' = ' '!found && $1 ~ /^[[:space:]]*MARKETING_VERSION$/ { print $2; found = 1 }' <<< "$build_settings")
    [[ -n "$actual" ]] || fail "could not read MARKETING_VERSION from scheme '$SCHEME'; run --update-packages or verify the workspace path."
    if [[ "$actual" != "$expected" ]]; then
        fail "MARKETING_VERSION ($actual) does not match --version-tag ($VERSION_TAG, expected $expected). Bump MARKETING_VERSION in Configurations/Version.xcconfig before re-running."
    fi
    log "MARKETING_VERSION ok: $actual matches $VERSION_TAG"
}

if $UPDATE_PACKAGES; then
    update_packages
fi

verify_marketing_version

GIT_COMMIT="$(git rev-parse --short=12 HEAD 2>/dev/null || true)"
GIT_BRANCH="$(git symbolic-ref --short HEAD 2>/dev/null || true)"
if [[ -z "$GIT_BRANCH" && -n "$VERSION_TAG" ]]; then
    GIT_BRANCH="$VERSION_TAG"
fi
if [[ -z "$GIT_BRANCH" ]]; then
    GIT_BRANCH="$(git describe --tags --exact-match 2>/dev/null || true)"
fi
BUILD_DATE="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
[[ -n "$GIT_COMMIT" ]] || GIT_COMMIT="unknown"
[[ -n "$GIT_BRANCH" ]] || GIT_BRANCH="unknown"
if [[ "$GIT_COMMIT" != "unknown" ]] && [[ -n "$(git status --porcelain 2>/dev/null || true)" ]]; then
    GIT_COMMIT="${GIT_COMMIT}-dirty"
fi

COMMON_XCODEBUILD_SETTINGS=(
    "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
    "RUNTIME_VIEWER_BUILD_DATE=$BUILD_DATE"
    "RUNTIME_VIEWER_GIT_BRANCH=$GIT_BRANCH"
    "RUNTIME_VIEWER_GIT_COMMIT=$GIT_COMMIT"
)

# Pre-release builds ship the BETA-badged icon. All six Icon Composer documents under
# Resources/ are resources of the app target; RUNTIME_VIEWER_APP_ICON_BASE_NAME reaches the app
# target's ASSETCATALOG_COMPILER_APPICON_NAME through the xcconfig, which appends the toolchain
# variant suffix, and ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS=NO (already set in the
# project) keeps the unselected ones out of the bundle. Overriding
# ASSETCATALOG_COMPILER_APPICON_NAME directly would also hit RuntimeViewerCatalystHelper, which
# has no beta variant of its own icon.
#
# Off the beta channel the configuration's xcconfig picks the base name, and this restates it:
# Debug.xcconfig (which Debug-arm64e includes) takes the DEBUG-badged AppIconDebug, Release
# takes AppIcon. Nothing is overridden for it; a --configuration Debug rehearsal only has to
# expect it.
MAIN_APP_XCODEBUILD_SETTINGS=("${COMMON_XCODEBUILD_SETTINGS[@]}")
APP_ICON_BASE_NAME="AppIcon"
if [[ "$CHANNEL" == "beta" ]]; then
    APP_ICON_BASE_NAME="AppIconBeta"
    MAIN_APP_XCODEBUILD_SETTINGS+=("RUNTIME_VIEWER_APP_ICON_BASE_NAME=$APP_ICON_BASE_NAME")
elif [[ "$CONFIGURATION" == Debug* ]]; then
    APP_ICON_BASE_NAME="AppIconDebug"
fi

# Restates the xcconfig's toolchain rule independently, so that the exported-bundle check below
# catches a build whose icon did not resolve the way this archive expects. Xcode 26's actool
# cannot open an Icon Composer 27 document — it fails with `Could not open` and writes nothing —
# so builds under it get the generated AppIconXcode26 / AppIconBetaXcode26 /
# AppIconDebugXcode26 documents instead.
XCODE_MAJOR_VERSION=$(xcodebuild -version 2>/dev/null | sed -n '1s/^Xcode \([0-9]*\).*/\1/p')
APP_ICON_VARIANT_SUFFIX=""
if [[ "$XCODE_MAJOR_VERSION" == "26" ]]; then
    APP_ICON_VARIANT_SUFFIX="Xcode26"
fi
EXPECTED_APP_ICON="${APP_ICON_BASE_NAME}${APP_ICON_VARIANT_SUFFIX}"
# The Catalyst helper has one icon on every channel, and the same toolchain split: its target
# picks CatalystHelperIconXcode26 under Xcode 26 through its own build setting.
EXPECTED_CATALYST_HELPER_ICON="CatalystHelperIcon${APP_ICON_VARIANT_SUFFIX}"

log "build_metadata commit=$GIT_COMMIT branch=$GIT_BRANCH date=$BUILD_DATE"
log "app_icon=$EXPECTED_APP_ICON catalyst_helper_icon=$EXPECTED_CATALYST_HELPER_ICON (xcode=${XCODE_MAJOR_VERSION:-unknown})"

# An archive that holds anything besides the app is a Generic Xcode Archive, and
# -exportArchive then rejects every app distribution method with nothing more
# than `error for key "method" expected one {} but found developer-id`. Any
# target that installs its own product does that — a command-line tool installs
# into usr/local/bin unless it sets SKIP_INSTALL = YES — so name the stray
# products here instead of leaving that message to be decoded.
verify_application_archive() {
    local archive_path="$1"
    $DRY_RUN && return 0
    if /usr/libexec/PlistBuddy -c "Print :ApplicationProperties:ApplicationPath" "$archive_path/Info.plist" >/dev/null 2>&1; then
        return 0
    fi
    local stray_products
    stray_products=$(cd "$archive_path/Products" && find . -name '*.app' -prune -o -type f -print)
    fail "$archive_path is a generic archive, not an app archive, so it cannot be exported with developer-id. Products installed outside the app (set SKIP_INSTALL = YES on the targets that produce them):"$'\n'"$stray_products"
}

# Prints each @rpath dependency of one Mach-O that none of its own run paths finds inside the app.
# A run path that reaches only the system is not enough: back-deployment shims such as
# libswiftCompatibilitySpan.dylib are in /usr/lib/swift only from macOS 26 on, so such a binary
# runs on the Mac that built it and stops at launch on macOS 15, as runtime-viewer-cli did.
unresolved_run_path_dependencies() {
    local binary="$1"
    local binary_directory dependency run_path candidate found
    binary_directory=$(dirname "$binary")
    local -a run_paths=()
    while read -r run_path; do
        [[ -n "$run_path" ]] && run_paths+=("$run_path")
    done < <(otool -l "$binary" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }' | sort -u)
    while read -r dependency; do
        found=false
        for run_path in "${run_paths[@]}"; do
            candidate="${run_path/#@executable_path/$binary_directory}"
            candidate="${candidate/#@loader_path/$binary_directory}"
            [[ "$candidate" == "$APP_PATH"/* ]] || continue
            if [[ -e "$candidate/${dependency#@rpath/}" ]]; then
                found=true
                break
            fi
        done
        $found || echo "$dependency"
    done < <(otool -L "$binary" | awk '$1 ~ /^@rpath\// { print $1 }' | sort -u)
}

# Every binary that runs from inside the app: its executable, the embedded tool and helper, the
# XPC services and the service plugin. The two injection payloads in Contents/Resources run in
# other processes and are not checked here.
verify_embedded_run_paths() {
    local binary unresolved failures=""
    local -a binaries=(
        "$APP_PATH"/Contents/MacOS/*
        "$APP_PATH"/Contents/Applications/runtime-viewer-cli
        "$APP_PATH"/Contents/Applications/*.app/Contents/MacOS/*
        "$APP_PATH"/Contents/XPCServices/*.xpc/Contents/MacOS/*
        "$APP_PATH"/Contents/PlugIns/*.bundle/Contents/MacOS/*
    )
    for binary in "${binaries[@]}"; do
        [[ -f "$binary" ]] || continue
        unresolved=$(unresolved_run_path_dependencies "$binary")
        [[ -z "$unresolved" ]] && continue
        failures+=$'\n'"${binary#"$APP_PATH"/}: "$(echo "$unresolved" | tr '\n' ' ')
    done
    [[ -z "$failures" ]] \
        || fail "these binaries cannot find @rpath libraries inside the app, so they stop at launch on a system whose /usr/lib/swift lacks them (add the app's Frameworks to their LD_RUNPATH_SEARCH_PATHS):$failures"
    log "Verified run paths of ${#binaries[@]} embedded binaries"
}

# LookInsideServer, the in-app server the LookInside UI inspector connects to, is linked by the macOS
# and iOS apps outside Release only; Release leaves it out through EXCLUDED_SOURCE_FILE_NAMES (the
# macOS app's Release.xcconfig, the iOS app's own settings in its project file), whose patterns match
# each file the link takes. On a Mac with the LookInside monorepo the server comes from its local
# override, built from source, as one object per target of LookInside-Server, and a target whose name
# the patterns miss would ship the server without a word. So look at what was linked: the release's
# framework, or a server class among the Objective-C class names of the app's executables, read from
# their __objc_classname section, which survives stripping. Takes the app, the name the messages give
# it, and where its exclusion is written.
verify_no_lookinside_server() {
    local app="$1" app_description="$2" exclusion_location="$3"
    local binary server_classes failures=""
    local framework
    # A macOS app keeps its executables in Contents/MacOS; an iOS app is flat.
    local executables_directory="$app/Contents/MacOS"
    [[ -d "$executables_directory" ]] || executables_directory="$app"
    while read -r framework; do
        failures+=$'\n'"${framework#"$app"/}"
    done < <(find "$app" -name 'LookInsideServer.framework' -prune -print)
    for binary in "$executables_directory"/*; do
        [[ -f "$binary" && "$(file -b "$binary")" == *Mach-O* ]] || continue
        server_classes=$(otool -arch all -v -s __TEXT __objc_classname "$binary" | awk '$2 ~ /^Lookin/ { print $2 }' | sort -u)
        [[ -z "$server_classes" ]] && continue
        failures+=$'\n'"${binary#"$app"/}: "$(echo "$server_classes" | head -5 | tr '\n' ' ')
    done
    [[ -z "$failures" ]] \
        || fail "$app_description carries LookInsideServer, which only builds outside Release may link (add the names of the files that brought it in to EXCLUDED_SOURCE_FILE_NAMES in $exclusion_location):$failures"
    log "Verified $app_description carries no LookInsideServer"
}

# The three embedded products that are not macOS — the Mac Catalyst service,
# the Mac Catalyst helper and the iOS Simulator injection payload — need no
# step of their own: all are target dependencies of the app, archived with it
# (SKIP_INSTALL = YES keeps them out of the archive's own products) and
# re-signed for Developer ID when the app is exported. See "Embedded non-macOS
# products" in AGENTS.md.

# Official builds carry the reconstructed SourceEditor frameworks, downloaded
# from the private Mx-Iris/SourceEditor release pinned in
# RuntimeViewerPrecompiledLibraries/SourceEditor/PinnedRelease.txt. Without
# them the app would quietly show interfaces in the built-in text view, so
# stop here instead. CI downloads them in a step of its own, with a token
# that can read that repository; this then finds them in place.
# With --include-ios-simulator the iOS app's pin is fetched too (PinnedRelease-iOS.txt, the 26.6
# line), here rather than before that build, so a missing iOS release stops the run before the long
# macOS archive instead of after it.
log "Fetching SourceEditor frameworks"
SOURCE_EDITOR_PLATFORM=macos
$INCLUDE_IOS_SIMULATOR && SOURCE_EDITOR_PLATFORM=all
run "$PROJECT_DIR/FetchSourceEditorScript.sh" --platform "$SOURCE_EDITOR_PLATFORM" \
    || fail "official builds must carry SourceEditor, and FetchSourceEditorScript.sh could not put the pinned release in place"

log "Archiving main app"
XCODEBUILD_LOG_NAME="archive-main" run_piped xcodebuild archive \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination 'generic/platform=macOS' \
    -archivePath "$MAIN_ARCHIVE" \
    -derivedDataPath "$DERIVED_DATA" \
    -skipPackagePluginValidation -skipMacroValidation \
    "${XCODEBUILD_USER_DEFAULTS[@]}" \
    "${XCODEBUILD_SOURCE_CONTROL_ARGUMENTS[@]}" \
    "${MAIN_APP_XCODEBUILD_SETTINGS[@]}"
verify_application_archive "$MAIN_ARCHIVE"

run rm -rf "$EXPORT_PATH"
XCODEBUILD_LOG_NAME="export-main" run_piped xcodebuild -exportArchive \
    -archivePath "$MAIN_ARCHIVE" \
    -configuration "$CONFIGURATION" \
    -exportPath "$EXPORT_PATH" \
    -exportOptionsPlist "$PROJECT_DIR/ArchiveExportConfig.plist"

APP_PATH=$(find "$EXPORT_PATH" -maxdepth 1 -type d -name '*.app' | head -1)
[[ -n "$APP_PATH" && -d "$APP_PATH" ]] || fail "expected exported *.app under $EXPORT_PATH"

# Check the shipped bundle here too, for the same reason as the payload below. When the icon
# named by ASSETCATALOG_COMPILER_APPICON_NAME is not among actool's inputs, actool exits 0 and
# writes an *empty* partial Info.plist: no error, no icon. A mis-wired AppIconBeta would
# therefore ship as an app with no icon at all rather than failing the build.
if ! $DRY_RUN; then
    EXPORTED_APP_ICON=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIconName" "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)
    [[ "$EXPORTED_APP_ICON" == "$EXPECTED_APP_ICON" ]] \
        || fail "exported app icon is '${EXPORTED_APP_ICON:-<none>}', expected '$EXPECTED_APP_ICON'. Check that Resources/${EXPECTED_APP_ICON}.icon is in the app target's Resources build phase."
    log "app_icon ok: $EXPORTED_APP_ICON"

    # The embedded helper's actool fails just as quietly.
    EMBEDDED_CATALYST_HELPER_INFO_PLIST="$APP_PATH/Contents/Applications/RuntimeViewerCatalystHelper.app/Contents/Info.plist"
    EXPORTED_CATALYST_HELPER_ICON=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIconName" "$EMBEDDED_CATALYST_HELPER_INFO_PLIST" 2>/dev/null || true)
    [[ "$EXPORTED_CATALYST_HELPER_ICON" == "$EXPECTED_CATALYST_HELPER_ICON" ]] \
        || fail "embedded Catalyst helper icon is '${EXPORTED_CATALYST_HELPER_ICON:-<none>}', expected '$EXPECTED_CATALYST_HELPER_ICON'. Check that RuntimeViewerUsingAppKit/RuntimeViewerCatalystHelper/${EXPECTED_CATALYST_HELPER_ICON}.icon exists — that folder is synchronized with the helper target."
    log "catalyst_helper_icon ok: $EXPORTED_CATALYST_HELPER_ICON"

    # The embed phase skips the frameworks, with only a note, when they were not
    # downloaded for the pinned release.
    while read -r framework_name _; do
        [[ -n "$framework_name" && "$framework_name" != \#* && "$framework_name" != version ]] || continue
        [[ -f "$APP_PATH/Contents/Frameworks/$framework_name.framework/Versions/A/$framework_name" ]] \
            || fail "exported app carries no $framework_name.framework; official builds must carry SourceEditor"
    done < "$PROJECT_DIR/RuntimeViewerPrecompiledLibraries/SourceEditor/PinnedRelease.txt"
    log "Verified embedded SourceEditor frameworks"

    verify_cross_references "$APP_PATH"
    verify_kernel_cache "$APP_PATH"
    verify_exclave_kit "$APP_PATH"
    verify_embedded_run_paths
    verify_no_lookinside_server "$APP_PATH" "the app" "Configurations/RuntimeViewerUsingAppKit/Release.xcconfig"
fi

# Check the shipped bundle, not the steps that were supposed to fill it. The
# payload is a target dependency, so a build that fails to produce it fails
# outright; this stays as the last word on what actually ships, because a
# published artefact without it goes out to people who cannot tell it is
# missing until injection fails on their machine.
if $PUBLISHING; then
    EMBEDDED_SIMULATOR_PAYLOAD="$APP_PATH/Contents/Resources/RuntimeViewerMobileServer.framework"
    [[ -d "$EMBEDDED_SIMULATOR_PAYLOAD" ]] \
        || fail "exported app carries no iOS Simulator payload at $EMBEDDED_SIMULATOR_PAYLOAD; refusing to publish"
    log "Verified embedded iOS Simulator payload"
fi

if ! $SKIP_NOTARIZATION; then
    log "Notarizing"
    NOTARIZE_ZIP="$EXPORT_PATH/RuntimeViewer-notarize.zip"
    run /usr/bin/ditto -c -k --keepParent "$APP_PATH" "$NOTARIZE_ZIP"
    if [[ -n "$NOTARY_API_KEY" ]]; then
        run xcrun notarytool submit "$NOTARIZE_ZIP" \
            --key "$NOTARY_API_KEY" --key-id "$NOTARY_KEY_ID" \
            --issuer "$NOTARY_ISSUER_ID" --wait
    else
        run xcrun notarytool submit "$NOTARIZE_ZIP" \
            --keychain-profile "$NOTARY_PROFILE" --wait
    fi
    run xcrun stapler staple "$APP_PATH"
    run rm -f "$NOTARIZE_ZIP"
fi

IOS_SIM_ZIP=""
if $INCLUDE_IOS_SIMULATOR; then
    log "Building iOS Simulator app"
    XCODEBUILD_LOG_NAME="build-ios-simulator" run_piped xcodebuild build \
        -workspace "$WORKSPACE" \
        -scheme "RuntimeViewer iOS" \
        -configuration "$CONFIGURATION" \
        -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "$DERIVED_DATA" \
        -skipPackagePluginValidation -skipMacroValidation \
        "${XCODEBUILD_USER_DEFAULTS[@]}" \
        "${XCODEBUILD_SOURCE_CONTROL_ARGUMENTS[@]}" \
        CODE_SIGNING_ALLOWED=NO

    IOS_APP="$DERIVED_DATA/Build/Products/${CONFIGURATION}-iphonesimulator/RuntimeViewer.app"
    IOS_SIM_ZIP="$PROJECT_DIR/RuntimeViewer-iOS-Simulator.zip"
    [[ -d "$IOS_APP" ]] || fail "iOS Simulator app missing at $IOS_APP"
    $DRY_RUN || verify_no_lookinside_server "$IOS_APP" "the iOS Simulator app" \
        "the Release settings of RuntimeViewerUsingUIKit in RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit.xcodeproj"
    ( cd "$(dirname "$IOS_APP")" && /usr/bin/ditto -c -k --keepParent "RuntimeViewer.app" "$IOS_SIM_ZIP" )
fi

log "Packaging macOS zip"
MAC_ZIP="$PROJECT_DIR/RuntimeViewer-macOS.zip"
run rm -f "$MAC_ZIP"
run /usr/bin/ditto -c -k --keepParent "$APP_PATH" "$MAC_ZIP"

# A crash report names the frames of the app's own executable by image offset
# only: archiving strips its symbols. The archive's dSYMs are the one way back to
# function names and lines, and a dSYM serves only the build it came from
# (matched by UUID), so a release that does not keep them can never be
# symbolicated. They go out as an asset of their own, beside the app. The
# archive also holds the dSYMs of the macro plugins, which run inside the
# compiler and never ship, so only the dSYMs that match a binary in the app go.
log "Packaging macOS dSYMs zip"
DSYMS_PATH="$MAIN_ARCHIVE/dSYMs"
DSYM_STAGING_PARENT="$BUILD_PATH/ShippedDSYMs"
DSYM_STAGING="$DSYM_STAGING_PARENT/dSYMs"
DSYM_ZIP="$PROJECT_DIR/RuntimeViewer-macOS-dSYMs.zip"
run rm -f "$DSYM_ZIP"
run rm -rf "$DSYM_STAGING_PARENT"
if ! $DRY_RUN && ! compgen -G "$DSYMS_PATH/*.dSYM" >/dev/null; then
    $PUBLISHING && fail "archive holds no dSYMs at $DSYMS_PATH; refusing to publish a release whose crash reports cannot be symbolicated"
    log "warning: archive holds no dSYMs (configuration $CONFIGURATION); no dSYMs zip"
    DSYM_ZIP=""
else
    if ! $DRY_RUN; then
        # dwarfdump stops at the first argument that is not a Mach-O file, so
        # it reads one file per call.
        SHIPPED_UUIDS=$( { find "$APP_PATH" -type f -print0 | xargs -0 -n 1 dwarfdump --uuid 2>/dev/null || true; } \
            | awk '$1 == "UUID:" { print $2 }' | sort -u)
        mkdir -p "$DSYM_STAGING"
        for dsym in "$DSYMS_PATH"/*.dSYM; do
            for dsym_uuid in $(dwarfdump --uuid "$dsym" | awk '{ print $2 }'); do
                if grep -qx "$dsym_uuid" <<<"$SHIPPED_UUIDS"; then
                    /usr/bin/ditto "$dsym" "$DSYM_STAGING/${dsym##*/}"
                    break
                fi
            done
        done

        # Every architecture of the executable needs its dSYM: a dSYM that
        # matches no UUID of the shipped binary symbolicates nothing.
        MAIN_EXECUTABLE_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP_PATH/Contents/Info.plist")
        EXECUTABLE_UUIDS=$(dwarfdump --uuid "$APP_PATH/Contents/MacOS/$MAIN_EXECUTABLE_NAME" | awk '{ print $2 }')
        [[ -n "$EXECUTABLE_UUIDS" ]] || fail "could not read the UUIDs of $MAIN_EXECUTABLE_NAME"
        STAGED_UUIDS=$( { dwarfdump --uuid "$DSYM_STAGING"/*.dSYM 2>/dev/null || true; } | awk '{ print $2 }')
        for executable_uuid in $EXECUTABLE_UUIDS; do
            grep -qx "$executable_uuid" <<<"$STAGED_UUIDS" \
                || fail "no dSYM in $DSYMS_PATH matches $MAIN_EXECUTABLE_NAME (UUID $executable_uuid)"
        done
        log "dsyms ok: $(compgen -G "$DSYM_STAGING/*.dSYM" | wc -l | tr -d ' ') of $(compgen -G "$DSYMS_PATH/*.dSYM" | wc -l | tr -d ' ') archive dSYMs match a binary in the app; $MAIN_EXECUTABLE_NAME covered"
    fi
    run /usr/bin/ditto -c -k --keepParent "$DSYM_STAGING" "$DSYM_ZIP"
    $KEEP_INTERMEDIATE || run rm -rf "$DSYM_STAGING_PARENT"
fi

if $UPDATE_APPCAST; then
    STAGING="$PROJECT_DIR/.release-staging"
    run rm -rf "$STAGING"
    run mkdir -p "$STAGING"
    run cp "$MAC_ZIP" "$STAGING/"

    APPCAST_PATH="$PROJECT_DIR/docs/appcast.xml"
    [[ -f "$APPCAST_PATH" ]] || fail "docs/appcast.xml missing; run Task 9 first"

    DOWNLOAD_URL_PREFIX="${DOWNLOAD_URL_PREFIX_BASE}/${VERSION_TAG}/"

    GENERATE_APPCAST_ARGS=(
        "$STAGING"
        -o "$APPCAST_PATH"
        --download-url-prefix "$DOWNLOAD_URL_PREFIX"
        --release-notes-url-prefix "$RELEASE_NOTES_URL_PREFIX"
    )
    if [[ -n "$ED_KEY_FILE" ]]; then
        GENERATE_APPCAST_ARGS+=(--ed-key-file "$ED_KEY_FILE")
    fi
    if [[ "$CHANNEL" == "beta" ]]; then
        GENERATE_APPCAST_ARGS+=(--channel beta)
    fi

    GENERATE_APPCAST_BIN="$(resolve_generate_appcast)"
    log "Running generate_appcast ($GENERATE_APPCAST_BIN)"
    run "$GENERATE_APPCAST_BIN" "${GENERATE_APPCAST_ARGS[@]}"

    if $RETIRES_PRE_RELEASES; then
        remove_pre_release_items_from_appcast "$APPCAST_PATH" "$VERSION_TAG"
    fi

    if ! $KEEP_INTERMEDIATE; then
        run rm -rf "$STAGING"
    fi
fi

if $UPLOAD_TO_GITHUB; then
    log "Uploading GitHub Release"
    GH_ARGS=(release create "$VERSION_TAG" \
        --title "$VERSION_TAG")
    [[ "$CHANNEL" == "beta" ]] && GH_ARGS+=(--prerelease)
    if [[ -n "$RELEASE_NOTES" && -f "$RELEASE_NOTES" ]]; then
        GH_ARGS+=(--notes-file "$RELEASE_NOTES")
    else
        GH_ARGS+=(--generate-notes)
    fi
    GH_ARGS+=("$MAC_ZIP")
    [[ -n "$DSYM_ZIP" ]] && GH_ARGS+=("$DSYM_ZIP")
    [[ -n "$IOS_SIM_ZIP" ]] && GH_ARGS+=("$IOS_SIM_ZIP")

    if ! $DRY_RUN && gh release view "$VERSION_TAG" >/dev/null 2>&1; then
        log "Release $VERSION_TAG exists; uploading assets with --clobber"
        ASSETS=("$MAC_ZIP")
        [[ -n "$DSYM_ZIP" ]] && ASSETS+=("$DSYM_ZIP")
        [[ -n "$IOS_SIM_ZIP" ]] && ASSETS+=("$IOS_SIM_ZIP")
        run gh release upload "$VERSION_TAG" --clobber "${ASSETS[@]}"
    else
        run gh "${GH_ARGS[@]}"
    fi
fi

if $COMMIT_PUSH; then
    log "Committing docs/appcast.xml"
    if $DRY_RUN; then
        run git add docs/appcast.xml
        run git commit -m "chore: update appcast for $VERSION_TAG"
        run git push origin HEAD
    elif git diff --quiet docs/appcast.xml; then
        log "docs/appcast.xml unchanged; nothing to commit"
    elif git symbolic-ref -q HEAD >/dev/null 2>&1; then
        # On a real branch (local dev, or CI checked out a branch ref).
        run git add docs/appcast.xml
        run git commit -m "chore: update appcast for $VERSION_TAG"
        run git push origin HEAD
    else
        # Detached HEAD (tag-triggered CI). Apply the freshly generated
        # appcast.xml as a standalone commit on top of origin/main, then
        # push it to a dedicated branch and merge it via a pull request,
        # because the main branch ruleset rejects direct pushes.
        log "Detached HEAD; opening PR for appcast update"
        tmp_appcast=$(mktemp)
        cp docs/appcast.xml "$tmp_appcast"
        run git fetch origin main
        APPCAST_BRANCH="appcast-for-$VERSION_TAG"
        # Archive runs `xcodebuild -resolvePackageDependencies`, which mutates
        # the workspace's Package.resolved. Those changes do NOT belong in the
        # appcast PR and would otherwise block `git checkout` with a "local
        # changes would be overwritten" abort. docs/appcast.xml is safely in
        # $tmp_appcast and gets re-applied below, so a forced checkout is fine.
        run git checkout -f -B "$APPCAST_BRANCH" origin/main
        cp "$tmp_appcast" docs/appcast.xml
        rm -f "$tmp_appcast"
        if git diff --quiet docs/appcast.xml; then
            log "docs/appcast.xml on main already matches; nothing to push"
            APPCAST_REACHED_MAIN=true
        else
            run git add docs/appcast.xml
            run git commit -m "chore: update appcast for $VERSION_TAG"
            run git push origin "HEAD:refs/heads/$APPCAST_BRANCH"
            run gh pr create --base main --head "$APPCAST_BRANCH" \
                --title "chore: update appcast for $VERSION_TAG" \
                --body "Automated appcast update from the release CI run for $VERSION_TAG."
            run gh pr merge "$APPCAST_BRANCH" --squash --delete-branch
            APPCAST_REACHED_MAIN=true
        fi
    fi
fi

# Last, so that nothing is deleted before the stable release is out and the
# feed on main offers it.
retire_pre_releases_on_github

if ! $SKIP_OPEN_FINDER; then
    run open "$EXPORT_PATH"
fi

log "Done. Outputs:"
log "  macOS zip:           $MAC_ZIP"
if [[ -n "$DSYM_ZIP" ]]; then
    log "  macOS dSYMs zip:     $DSYM_ZIP"
fi
if [[ -n "$IOS_SIM_ZIP" ]]; then
    log "  iOS Simulator zip:   $IOS_SIM_ZIP"
fi
if $UPDATE_APPCAST; then
    log "  appcast:             $PROJECT_DIR/docs/appcast.xml"
fi
