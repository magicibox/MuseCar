# MuseCar

A light, separate Muse client for CarPlay on iOS 17.0 (TrollStore).
Display name **MuseCar**, bundle ID `com.local.musecar`.

- **iPhone:** sign in to muse.ai once (Safari identity is set before any
  page loads), allow microphone + speech recognition, pick voice language.
- **CarPlay:** muse.ai full-screen with direct touch, a floating dock with
  only Back / Home / Keyboard / Voice (plus Stop while speaking), an
  Arabic/English keyboard inside the safe area, and push-to-talk voice:
  tap the mic, speak, tap again to send; the reply is read aloud.
  Long-press the mic to hear the last reply again.

This is a web wrapper around muse.ai, not the official Muse app. The
official app needs iOS 18 and its native CarPlay interface needs iOS 26.4.

## Create the GitHub repo (Wesam, manual steps)

1. On github.com create a new repository, e.g. `magicibox/musecar-ipa`
   (public, no README needed).
2. Upload all files from this folder to the repo root, keeping the
   `MuseCar/` folder structure. Do **not** upload `REPORT.md` if you do
   not want it public; it contains no secrets either way.
3. In the repo, choose **Add file → Create new file**, name it exactly:
   `.github/workflows/build-ipa.yml`
   and paste the contents of `build-ipa-workflow.yml.txt` into it.
   Commit. The build starts automatically.
4. When the build finishes, the IPA is in the repo **Releases → v1.0.0 →
   MuseCar.ipa**. Install it with TrollStore.
5. Open MuseCar on the iPhone, sign in, allow microphone + speech, then
   connect CarPlay and open MuseCar on the car screen.

If the build fails, `build.log` is published with the release so Muse can
read the real error without screenshots.

## Notes

- Entitlements in `MuseCar/CarPlay.entitlements` are the proven direct-touch
  set from Magicibox (SBStarkCapable etc.), with only the bundle identity
  changed to `com.local.musecar`. Do not add platform-application or
  no-container entitlements: they broke the data container/session in
  Magicibox before build 85.
- The app icon is Muse's face (`icon-1024.png`, all sizes generated in
  `MuseCar/Assets.xcassets`).
- Voice reply reading and message injection use DOM heuristics because
  muse.ai markup is not a public API. See `REPORT.md` for what is and is
  not proven yet.
