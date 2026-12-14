# SpeakFree CLI

`npm install -g speakfree` or `bun add -g speakfree` installs the `speakfree` launcher once the package is published. It uses no package-manager lifecycle scripts (avoiding Bun script blocks and npm script-policy inconsistencies). Run `speakfree` to install the cataloged native app on demand and launch it, or run `speakfree install` to install into `~/Applications/SpeakFree.app` without launching.

For a local source build, use `node distribution/bin/speakfree.mjs install --from build/SpeakFree.app --replace`. Use `speakfree status` or `speakfree doctor` to inspect the native installation.

Configure your Gemini API key inside SpeakFree Settings. Dictation requires an internet connection and sends each recording to Google's Gemini API.

Because `npm uninstall -g speakfree` and `bun remove -g speakfree` remove only the CLI package (and never reliably clean external `.app` bundles or macOS Login Items), run `speakfree uninstall` (or double-click `Uninstall SpeakFree.command`) to stop SpeakFree, unregister its login item, and remove `SpeakFree.app`. Pass `--purge` to also remove saved preferences, local history, and Gemini Keychain credentials.

The distribution catalog is empty during local development. For each published build, add a `darwin-arm64` or `darwin-x64` entry to `artifacts.json` with the HTTPS ZIP `url`, exact `bytes`, and SHA-256 `sha256`. The ZIP must contain `SpeakFree.app` at its root. Use a Developer ID signature and staple Apple's notarization ticket to the app before creating the ZIP. The CLI validates the archive before extraction, checks the code signature and macOS distribution policy, and preserves Apple's launch protections.

Run `node --test distribution/test/*.test.mjs` here to exercise download verification, installer lifecycle, and `.command` checks.
