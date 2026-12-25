#!/bin/bash

# Swiftify Release Script
# Creates a notarized build, or an ad-hoc build without an Apple account, and publishes it to
# GitHub Releases.
#
# USAGE:
#   1. Update version in Xcode project settings (MARKETING_VERSION and CURRENT_PROJECT_VERSION)
#   2. Commit the changes
#   3. Run: ./release.sh          (Developer ID + notarization, through Xcode's Organizer)
#      or:  ./release.sh --free   (build here, ad-hoc sign, no Apple Developer account)
#   4. Follow the interactive prompts
#
# REQUIREMENTS:
#   - Xcode installed
#   - GitHub CLI (gh) installed and authenticated
#   - Write access to the app repository on GitHub
#   - The Sparkle signing key in the login Keychain (see RELEASE.md)
#   - For the default mode only: an Apple Developer account configured in Xcode
#
# The build is signed with Developer ID and notarized by Apple, or ad-hoc signed with --free.
# Releases and the Sparkle update feed are published to this repository.

set -e  # Exit on error

APP_REPO="${APP_REPO:-revunix/Swiftify}"
FREE_RELEASE=false
if [[ "${1:-}" == "--free" ]]; then
    FREE_RELEASE=true
fi

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${GREEN}Swiftify Release Script${NC}"
echo "======================="

# Get current version from Xcode project
MARKETING_VERSION=$(xcodebuild -showBuildSettings -scheme Swiftify 2>/dev/null | grep "MARKETING_VERSION" | head -1 | awk '{print $3}')
BUILD_NUMBER=$(xcodebuild -showBuildSettings -scheme Swiftify 2>/dev/null | grep "CURRENT_PROJECT_VERSION" | head -1 | awk '{print $3}')
VERSION="${MARKETING_VERSION}"

echo -e "\n${YELLOW}Current version: ${VERSION}${NC}"

# Check if this version already exists as a release
REPLACE_EXISTING=false
if gh release view "v${VERSION}" --repo "$APP_REPO" &> /dev/null; then
    echo -e "${YELLOW}Warning: Release v${VERSION} already exists!${NC}"
    read -p "Do you want to replace it? (y/N): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        REPLACE_EXISTING=true
        echo -e "${YELLOW}Will replace existing release v${VERSION}${NC}"
    else
        echo -e "${RED}Aborted. Please update the version in Xcode before releasing.${NC}"
        exit 1
    fi
fi

if [ "$FREE_RELEASE" = true ]; then
    echo -e "\n${BLUE}════════════════════════════════════════════════════════${NC}"
    echo -e "${BLUE}  BUILD (AD-HOC, NO DEVELOPER ID)${NC}"
    echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"

    if [ -n "$(git status --porcelain)" ]; then
        echo -e "${YELLOW}Warning: the working tree has uncommitted changes; the release will be built from them.${NC}"
        read -p "Continue? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            echo "Aborted."
            exit 1
        fi
    fi

    echo -e "\n${YELLOW}Building Release...${NC}"
    xcodebuild -project Swiftify.xcodeproj -scheme Swiftify -configuration Release \
        -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build

    BUILD_DIR=$(xcodebuild -project Swiftify.xcodeproj -scheme Swiftify -configuration Release \
        -showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR /{print $3}')
    APP_PATH="${BUILD_DIR}/Swiftify.app"

    if [ ! -d "$APP_PATH" ]; then
        echo -e "${RED}Error: Release app not found at ${APP_PATH}${NC}"
        exit 1
    fi

    echo -e "\n${YELLOW}Ad-hoc signing ${APP_PATH}...${NC}"
    codesign --force --deep --sign - "$APP_PATH"

    # The widget extension is sandboxed and needs that entitlement to load at all; the deep
    # ad-hoc signing above strips every nested entitlement. Sign it with its own, then seal the
    # app around it again, since re-signing a nested bundle invalidates the outer signature.
    WIDGET_APPEX="$APP_PATH/Contents/PlugIns/SwiftifyWidgets.appex"
    if [ -d "$WIDGET_APPEX" ]; then
        codesign --force --sign - \
            --entitlements "${PWD}/SwiftifyWidgets/SwiftifyWidgets.entitlements" \
            "$WIDGET_APPEX"
        codesign --force --sign - "$APP_PATH"
    fi

    codesign --verify --deep --strict "$APP_PATH"
else
    # Export location for the notarized app
    EXPORT_DIR="$HOME/Desktop/Swiftify-Export"

    echo -e "\n${BLUE}════════════════════════════════════════════════════════${NC}"
    echo -e "${BLUE}  XCODE NOTARIZATION WORKFLOW${NC}"
    echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
    echo -e "\nComplete these steps in Xcode, then press Enter:\n"

    echo -e "${YELLOW}1. ARCHIVE${NC}"
    echo -e "   • Product → Archive"
    echo -e "   • Wait for completion (Organizer window will open)\n"

    echo -e "${YELLOW}2. VALIDATE${NC}"
    echo -e "   • Select latest archive"
    echo -e "   • Click ${GREEN}Validate App${NC} → ${GREEN}Developer ID${NC}"
    echo -e "   • Click ${GREEN}Next${NC} through dialogs"
    echo -e "   • Wait for: ${GREEN}'Successfully passed all validation checks'${NC}\n"

    echo -e "${YELLOW}3. DISTRIBUTE (Upload for Notarization)${NC}"
    echo -e "   • Click ${GREEN}Distribute App${NC} → ${GREEN}Developer ID${NC} → ${GREEN}Upload${NC}"
    echo -e "   • Click ${GREEN}Next${NC} through dialogs"
    echo -e "   • ${YELLOW}Wait for notarization (2-5 minutes)${NC}"
    echo -e "   • Wait for notarization success message\n"

    echo -e "${YELLOW}4. EXPORT${NC}"
    echo -e "   • Click ${GREEN}Distribute App${NC} → ${GREEN}Developer ID${NC} → ${GREEN}Export${NC}"
    echo -e "   • Export location: ${GREEN}${EXPORT_DIR}${NC}"
    echo -e "   • Click ${GREEN}Export${NC}\n"

    echo -e "${BLUE}════════════════════════════════════════════════════════${NC}\n"

    read -p "Press Enter when all steps are complete and app is exported..."

    # Find the exported app
    APP_PATH="${EXPORT_DIR}/Swiftify.app"

    if [ ! -d "$APP_PATH" ]; then
        echo -e "${RED}Error: Exported app not found at ${APP_PATH}${NC}"
        echo "Please make sure you exported to the correct location."
        exit 1
    fi

    echo -e "\n${GREEN}Found exported app!${NC}"

    # Verify it's notarized
    echo -e "\n${YELLOW}Verifying notarization...${NC}"
    if spctl -a -vv "$APP_PATH" 2>&1 | grep -q "accepted"; then
        echo -e "${GREEN}✓ App is properly signed and notarized${NC}"
    else
        echo -e "${YELLOW}Warning: Could not verify notarization${NC}"
        read -p "Continue anyway? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            echo "Aborted."
            exit 1
        fi
    fi

    # Sparkle rejects an app that is only linker-signed: the bundle has no sealed resources, so
    # its code signature is invalid. Without a Developer ID certificate, an ad-hoc signature over
    # the whole bundle is enough for Sparkle's EdDSA check and for a test build to update itself.
    if ! codesign --verify --deep --strict "$APP_PATH" 2>/dev/null; then
        echo -e "${YELLOW}Ad-hoc signing the exported app (no Developer ID signature found)...${NC}"
        codesign --force --deep --sign - "$APP_PATH"
        codesign --verify --deep --strict "$APP_PATH"
    fi
fi

# Create zip archive
ZIP_NAME="Swiftify-${VERSION}.zip"
echo -e "\n${YELLOW}Creating archive: ${ZIP_NAME}${NC}"

# ditto, not `zip`: zip follows symlinks by default, and Sparkle.framework is full of them
# (Versions/Current, Sparkle, Autoupdate). Flattening those changes the sealed bundle and can
# invalidate its signature once the archive is extracted.
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "${PWD}/${ZIP_NAME}"

# Calculate SHA256 for Homebrew formula
SHA256=$(shasum -a 256 "${ZIP_NAME}" | awk '{print $1}')
echo -e "${GREEN}SHA256: ${SHA256}${NC}"

# Delete existing release if replacing
if [ "$REPLACE_EXISTING" = true ]; then
    echo -e "\n${YELLOW}Deleting existing release v${VERSION}...${NC}"
    gh release delete "v${VERSION}" --yes --repo "$APP_REPO" 2>/dev/null || true
    # Also delete the tag: a release delete leaves it behind, and the recreate below reuses it
    # rather than moving it, so the replacement would point at the first attempt's commit.
    gh api -X DELETE "repos/${APP_REPO}/git/refs/tags/v${VERSION}" &>/dev/null || true
    git tag -d "v${VERSION}" &>/dev/null || true
fi

# Extract changelog entry for this version
CHANGELOG_FILE="${PWD}/CHANGELOG.md"
CHANGELOG_ENTRY=""
if [ -f "$CHANGELOG_FILE" ]; then
    # Extract the section for this version (from ## [VERSION] to next ## or end)
    CHANGELOG_ENTRY=$(awk "/^## \[${VERSION}\]/{flag=1; next} /^## \[/{flag=0} flag" "$CHANGELOG_FILE")
fi

# Sparkle shows this markdown in its update window. It is embedded in the appcast, so the
# window never opens a web page for it.
NOTES_FILE="${PWD}/Swiftify-${VERSION}.md"
if [ -n "$CHANGELOG_ENTRY" ]; then
    printf '%s\n' "$CHANGELOG_ENTRY" > "$NOTES_FILE"
else
    printf 'Swiftify %s\n' "$VERSION" > "$NOTES_FILE"
fi

# The update feed Sparkle reads. Take the last release's copy first, so this machine does not
# have to keep every archive: the new item is added to the feed's existing items.
echo -e "\n${YELLOW}Preparing update feed (appcast.xml)...${NC}"
gh release download latest --pattern appcast.xml --dir "$PWD" --repo "$APP_REPO" --clobber 2>/dev/null || true

APPCAST_ARGS=(
    --zip "${PWD}/${ZIP_NAME}"
    --version "${VERSION}"
    --build "${BUILD_NUMBER}"
    --repo "${APP_REPO}"
    --appcast "${PWD}/appcast.xml"
    --notes "${NOTES_FILE}"
)
if [ "$REPLACE_EXISTING" = true ]; then
    APPCAST_ARGS+=(--replace)
fi
"${PWD}/script/appcast.sh" "${APPCAST_ARGS[@]}"

# Create the GitHub release with the feed as an asset: Info.plist points Sparkle at
# /releases/latest/download/appcast.xml, so the release GitHub calls latest has to carry it.
echo -e "\n${YELLOW}Creating GitHub release v${VERSION} on ${APP_REPO}...${NC}"

gh release create "v${VERSION}" \
    "${ZIP_NAME}" \
    "appcast.xml" \
    --title "Swiftify ${VERSION}" \
    --notes "## What's New

${CHANGELOG_ENTRY}

## Download and Install

- **Homebrew**: \`brew install ralph/spotifly/spotifly\`
- **Manual**: Download Swiftify-${VERSION}.zip, extract, and move to Applications

**Note:** This version is signed and notarized with Apple Developer ID. No Gatekeeper warnings!

[Full Changelog](https://github.com/${APP_REPO}/blob/main/CHANGELOG.md)" \
    --repo "$APP_REPO"

# Update the 'latest' tag. The tag has to go with the release: deleting a release leaves its
# tag behind, and `gh release create` reuses an existing one rather than moving it — so without
# this the 'latest' release keeps pointing at whatever commit first created the tag.
echo -e "${YELLOW}Updating 'latest' tag...${NC}"
cp "${ZIP_NAME}" "Swiftify-latest.zip"

gh release delete latest --yes --repo "$APP_REPO" 2>/dev/null || true
gh api -X DELETE "repos/${APP_REPO}/git/refs/tags/latest" &>/dev/null || true
gh release create latest \
    "${ZIP_NAME}" \
    "appcast.xml" \
    --title "Swiftify (Latest)" \
    --notes "Latest stable release of Swiftify (v${VERSION})

## What's New

${CHANGELOG_ENTRY}

## Download and Install

- **Homebrew**: \`brew install ralph/spotifly/spotifly\`
- **Manual**: Download Swiftify-latest.zip, extract, and move to Applications

[Full Changelog](https://github.com/${APP_REPO}/blob/main/CHANGELOG.md) · [All Releases](https://github.com/${APP_REPO}/releases)" \
    --repo "$APP_REPO"
gh release upload latest "Swiftify-latest.zip" "appcast.xml" --clobber --repo "$APP_REPO"

echo -e "\n${GREEN}Release created successfully!${NC}"
echo ""
echo -e "Release: https://github.com/${APP_REPO}/releases/download/v${VERSION}/${ZIP_NAME}"
echo -e "Update feed: https://github.com/${APP_REPO}/releases/latest/download/appcast.xml"

# Update Homebrew Cask formula
echo -e "\n${YELLOW}Updating Homebrew Cask formula...${NC}"

HOMEBREW_TAP_DIR="$HOME/code/spotifly/homebrew-spotifly"
CASK_FILE="${HOMEBREW_TAP_DIR}/Casks/spotifly.rb"

if [ -d "$HOMEBREW_TAP_DIR" ] && [ -f "$CASK_FILE" ]; then
    # Update version and SHA256 in the Cask formula
    sed -i '' "s/version \".*\"/version \"${VERSION}\"/" "$CASK_FILE"
    sed -i '' "s/sha256 \".*\"/sha256 \"${SHA256}\"/" "$CASK_FILE"

    # Commit and push changes
    cd "$HOMEBREW_TAP_DIR"
    git add Casks/spotifly.rb
    git commit -m "Update Swiftify to version ${VERSION}"
    git push

    echo -e "${GREEN}Homebrew formula updated and pushed!${NC}"
    cd "$OLDPWD"
else
    echo -e "${YELLOW}Homebrew tap directory not found at ${HOMEBREW_TAP_DIR}${NC}"
    echo -e "${YELLOW}Manual update required:${NC}"
    echo "1. Update the Homebrew Cask formula in homebrew-spotifly repository"
    echo "2. Update the SHA256 hash to: ${SHA256}"
    echo "3. Update the version to: ${VERSION}"
fi

# Clean up
rm -f "${ZIP_NAME}" "Swiftify-latest.zip" "$NOTES_FILE"

echo -e "\n${GREEN}✓ Release complete!${NC}"
echo -e "\nUsers can now install with:"
echo -e "  ${GREEN}brew upgrade ralph/spotifly/spotifly${NC}"
echo ""
echo -e "Or for new installations:"
echo -e "  ${GREEN}brew install ralph/spotifly/spotifly${NC}"
echo ""
