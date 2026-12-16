# WAiNK for iPhone

A native SwiftUI car scanner modelled on the WAiNK phone app from GTA VI. You point the camera at a car and hold, and the app shows the car's card.

## How it works

- **Viewfinder.** The live back camera shows the scan reticle: four rounded corner brackets. Every 0.35 s, Vision's image classifier checks the middle of the frame for a vehicle. When it finds one, the brackets go solid and the six-petal WAiNK flower appears.
- **Hold to WAiNK it.** Hold anywhere on the screen.
  - The petals close in over 0.8 s, hold for a moment, then burst outward and fade.
  - Meanwhile the car lights up in the app-icon rainbow: a rotating tint, a light sweep and a glowing outline, spreading out from the reticle.
  - The car is cut out by Vision's foreground instance mask (iOS 17).
  - Timings and petal geometry were measured frame by frame from gameplay footage.
- **Identification (free, on-device).** The frozen frame runs through a neural network on the iPhone itself: an EfficientNet-B4 trained on VMMRdb, covering 8,949 make/model/year classes from 1913 to 2020 (model by Jordo23 on Hugging Face, MIT licence). The build converts it to Core ML. Two crops around the reticle are averaged, every year of a model is summed to pick the make and model, and the likeliest year is shown. The rest of the card (class, era, stats, fence price, registration fee, specialist) comes from offline brand, body and age tables. Optionally, Settings can switch to the Claude API (more accurate, any year, but needs a paid API key).
- **The card.** It follows the in-game layout: a navy header with the make, `'YY MODEL` and a faint grey badge, then ACCESS / SECURITY / TRACKER / SELL VALUE / COST TO REGISTER. Swipe the card or tap the dots for two more pages: performance (speed, acceleration, handling, strength, rating) and profile (type, era, seats, storage, body condition, specialist).
  - ACCESS, SECURITY and TRACKER describe one particular parked car, which a photo can't show. They are rolled for each scan, weighted by the car's class and age.
  - Badges come from the open [car-logos-dataset](https://github.com/filippofilip95/car-logos-dataset).
- **Garage.** Every scan is saved on the phone with a thumbnail. Tap the car counter to browse your scans.
- **Settings.**
  - Recognition: On-device (free, default) or Claude API (paid key, stored in the iOS Keychain).
  - A "GTA brand names" toggle (Toyota → Karin, Ford → Vapid, …).

## Cost

Free. Recognition runs offline on the phone. The optional Claude mode needs your own paid Anthropic API key (Claude Pro does not include API use).

## Building

GitHub Actions builds an unsigned `WAiNK.ipa` on every push to `main` (XcodeGen + `xcodebuild`, iOS 17+). It publishes the IPA as the `latest` release. Sideload it with AltStore, SideStore or Sideloadly.
