#!/bin/sh
# Copies the reconstructed SourceEditor frameworks into the app's Frameworks directory and signs
# them, when FetchSourceEditorScript.sh has downloaded the release pinned for the platform being
# built: RuntimeViewerPrecompiledLibraries/SourceEditor/PinnedRelease.txt into Frameworks/ for macOS,
# PinnedRelease-iOS.txt into Frameworks-iOS/<PLATFORM_NAME>/ for iOS and its simulator. The bridge
# framework links them directly from that download (FRAMEWORK_SEARCH_PATHS); without it the bridge
# compiles without SourceEditor, nothing is linked, and the app shows interfaces in the built-in text
# view. Run as a build phase by RuntimeViewerUsingAppKit.xcodeproj, RuntimeViewerUsingUIKit.xcodeproj
# and the Tuist-generated RuntimeViewer-Tuist.xcodeproj; SRCROOT is one level below the repository in
# each.
#
# Usage: EmbedSourceEditorFrameworks.sh [destination directory]
#
# Without an argument the destination is the app's Frameworks folder, and the copies there leave out
# what is only for compiling against the frameworks: their headers and their modules (the
# .swiftinterface files, the private one included, and the ABI descriptions, about 17 MB), as Xcode's
# own Embed Frameworks phase leaves them out of the other frameworks in the app, and their Info.plists
# lose the Apple copyright notice the reconstruction copied from the original. The signature each
# release carries seals those files, so a stripped copy is signed again: with the build's identity, or
# ad hoc when the build has none, so that its signature still holds. The bridge framework's own
# phase passes ${BUILT_PRODUCTS_DIR}: run from Xcode or under XCTest, dyld searches
# DYLD_FRAMEWORK_PATH before any rpath — the products directory first, and for tests Xcode's own
# SharedFrameworks after it, which holds Xcode's copies of these frameworks. A copy beside the bridge
# in the products directory is what makes tests and debug runs load the reconstruction. That phase
# runs before the bridge compiles: the products directory comes first on the framework search path
# too, so the copy there is what the bridge compiles and links against, and it has to be the pinned
# release already, with its headers and modules, which the bridge compiles against.
set -eu

if [ $# -eq 0 ]; then
    EMBEDS_INTO_APP=YES
else
    EMBEDS_INTO_APP=NO
fi

SOURCE_EDITOR_DIRECTORY="${SRCROOT}/../RuntimeViewerPrecompiledLibraries/SourceEditor"
case "${PLATFORM_NAME:-macosx}" in
    macosx)
        PIN_FILE="${SOURCE_EDITOR_DIRECTORY}/PinnedRelease.txt"
        FETCHED_DIRECTORY="${SOURCE_EDITOR_DIRECTORY}/Frameworks"
        FETCHED_PIN_FILE="${FETCHED_DIRECTORY}/PinnedRelease.txt"
        FETCH_COMMAND="./FetchSourceEditorScript.sh --platform macos"
        ;;
    iphoneos|iphonesimulator)
        PIN_FILE="${SOURCE_EDITOR_DIRECTORY}/PinnedRelease-iOS.txt"
        FETCHED_DIRECTORY="${SOURCE_EDITOR_DIRECTORY}/Frameworks-iOS/${PLATFORM_NAME}"
        FETCHED_PIN_FILE="${SOURCE_EDITOR_DIRECTORY}/Frameworks-iOS/PinnedRelease-iOS.txt"
        FETCH_COMMAND="./FetchSourceEditorScript.sh --platform ios"
        ;;
    *)
        # A platform the bridge builds for without SourceEditor (tvOS, which the iOS app's target
        # also lists): it compiles the bridge out, so there is nothing to embed.
        echo "note: the reconstructed SourceEditor frameworks have no build for ${PLATFORM_NAME}; nothing to embed."
        exit 0
        ;;
esac
DESTINATION_DIRECTORY="${1:-${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}}"

# Every line of the pin but the version and the comments names one framework.
FRAMEWORK_NAMES="$(awk '!/^#/ && NF == 2 && $1 != "version" { print $1 }' "${PIN_FILE}")"
VERSION="$(awk '$1 == "version" { print $2 }' "${PIN_FILE}")"

remove_embedded_copies() {
    for name in ${FRAMEWORK_NAMES}; do
        rm -rf "${DESTINATION_DIRECTORY:?}/${name}.framework"
    done
}

# Nothing downloaded: the app compiled without SourceEditor, so there is nothing to embed — only a
# copy an earlier build may have left in the product, which would ship frameworks nothing uses.
if [ ! -d "${FETCHED_DIRECTORY}" ]; then
    remove_embedded_copies
    echo "warning: SourceEditor ${VERSION} has not been downloaded, so this build shows interfaces in the built-in text view. Run ${FETCH_COMMAND} to include it."
    exit 0
fi

# A download for another pin: compiling the bridge against it or embedding it would ship a release the
# pin no longer names, so stop instead.
if ! cmp -s "${PIN_FILE}" "${FETCHED_PIN_FILE}"; then
    echo "error: ${FETCHED_DIRECTORY} holds a SourceEditor download for another pin than ${VERSION}. Run ${FETCH_COMMAND}, then build again."
    exit 1
fi

mkdir -p "${DESTINATION_DIRECTORY}"
remove_embedded_copies
for name in ${FRAMEWORK_NAMES}; do
    FRAMEWORK_PATH="${DESTINATION_DIRECTORY}/${name}.framework"
    /usr/bin/ditto "${FETCHED_DIRECTORY}/${name}.framework" "${FRAMEWORK_PATH}"
    SIGNING_IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-}"
    if [ "${EMBEDS_INTO_APP}" = YES ]; then
        # A macOS framework keeps them in Versions/A behind links at its top level, an iOS framework at
        # its top level.
        for development_directory in Headers PrivateHeaders Modules; do
            rm -rf "${FRAMEWORK_PATH:?}/${development_directory}" "${FRAMEWORK_PATH:?}"/Versions/*/"${development_directory}"
        done
        # The reconstruction copied the original's Info.plist keys, Apple's copyright notice among
        # them (SourceModel's, and SourceEditorRegExSupport's, which the app does not embed); the
        # app ships no such notice. A macOS framework's Info.plist is in its Resources, an iOS
        # framework's at its top level.
        for information_property_list in "${FRAMEWORK_PATH}/Resources/Info.plist" "${FRAMEWORK_PATH}/Info.plist"; do
            if [ -f "${information_property_list}" ] && /usr/bin/plutil -extract NSHumanReadableCopyright raw "${information_property_list}" >/dev/null 2>&1; then
                /usr/bin/plutil -remove NSHumanReadableCopyright "${information_property_list}"
            fi
        done
        SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
    fi
    if [ -n "${SIGNING_IDENTITY}" ]; then
        /usr/bin/codesign --force --sign "${SIGNING_IDENTITY}" --timestamp=none --generate-entitlement-der "${FRAMEWORK_PATH}"
    fi
done
echo "Embedded SourceEditor ${VERSION} in ${DESTINATION_DIRECTORY}"
