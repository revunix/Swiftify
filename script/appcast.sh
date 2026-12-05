#!/bin/bash

# Adds one signed item to appcast.xml, the feed Sparkle reads.
#
# USAGE:
#   ./script/appcast.sh --zip Swiftify-2.1.0.zip --version 2.1.0 --build 12 \
#       --notes RELEASE_NOTES.md
#
# The zip must be the app archive from the release. Its EdDSA signature and length go into the
# item's enclosure, and the item points at the asset on the GitHub release. The notes, when
# given, are markdown and are embedded in the item, so Sparkle shows them in its update window
# rather than opening a web page. Existing items stay in the feed, and an item for the same
# version or build is replaced.
#
# REQUIRES:
#   - Sparkle's sign_update tool, which comes in the Sparkle release archive:
#     https://github.com/sparkle-project/Sparkle/releases
#     The script looks in ~/Library/Application Support/Swiftify/SparkleTools/bin and in
#     Xcode's resolved package artifacts.
#   - The Sparkle signing key in the login Keychain. `generate_keys` made it once; see
#     RELEASE.md, "Signing updates".

set -euo pipefail

REPO="revunix/Swiftify"
APPCAST="$(cd "$(dirname "$0")/.." && pwd)/appcast.xml"
MIN_MACOS="27.0"
ZIP=""
VERSION=""
BUILD=""
NOTES=""
REPLACE=false

usage() {
    sed -n '3,14p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --zip) ZIP="$2"; shift 2 ;;
        --version) VERSION="$2"; shift 2 ;;
        --build) BUILD="$2"; shift 2 ;;
        --repo) REPO="$2"; shift 2 ;;
        --appcast) APPCAST="$2"; shift 2 ;;
        --min-macos) MIN_MACOS="$2"; shift 2 ;;
        --notes) NOTES="$2"; shift 2 ;;
        --replace) REPLACE=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
    esac
done

if [[ ! -f "$ZIP" ]]; then
    echo "Error: update archive not found at $ZIP" >&2
    exit 1
fi
if [[ -z "$VERSION" || -z "$BUILD" ]]; then
    echo "Error: --version and --build are required." >&2
    exit 2
fi
if [[ -n "$NOTES" && ! -f "$NOTES" ]]; then
    echo "Error: release notes not found at $NOTES" >&2
    exit 1
fi

# Sparkle's tools, first from the copy this machine keeps, then from Xcode's package artifacts.
SIGN_UPDATE="${SPARKLE_SIGN_UPDATE:-}"
if [[ -z "$SIGN_UPDATE" ]]; then
    for candidate in \
        "$HOME/Library/Application Support/Swiftify/SparkleTools/bin/sign_update" \
        "$HOME"/Library/Developer/Xcode/DerivedData/Swiftify-*/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update
    do
        if [[ -x "$candidate" ]]; then
            SIGN_UPDATE="$candidate"
            break
        fi
    done
fi
if [[ -z "$SIGN_UPDATE" ]]; then
    echo "Error: Sparkle's sign_update was not found." >&2
    echo "Download Sparkle from https://github.com/sparkle-project/Sparkle/releases and extract it to:" >&2
    echo "  $HOME/Library/Application Support/Swiftify/SparkleTools" >&2
    exit 1
fi

# Sparkle compares these, not the marketing version, so a release with an already-published
# build reaches nobody.
if [[ -f "$APPCAST" ]]; then
    PREVIOUS_BUILD=$(grep -o '<sparkle:version>[0-9]*</sparkle:version>' "$APPCAST" \
        | sed 's/[^0-9]//g' | sort -n | tail -1)
    if [[ -n "$PREVIOUS_BUILD" ]]; then
        if [[ "$BUILD" -lt "$PREVIOUS_BUILD" ]] \
            || { [[ "$BUILD" -eq "$PREVIOUS_BUILD" && "$REPLACE" != true ]]; }; then
            echo "Error: build $BUILD is not newer than $PREVIOUS_BUILD in $APPCAST." >&2
            echo "Raise CURRENT_PROJECT_VERSION in Xcode, archive again, and release that build." >&2
            exit 1
        fi
    fi
fi

echo "Signing $(basename "$ZIP")..."
SIGNATURE=$("$SIGN_UPDATE" -p "$ZIP")
LENGTH=$(stat -f%z "$ZIP")
URL="https://github.com/${REPO}/releases/download/v${VERSION}/$(basename "$ZIP")"

python3 - "$APPCAST" "$VERSION" "$BUILD" "$URL" "$LENGTH" "$SIGNATURE" "$MIN_MACOS" "$REPO" "$NOTES" <<'PY'
import datetime
import email.utils
import os
import sys
import xml.etree.ElementTree as ET

appcast, version, build, url, length, signature, min_macos, repo, notes = sys.argv[1:]

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)
ET.register_namespace("dc", "http://purl.org/dc/elements/1.1/")

if os.path.exists(appcast):
    tree = ET.parse(appcast)
    root = tree.getroot()
    channel = root.find("channel")
    if channel is None:
        sys.exit(f"Error: {appcast} has no <channel>.")
else:
    root = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = "Swiftify"
    ET.SubElement(channel, "link").text = f"https://github.com/{repo}"
    ET.SubElement(channel, "description").text = "Swiftify updates"
    ET.SubElement(channel, "language").text = "en"
    tree = ET.ElementTree(root)

# A replaced release keeps its version or build: take the old item out first.
for item in list(channel.findall("item")):
    old_version = item.find(f"{{{SPARKLE}}}version")
    old_short = item.find(f"{{{SPARKLE}}}shortVersionString")
    if (old_version is not None and old_version.text == build) or (
        old_short is not None and old_short.text == version
    ):
        channel.remove(item)

item = ET.Element("item")
ET.SubElement(item, "title").text = f"Version {version}"
ET.SubElement(item, "link").text = f"https://github.com/{repo}"
ET.SubElement(item, f"{{{SPARKLE}}}version").text = build
ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version
ET.SubElement(item, "pubDate").text = email.utils.format_datetime(
    datetime.datetime.now(datetime.timezone.utc)
)

# Markdown from the changelog, embedded rather than linked: Sparkle renders it in the update
# window itself, with no web page and no navigation.
if notes:
    with open(notes, encoding="utf-8") as handle:
        body = handle.read().strip()
    ET.SubElement(
        item, "description", {f"{{{SPARKLE}}}format": "markdown"}
    ).text = body

ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = min_macos
ET.SubElement(
    item,
    "enclosure",
    {
        "url": url,
        "length": length,
        "type": "application/octet-stream",
        f"{{{SPARKLE}}}edSignature": signature,
    },
)

first_item = next(
    (index for index, child in enumerate(channel) if child.tag == "item"),
    len(channel),
)
channel.insert(first_item, item)

ET.indent(tree, space="    ")
tree.write(appcast, encoding="utf-8", xml_declaration=True)
with open(appcast, "a", encoding="utf-8") as feed:
    feed.write("\n")
PY

echo "Appcast updated: $APPCAST"
echo "Feed: https://github.com/${REPO}/releases/latest/download/appcast.xml"
