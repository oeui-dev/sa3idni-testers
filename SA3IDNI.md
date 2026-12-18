# sa3idni on the mobile tester harness

This repo is the public testers repo for the **sa3idni** Android app, made from
[pierridotite/mobile-agent-testers](https://github.com/pierridotite/mobile-agent-testers).
The app source is private: **oeui-dev/sa3idni**. Nothing about the app's contents is
public here; only this setup, the personas and the workflow runs.

## State as of 18 December 2026

Done:

- RSA key pair for encrypting results, created by `./setup.sh`; the private half is
  `~/.mobile-agent-testers/oeui-dev_sa3idni-testers.pem` and never goes in a repo.
  `scripts/collect.sh` needs it to decrypt a run's reports.
- `results_public.pem` committed here (commit 30eb7c0): the runners encrypt with it.
- Secrets: `ARTIFACT_PASSPHRASE`, and `SOURCE_REPO_TOKEN` (lets the workflow clone the
  private app repo).
- `personas.json` holds our four Android personas plus the template's.

Missing, and it is the only thing missing:

- the `LLM_API_KEY` secret (an OpenRouter key). Until it exists the agent step stops
  with `llm_base_url is set, but the LLM_API_KEY secret is empty`.


## Why the first run failed (18 December 2026, run 50347736963)

The build job failed, and the cause is the archived source, not the harness: the archive
leaves out the Thmanyah font files (`tools/archive-source.sh` has
`--exclude='thmanyah*.otf'`), while `app/src/main/java/ma/sa3idni20/ui/Theme.kt`
references 15 `R.font.thmanyah*` resources. `res/font/` in the archive holds only the
three Noto Sans Arabic TTFs. So the source as archived cannot compile anywhere.

The decrypted build log ends with:

```
> Task :app:compileDebugKotlin FAILED
e: .../ui/Theme.kt:32:36 Unresolved reference: thmanyahsans_light
e: .../ui/Theme.kt:40:36 Unresolved reference: thmanyahserifdisplay_light
   (13 more of the same)
BUILD FAILED in 1m 52s
```

Gradle 8.7 itself was fine (28 tasks, then Kotlin compilation), so the wrapper
workaround below is correct and does not need changing. No agent ran, so that run
produced no findings and spent nothing on the model.

Fix: the app repo gets a second archive that includes the Thmanyah `.otf` files. Do not
patch `ui/Theme.kt` to dodge this: the point of the run is his real typeface at 200%.

## The one command

```bash
gh secret set LLM_API_KEY            # paste the OpenRouter key, once

gh workflow run agent-testers.yml \
  -f source_repo=oeui-dev/sa3idni \
  -f app_id=ma.sa3idni \
  -f framework=native \
  -f app_dir=. \
  -f android_personas=grace \
  -f ios_personas=none \
  -f llm_base_url=https://openrouter.ai/api \
  -f model=google/gemma-4-31b-it:free \
  -f android_build='curl -sSLo /tmp/g.zip https://services.gradle.org/distributions/gradle-8.7-bin.zip && unzip -q /tmp/g.zip -d /tmp && /tmp/gradle-8.7/bin/gradle :app:assembleDebug' \
  -f apk_path=app/build/outputs/apk/debug/app-debug.apk
```

Then follow it and collect the reports:

```bash
gh run list --workflow agent-testers.yml -L 1        # take the run id
gh run watch <run-id>
bash scripts/collect.sh <run-id>                     # decrypts reports -> runs/<run-id>/
python3 scripts/dashboard.py runs/<run-id>           # the screen map
```

## Why the build flags

The app source has **no Gradle wrapper on purpose** (`BUILD.md`: "use any 8.7
install"), and the template's native path runs `./gradlew` (falling back to
`./android`, which does not exist here). So a plain dispatch fails at the build step
with `Android build failed (native)`. The `android_build` + `apk_path` inputs above
install Gradle 8.7 and build the debug APK, which needs no signing key: his keystore
stays untouched and the release variant is not used.

`app_dir=.` because the archive's contents are the repo root (settings.gradle.kts sits
there, modules `:app` and `:probe`).

## Personas

Android, ours: `grace` (Pixel 7, 200% font, increase contrast), `layla` (Pixel 6,
Arabic RTL, ar-EG), `walid` (small Nexus 5, dark, Darija in Latin script), `omar`
(Pixel 7, 200% font, flaky-then-slow network), `owner` (MIUI-ish mid-range; the device
profile `xiaomi_mid` is not an AVD device, so the run falls back to `pixel_6` and says
so in its summary).

Template Android personas also available: `anna`, `malik`, `kenji`, `lucia`, `ravi`,
`olga`, `felipe`, `mehmet`.

`salma` in `personas.json` is iOS; it belongs in `ios_personas` only, and iOS is not
run for this app.

Suggested order: `grace` first (large text is the never-rendered case), then `layla`
(RTL), then `kenji` or `omar` (network).

## Cost and limits

- Runners: GitHub-hosted, free minutes because this repo is public. The Android jobs
  use `ubuntu-latest`; only the iOS jobs use macOS at 10x minutes, and we skip them.
- Model: OpenRouter's free tier is 50 requests a day (20 a minute) and one tester
  makes about 30 turns, so **one phone per run per day** on a free key. Four phones
  need either credits or four days.
- Findings are only as good as the model reading the screenshots. A free model can
  return a thin report; open the screenshots before filing anything.
- Reports are encrypted in the public repo's artifacts; decrypt with the private key
  above. Without that key file, a run's reports cannot be read.
