# Swiftify Release Process

This document describes how to create and publish a new release of Swiftify.

## Prerequisites

- Xcode installed and working
- **Apple Developer account** (paid, $99/year) configured in Xcode
- GitHub CLI (`gh`) installed and authenticated
- Write access to the `revunix/Swiftify` repository
- The Sparkle signing key in this Mac's login Keychain (see “Signing updates” below)

## Release Steps

### 1. Update Version Number

In Xcode:
1. Open the project in Xcode
2. Select the **Swiftify** project in the navigator
3. Select the **Swiftify** target
4. Go to the **General** tab
5. Update the **Version** field (e.g., `1.0`, `1.1`, `2.0`)
6. Increase the **Build** number by one. Sparkle compares this number, not the marketing
   version: a release whose build number is not higher reaches nobody. The release script
   refuses to publish one.

### 2. Commit Your Changes

Make sure all your changes are committed to git:

```bash
git status
git add -A
git commit -m "Prepare for v1.0 release"
```

### 3. Run the Release Script

```bash
./release.sh
```

The script will guide you through the entire process with interactive prompts.

### 4. Follow the Interactive Steps

The script will pause at each step and provide clear instructions:

#### Step 1: Create Archive
- In Xcode, go to **Product → Archive**
- Wait for the archive to complete
- Keep the Organizer window open

#### Step 2: Validate Archive
- In the Organizer, click **Validate App**
- Choose **Developer ID**
- Wait for validation to complete
- Ensure validation passes

#### Step 3: Distribute and Notarize
- Click **Distribute App**
- Choose **Developer ID**
- Choose **Upload** (sends to Apple for notarization)
- Wait 2-5 minutes for notarization to complete

#### Step 4: Export Notarized App
- Click **Distribute App** again
- Choose **Developer ID**
- Choose **Export** (NOT Upload this time)
- Export to `~/Desktop/Swiftify-Export`

### 5. Automatic Completion

After you export the notarized app, the script automatically:
- Verifies the app is properly signed and notarized
- Creates a ZIP file
- Signs the ZIP with Sparkle's EdDSA key and adds it to `appcast.xml`
- Uploads the ZIP to a GitHub release tagged `v{VERSION}`
- Publishes the same ZIP and the update feed on the `latest` release
- Tags as both `v{VERSION}` and `latest`
- Updates the Homebrew Cask formula with the new version and SHA256, when the tap is checked
  out locally
- Commits and pushes the formula changes

### 6. Updates (Sparkle)

Swiftify updates itself with [Sparkle 2](https://sparkle-project.org). The app reads

```
https://github.com/revunix/Swiftify/releases/latest/download/appcast.xml
```

which `release.sh` uploads with every release. The feed lists every published version, so a
user on an older build is offered the next one. `appcast.xml` in the repository is the local
copy the script extends; commit it with the release if you want its history in git.

Sparkle checks once a day in the background. **Swiftify › Check for Updates…** runs a check
by hand, and **Settings › Updates** shows the installed version, a **Check Now** button, and
the two automatic-update switches. Installing an update always asks unless the download
switch is on.

#### Signing updates

The ZIP is signed so the app can tell an update you published from one somebody else did.
The private key lives in this Mac's login Keychain; the public key is `SUPublicEDKey` in
`Swiftify/Info.plist`. The first key was made once with Sparkle's `generate_keys` tool, which
is in the Sparkle release archive:

```bash
~/Library/Application\ Support/Swiftify/SparkleTools/bin/generate_keys
```

Back the private key up somewhere safe, outside this repository:

```bash
~/Library/Application\ Support/Swiftify/SparkleTools/bin/generate_keys \
  -x ~/Desktop/swiftify-sparkle-private-key
```

Losing it means existing users cannot be updated without rotating the key. Never commit the
exported private key.

#### Ad-hoc test builds

Without a Developer ID certificate, `release.sh` signs the exported app ad-hoc
(`codesign --force --deep --sign -`). Sparkle accepts that as long as the archive has a valid
EdDSA signature and the new app's own bundle signature has sealed resources; a linker-only
signature is rejected as "improperly signed". Ad-hoc builds are not notarized, so macOS may
still warn about them when they are downloaded by hand. Use them only to test the update flow.

#### Testing an update

Build and run an older release, quit it, and run it again (Sparkle waits until the second
launch before its first scheduled check). To force a check, reset its timer first:

```bash
defaults delete rvdh.Swiftify SULastCheckTime
```

Then use **Check for Updates…** and watch Console.app for `Sparkle` messages.

### 7. Done!

The release is complete and published. The current build is at:

```
https://github.com/revunix/Swiftify/releases/latest
```

Installed copies with Sparkle find it on their next check, and a manual download can be made
from the same page.

## What Gets Released?

- **Archived app**: Optimized for Release (Product → Archive uses Release configuration)
- **Code signing**: Signed with Developer ID Application certificate
- **Notarization**: Notarized by Apple (no Gatekeeper warnings!)
- **Optimizations**: Full compiler optimizations enabled
- **Architecture**: arm64 only (Apple Silicon)
- **ZIP file**: Contains notarized `Swiftify.app` bundle
- **Update feed**: `appcast.xml`, on the `v{VERSION}` and `latest` releases
- **Location**: `revunix/Swiftify` releases

## Replacing an Existing Release

If you need to replace an existing release (e.g., to fix signing issues):

1. Run `./release.sh` as normal
2. When prompted that the release already exists, type `y` to replace it
3. The script will delete the old release and create a new one with the same version

## Verification

Run an older build and choose **Check for Updates…**. It should find the new version, show
its release notes from the GitHub release, and install and relaunch into it. The feed itself
can be read in the browser:

```
https://github.com/revunix/Swiftify/releases/latest/download/appcast.xml
```

## Troubleshooting

**"Release v1.0 already exists"**
- The script will ask if you want to replace it
- Type `y` to replace, or `n` to abort and update the version number

**Validation failed: "LSApplicationCategoryType"**
- This is already configured in the project (set to `public.app-category.music`)
- If you see this error, the Xcode project may need to be updated

**Notarization takes too long**
- Notarization usually takes 2-5 minutes
- You can check status at https://developer.apple.com/account
- If it fails, check the email associated with your Apple Developer account for details

**"Exported app not found"**
- Make sure you exported to `~/Desktop/Swiftify-Export`
- The script looks for `Swiftify.app` in this exact location

**Verification failed**
- The script verifies the app is properly notarized using `spctl`
- If verification fails, you can choose to continue anyway
- Check that your Developer ID certificate is valid in Xcode preferences

## Build Configuration Details

### Release Settings

The Release configuration includes:
- **Optimization Level**: `-O` (Optimize for Speed)
- **Whole Module Optimization**: Enabled
- **Architecture**: The standard architectures. The project sets no `ARCHS` or
  `EXCLUDED_ARCHS`. With the macOS 27 SDK, the standard is arm64 only
- **Code Signing**: Automatic with Developer ID
- **Hardened Runtime**: Enabled
- **App Sandbox**: Off since the change for Spotify's Soloist, which a sandboxed app cannot
  start (`plans/done/soloist-playback.md`). The first launch moves what the app kept in the
  old container out of it (`ContainerMigration`)

### Code Signing and Notarization

The app is:
1. **Signed** with your Developer ID Application certificate
2. **Notarized** by Apple's notary service
3. **Verified** with `spctl` before upload

This ensures users don't see Gatekeeper warnings when opening the app.

### Dependencies

The Sparkle package resolves when the project is opened or the Archive is built; nothing else
needs building. The app is Swift throughout. Soloist is not in the bundle: the app downloads it
from Spotify when the user sets it up.

## Notes

- The release script updates a Homebrew tap only when it is checked out at
  `~/code/spotifly/homebrew-spotifly`; the app itself does not depend on Homebrew
- Exported apps are saved to `~/Desktop/Swiftify-Export` and cleaned up after upload
- The source repo must have a clean working directory
