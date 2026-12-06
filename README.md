# iOSparkle

iOSparkle provides over-the-air update discovery and installation for non-App Store development builds of iOS and iPadOS apps.

Documentation is published at [iosparkle.justinyan.app](https://iosparkle.justinyan.app/), with an agent index at [`/llms.txt`](https://iosparkle.justinyan.app/llms.txt).

The root Swift package exports one dependency-free, resource-free library target. A **Host App** links it only in development builds and gates imports and calls with an explicit compilation condition such as `IOSPARKLE_ENABLED`. An **App Store Audit** verifies that the App Store distribution artifact contains zero self-update code or metadata.

The standalone Swift package in `cli/` builds the `iosparkle` command-line tool for macOS. Its planned commands allocate build numbers, publish and verify releases, and run the App Store Audit. Use `swift run --package-path cli iosparkle --help` to see the commands.

A **Channel** is an update stream for one Host App variant. Each Channel is a static directory, such as `https://ota.example.com/my-app-dev/` for `com.example.myapp.dev`, with four files.

| File | Purpose |
| --- | --- |
| `feed.json` | The **Feed**, a v1 JSON catalog describing the current build and its installation manifest. |
| `manifest.plist` | The installation manifest that points iOS to the app package. |
| `app-<build>.ipa` | The app package, with an immutable filename based on its build number. |
| `index.html` | The landing page for first-time installation. |

iOSparkle is inspired by Sparkle for macOS and has no affiliation with, sponsorship from, or endorsement by the Sparkle Project or Apple Inc.

Released under the [Apache License 2.0](LICENSE). See [TRADEMARKS.md](TRADEMARKS.md) for use of the iOSparkle name and logo.
