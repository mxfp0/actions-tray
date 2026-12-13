# App updates

Sparkle checks for updates automatically in release builds configured with a signed feed. Users can change this in Settings → Updates or choose **Check for Updates…**. Sparkle asks before installing by default and offers automatic installation as an opt-in. Builds without a feed provide a **GitHub Releases** link.

## Enable signed releases

1. Run `swift package resolve` to download the pinned Sparkle tools.
2. Run `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account actions-tray`. Add the printed public key as the GitHub Actions repository variable `SPARKLE_PUBLIC_ED_KEY`.
3. Use `generate_keys --account actions-tray -x <private-key-file>` to export the private key to a protected location. Set the GitHub Actions repository secret `SPARKLE_PRIVATE_ED_KEY` to the file contents, for example with `gh secret set SPARKLE_PRIVATE_ED_KEY < <private-key-file>`. Keep a secure backup of the key outside the repository.
4. Push a stable tag of the form `v1.2.3`. Use increasing version numbers for signed releases.

The workflow builds the universal app, signs the ZIP and appcast, and verifies both signatures before publishing them together. Sparkle requests `releases/latest/download/appcast.xml` and uses the versioned download URL in the feed. Keep the latest release pointed at a signed release once updates are enabled. The workflow leaves the latest signed release in place when publishing a manual-only release. Keep using the same key for each signed release so existing installations trust the feed and ZIP.

Install the first signed release manually to enroll an existing installation. To verify the update path, run that build from a writable application location, publish a newer signed release and use **Check for Updates…**. Confirm that Sparkle offers the new version and that the app relaunches into it.

Local builds use the release link unless both `SPARKLE_PUBLIC_ED_KEY` and an HTTPS `SPARKLE_FEED_URL` are supplied to `scripts/build-app.sh`. The app bundle is ad-hoc signed, and the Sparkle signatures provide authentication for the feed and update archives.

See the [Sparkle signing documentation](https://sparkle-project.org/documentation/#3-segue-for-security-concerns).
