# Native Xcode samples

Open either `.xcodeproj` directly in Xcode. Both Host Apps support iOS 16 and use the Swift package at the repository root.

| Project | Shared scheme | Archive configuration | Bundle ID |
| --- | --- | --- | --- |
| DualTargetSample | SampleApp | Release | `com.example.iosparkle.dual` |
| DualTargetSample | SampleAppDev | Release | `com.example.iosparkle.dual.dev` |
| SingleTargetSample | SingleSampleApp | Release | `com.example.iosparkle.single` |
| SingleTargetSample | SingleSampleApp-DevOTA | DevOTA | `com.example.iosparkle.single.dev` |

`DualTargetSample` is the recommended integration. Only `SampleAppDev` links iOSparkle. In `SingleTargetSample`, the `Release` configuration excludes `iOSparkle.o` from linking. The `SingleSampleApp` scheme's Run action uses `Debug` with OTA enabled, and its Archive action uses the shipping configuration.

Both development variants use placeholder Channel URLs. To try OTA updates on a device, configure signing and set the updater URL to a Channel whose Feed matches the development bundle ID.

From the repository root, run the same gate used in CI with Xcode 16 or later, Swift 6, and `jq` installed.

```sh
./scripts/ci-verify-audit.sh
```

The script tests both Swift packages and builds unsigned archives in a shared DerivedData and build products directory. Both shipping archives must pass all five App Store Audit checks. Both development archives must fail with findings in the Mach-O bytes and dSYM symbols. Use `--keep-temp` to retain the archives, JSON reports, and DerivedData for inspection.
