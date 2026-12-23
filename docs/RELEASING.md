# Building Portal

Use an Apple Silicon Mac with Xcode 26 or newer and the macOS 26 SDK. The deployment target is macOS 14. No third-party runtime dependencies.

```sh
bash scripts/package.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
```

The script builds a separate app with an ad hoc signature and the public bundle ID io.github.AresNing.Portal. It type-checks the capture harness, verifies the extracted arm64 executable, runs localization and geometry tests, and writes a ZIP and checksum in dist/. Local builds and downloads may require separate Screen Recording permission.

## Manual QA

Unzip the release into a clean directory. With other copies closed, run `Portal.app/Contents/MacOS/Portal --smoke` in a desktop session. This uses synthetic frames and can beep. For real capture run `bash Tests/capture.sh` from the checkout in a desktop session with Screen Recording permission. The fixture opens a test window and checks cropping, alerts, freezing and teardown. Never attach private screen captures to bug reports.

## Publishing

1. Update VERSION and add releases/VERSION.md using the actual numeric version. Run the package script. Check the privacy text and localized guides.
2. Merge through a pull request after **MVP checks** succeeds. The same job runs on main. No signing keys or release tokens are needed in a pull request.
3. From the tested commit on main run `git tag "v$(cat VERSION)" && git push origin "v$(cat VERSION)"`. Tag builds require a matching version and a commit reachable from main.
4. Only the tag publish job gets contents write access. It verifies the transferred checksum before creating a release. Download the published assets into a fresh directory, verify SHA256SUMS and test the extracted app. Never reuse a published tag.
