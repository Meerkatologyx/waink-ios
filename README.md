# WAiNK for iPhone

A native SwiftUI car scanner modelled on the WAiNK phone app from GTA VI. You point the camera at a car and hold, and the app shows the car's card.

## How it works

- **Viewfinder.** The live back camera shows the scan reticle: four rounded corner brackets. Every 0.35 s, Vision's image classifier checks the middle of the frame for a vehicle. When it finds one, the brackets go solid and the six-petal WAiNK flower appears.
- **Hold to WAiNK it.** Hold anywhere on the screen.
  - The petals close in over 0.8 s, hold for a moment, then burst outward and fade.
  - Meanwhile the car lights up in the app-icon rainbow: a rotating tint, a light sweep and a glowing outline, spreading out from the reticle.
  - The car is cut out by Vision's foreground instance mask (iOS 17).
  - Timings and petal geometry were measured frame by frame from gameplay footage.
- **Identification.** The frozen frame is sent to Claude, which returns structured JSON: make, model, year, class, era, condition, stats and a fence price / registration fee.
- **The card.** It follows the in-game layout: a navy header with the make, `'YY MODEL` and a faint grey badge, then ACCESS / SECURITY / TRACKER / SELL VALUE / COST TO REGISTER. Swipe or tap **R3** for two more pages: performance (speed, acceleration, handling, strength, rating) and profile (type, era, seats, storage, body condition, specialist).
  - ACCESS, SECURITY and TRACKER describe one particular parked car, which a photo can't show. They are rolled for each scan, weighted by the car's class and age.
  - Badges come from the open [car-logos-dataset](https://github.com/filippofilip95/car-logos-dataset).
- **Garage.** Every scan is saved on the phone with a thumbnail. Tap the car counter to browse your scans.
- **Settings.**
  - Your Anthropic API key, which is stored in the iOS Keychain and never bundled in the app.
  - The model: Claude Opus 5.5 (default), Sonnet 5.5 or Haiku 5.5.
  - A "GTA brand names" toggle (Toyota → Karin, Ford → Vapid, …).

## API key

Each scan is one Claude API call billed to your Anthropic account. Create a key at console.anthropic.com → API Keys, then paste it in the app's Settings (the key/gear button at the top right).

## Building

GitHub Actions builds an unsigned `WAiNK.ipa` on every push to `main` (XcodeGen + `xcodebuild`, iOS 17+). It publishes the IPA as the `latest` release. Sideload it with AltStore, SideStore or Sideloadly.
