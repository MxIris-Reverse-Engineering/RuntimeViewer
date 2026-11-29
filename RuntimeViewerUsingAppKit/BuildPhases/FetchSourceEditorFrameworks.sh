#!/bin/sh
# Puts the reconstructed SourceEditor frameworks for the platform being built in place before the
# bridge framework compiles, so that a build started from Xcode — which RunScript.sh does not wrap, and
# which is the only way the iOS app is built — compiles the bridge against them instead of quietly
# without them. Run as the bridge framework's first build phase by RuntimeViewerUsingAppKit.xcodeproj
# and the Tuist-generated RuntimeViewer-Tuist.xcodeproj; SRCROOT is RuntimeViewerUsingAppKit in both.
#
# FetchSourceEditorScript.sh returns at once when the pinned release is already in place, so this costs
# nothing after the first build. It never fails the build: a machine that cannot download the release
# (no gh, no login, no access to the private repository) builds without SourceEditor and shows
# interfaces in the built-in text view, and this says so as a warning. ArchiveScript.sh, which must
# not ship without the frameworks, checks for them itself.
set -u

case "${PLATFORM_NAME:-macosx}" in
    macosx) platform=macos;;
    iphoneos|iphonesimulator) platform=ios;;
    # tvOS, which the iOS app's target also lists: the frameworks have no build for it.
    *) exit 0;;
esac

# Xcode runs build phases with only the system directories on PATH; gh is usually in Homebrew's.
PATH="/opt/homebrew/bin:/usr/local/bin:${PATH}"
export PATH

"${SRCROOT}/../FetchSourceEditorScript.sh" --platform "${platform}"
fetch_status=$?
if [ "${fetch_status}" -ne 0 ]; then
    echo "warning: The reconstructed SourceEditor frameworks for ${platform} are not in place (FetchSourceEditorScript.sh exited ${fetch_status}), so this build shows interfaces in the built-in text view."
fi
exit 0
