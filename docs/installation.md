# Installation

## Double-click installation (end users)

Double-click **`Install SpeakFree.command`** in Finder (macOS 13.0 or later, Apple Silicon or Intel). No Terminal commands, Xcode, Swift, Python or Homebrew installation is required when installing a release package or prebuilt `SpeakFree.app`.

The installer (`scripts/install.sh`):
1. Verifies macOS 13+ and CPU architecture (`arm64` or `x86_64`) and refuses running with `sudo` or as `root`.
2. Locates a prebuilt `SpeakFree.app` (adjacent bundle, `build/SpeakFree.app`, or verified archive from `distribution/artifacts.json` checked via SHA-256, byte count, `codesign` and Gatekeeper; falling back to `scripts/build-app.sh` only in a developer checkout with Swift installed).
3. Cleanly quits any running SpeakFree instance before replacing (never overwriting a running bundle) and removes any duplicate copy in `/Applications/SpeakFree.app` if writable.
4. Installs to the consistent path `~/Applications/SpeakFree.app` and launches SpeakFree.

On first launch, **Settings → Gemini** opens if no API key is saved:
1. Paste your API key from [Google AI Studio](https://aistudio.google.com/apikey) and click **Save Key** (stored in macOS Keychain).
2. Click **Test Connection** to verify access to the selected Gemini model.
3. Open **Settings → Privacy** to grant **Microphone** and **Accessibility** permissions.

## Double-click uninstallation

Double-click **`Uninstall SpeakFree.command`** (or run `scripts/uninstall.sh`) to:
1. Unregister SpeakFree's `SMAppService` login item (`SpeakFree --unregister-login`) and unload/remove any SpeakFree LaunchAgent plists.
2. Cleanly quit SpeakFree and stop any remaining SpeakFree process.
3. Remove `~/Applications/SpeakFree.app`, `/Applications/SpeakFree.app` (if present) and `instance.lock`.
4. Prompt whether to also remove saved preferences, local transcription history (`history.json`), and the Gemini API key in macOS Keychain (defaults to keeping your data; legacy `0.1.0` `Models/` weights and unrelated apps/permissions/Keychain items are untouched).

## npm and Bun CLI

```bash
npm install -g speakfree   # or: bun add -g speakfree
speakfree                  # open SpeakFree (installs cataloged release on demand)
speakfree install          # install into ~/Applications without opening
speakfree status           # show bundle path, running state and diagnostics
speakfree doctor           # run native --doctor check
speakfree uninstall        # stop SpeakFree, remove login item and app (keeps data)
speakfree uninstall --purge # also remove saved settings, history and Keychain key
```

### Package-manager lifecycle limitations

- SpeakFree intentionally avoids `postinstall` / `preuninstall` lifecycle scripts: Bun blocks untrusted lifecycle scripts by default, npm script policies vary across versions and `--ignore-scripts`, and neither `npm uninstall -g speakfree` nor `bun remove -g speakfree` can reliably quit a running macOS app, unregister macOS Login Items or clean external `~/Applications/SpeakFree.app` bundles.
- Always run `speakfree uninstall` (or **`Uninstall SpeakFree.command`**) to remove the native app and background items, and run `npm uninstall -g speakfree` or `bun remove -g speakfree` separately to remove the CLI command.

### Local source build & CLI installation

```bash
scripts/build-app.sh
node distribution/bin/speakfree.mjs install --from build/SpeakFree.app --replace
node distribution/bin/speakfree.mjs status
```

## Code signing & Accessibility TCC persistence

- **Consistent bundle identity and path:** SpeakFree always builds with bundle identifier `org.speakfree.app` and installs to `~/Applications/SpeakFree.app`, avoiding duplicate-bundle permission conflicts.
- **Ad hoc signing limitation:** Local development builds default to ad hoc signing (`SPEAKFREE_SIGN_IDENTITY=-`). Because an ad hoc build's designated requirement includes its code hash, rebuilding `SpeakFree.app` can require toggling SpeakFree off/on (or removing the stale entry and re-adding the rebuilt bundle) in **System Settings → Privacy & Security → Accessibility**.
- **Production / Developer ID signing:** For stable Accessibility grants across updates and Gatekeeper distribution on clean Macs, build with `SPEAKFREE_SIGN_IDENTITY="Developer ID Application: ..."` (enabling hardened runtime and timestamping), then notarize, staple, and archive with `ditto` before populating `distribution/artifacts.json`. See [Apple code signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/).
