# iOSparkle

In-app over-the-air update discovery and installation for non-App Store iOS and iPadOS development builds, isolated with zero residue from App Store releases.

## Language

**Channel**:
A dedicated update stream for a single variant of a Host App, published at its own location.
_Avoid_: Server, backend, environment

**Feed**:
The static release catalog published by a Channel describing its current available build and installation manifest.
_Avoid_: Appcast, API, endpoint

**Host App**:
An iOS or iPadOS application that integrates iOSparkle to receive development self-updates.
_Avoid_: Client app, consumer, parent app

**App Store Audit**:
A compliance verification proving that a Host App's App Store distribution artifact contains zero self-update code or metadata residue.
_Avoid_: Lint check, binary scan
