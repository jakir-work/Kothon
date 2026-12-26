# Releasing a new version

Pushing code does not notify anyone. Users see an update only when a release is **published** on GitHub; drafts and pre-releases are ignored by the app.

1. In `Kothon/project.yml`, raise `CFBundleShortVersionString` (for example `0.2.0`) and `CFBundleVersion` by one. Run `xcodegen generate` in `Kothon/`.
2. Test the app, then commit and push.
3. Run `Kothon/scripts/make-dmg.sh`. It builds the last commit into `Kothon/build/dist/`.
4. On GitHub, create a release with the tag `v0.2.0`: `v` plus the exact version from step 1, numbers only. Attach the `.dmg` and `.sha256` files and describe the changes.
5. Publish it as the latest release. Installed copies notice it within a day or at the next launch.

The app only links to the download page. Builds are ad-hoc signed and not notarized, so after updating, users may have to choose **Open Anyway** and grant the Accessibility permission again.
