# FAQ

Answers on signing, device installation, private networks, and App Store compliance. For command-line diagnostics and error messages, see [Troubleshooting](troubleshooting.md).

## Scope, signing, and App Store compliance

### How does iOSparkle differ from TestFlight, and do I need an Apple Developer Enterprise account?

A standard $99 Apple Developer Program account works out of the box using a **Development** or **Ad Hoc** (`release-testing`) export. You do not need an Apple Developer Enterprise (`In-House`) account, and builds publish to your **Channel** in seconds with no Beta App Review queue.

The trade-off is device scope: Development and Ad Hoc provisioning profiles authorize a fixed list of registered device UDIDs (subject to Apple's annual device limit per product family). That makes iOSparkle ideal for rapid internal and team iteration, while TestFlight remains the right tool for broad external beta distribution.

### Will integrating iOSparkle cause App Store review rejection?

No, provided the shipping target keeps iOSparkle compiled out. With [Dual-Target or Single-Target isolation](quickstart.md#1-choose-an-isolation-pattern), the App Store variant neither links `iOSparkle` nor defines `IOSPARKLE_ENABLED`, leaving zero self-update code, symbols, or `itms-services://` strings in the shipping binary.

Run `iosparkle audit-appstore` on every shipping archive before submission ([CLI & App Store Audit](cli-and-audit.md#iosparkle-audit-appstore)); it passes with exit code `0` only when all five checks confirm zero residue.

### Can updates install silently in the background, and why does the app close when I tap Update?

No. Outside MDM-managed devices, iOS always requires user confirmation via the system install dialog before an over-the-air update begins.

Once you confirm, `IOSparkleUpdater` saves scene restoration state, runs any `beforeExitForInstall` hook (bounded by `exitHookTimeout`, 2 seconds by default), and terminates the process immediately so iOS can replace the app bundle without deadlocking against a running app ([Writing the exit hook](client-sdk.md#writing-the-exit-hook)). Download and install progress appears on the Home Screen icon.

## Device installation

### Why can't someone's iPhone install the build — or open it after installing — even though the link loads?

Four causes account for almost every failed install on a physical device:

1. **The device UDID is missing from the embedded provisioning profile (`embedded.mobileprovision`).** Your signing certificate identifies your developer team, whereas the Development or Ad Hoc provisioning profile inside the `.ipa` lists the exact devices allowed to install that package. Adding a new device UDID in the Apple Developer portal does **not** retroactively authorize `.ipa` files already published on a Channel — you must regenerate the profile, archive and export again, and run `iosparkle publish` with a new build.
2. **The phone has never been run from Xcode (Developer Mode and certificate trust).** On iOS 16 and later, both Development and Ad Hoc builds require **Settings › Privacy & Security › Developer Mode** (plus a restart). Xcode prompts to enable Developer Mode over USB or wireless debugging, but an OTA install cannot turn it on for you. A first-time development-signed install also requires trusting the signing certificate under **Settings › General › VPN & Device Management**.
3. **Bundle identifier conflict with an App Store or TestFlight install.** iOS refuses to install an OTA package over an app with the same bundle identifier unless that app was itself installed with a provisioning profile. Give your development variant a dedicated `.dev` identifier such as `com.example.myapp.dev` so both builds coexist on one device and OTA updates replace the development build in place without deleting the App Store app or losing its data ([Why a separate `.dev` bundle identifier](quickstart.md#why-a-separate-dev-bundle-identifier)).
4. **The iOS system installer cannot fetch `manifest.plist` or the `.ipa` over trusted HTTPS.** After handoff, a separate system process fetches both files with none of the **Host App**'s headers, cookies, or `Info.plist` certificate exceptions. Confirm the device is on the Channel's network and trusts its TLS certificate ([Troubleshooting](troubleshooting.md#the-device-will-not-install)).

## Private networks vs. the public internet

### Should I host my Channel on a private network or the public internet?

Host your Channel on a **private network** rather than the public internet whenever your testers can reach one. Development builds often contain unreleased features and symbols; keeping the Channel off the public internet eliminates public exposure while needing zero auth code, tokens, or presigning Workers — just the four static files ([Tier 1: zero-code static](self-hosting.md#tier-1-zero-code-static)).

Two zero-code private-network setups satisfy iOS's strict TLS rules:

- **Overlay tunnel:** **Tailscale Serve** (`https://<machine>.<tailnet>.ts.net/...`, with automatic Let's Encrypt HTTPS) or **WireGuard / Surge Ponte** with your own domain and an ACME **DNS-01** Let's Encrypt certificate — reachable from anywhere while the tunnel is connected.
- **Office or home Wi-Fi (LAN):** Local or split-horizon DNS pointing your own domain (`ota.example.com`) at an internal host serving an ACME **DNS-01** Let's Encrypt certificate — devices on that Wi-Fi install directly with **no VPN app and no custom root CA**.

Avoid plain `http://`, a raw LAN IP address, or a self-signed certificate (unless a private root CA is manually installed and granted full trust on every test device): the iOS system installer enforces App Transport Security against the system trust store and ignores `Info.plist` exceptions.

Use public hosting — a [Capability URL](self-hosting.md#capability-url) or a [dynamic presigner](self-hosting.md#tier-2-a-dynamic-presigner) — only when external testers cannot join your private network or tailnet.

### If my Channel is only reachable on an internal network, what happens when I open the app on cellular outside the network?

Nothing breaks, and no error alert is shown. Automatic checks use an ephemeral, cacheless request with a short `requestTimeout` (`4` seconds by default) and swallow network failures silently. The Host App behaves normally off-network and picks up updates automatically the next time it returns to the foreground on your private network or tunnel.

## Day-to-day workflow

### Will update alerts interrupt me while debugging from Xcode?

No. `allowsAutomaticChecksInDebugBuilds` defaults to `false` ([`Configuration`](client-sdk.md#configuration)), so `Debug` runs skip automatic foreground alerts. Whenever you want to test the **Feed** or switch back to the latest published `-O` build, open **Developer Updates** and tap **Check Now**.

### How do I bring back an update prompt after tapping Later?

Tapping **Later** suppresses automatic prompts only for that specific `build` number (remembered per Channel and bundle identifier). Publishing a newer build prompts again automatically; to re-offer or install the same build right away, open **Developer Updates** and tap **Reset Dismissed Update** or **Update** ([The alert never appears](troubleshooting.md#the-alert-never-appears)).
