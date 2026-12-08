<p align="center">
  <img src="docs/banner.png" alt="One Thing: a voxel robot climbs grassy steps beside a block village with huts, a market, a gate tower, a clock tower, a rocket and a goat on a roof" width="100%">
</p>

<h1 align="center">One Thing</h1>

<p align="center"><em>Put the phone down. A village goes up.</em></p>

<p align="center">
  <img src="https://img.shields.io/badge/Android-7.0%2B%20(arm64)-3DDC84?style=flat-square" alt="Android 7.0 or newer, arm64">
  <img src="https://img.shields.io/badge/built%20with-Flutter-1F5FD0?style=flat-square" alt="Built with Flutter">
  <img src="https://img.shields.io/badge/internet%20permission-none-187A42?style=flat-square" alt="No internet permission">
  <img src="https://img.shields.io/badge/license-MIT-FFD60A?style=flat-square" alt="MIT license">
</p>

Most to-do apps show you everything you have not done. One Thing shows **one task and one button**. While you work, one-eyed robots build a civilisation, from a campfire to a city with a launch pad. They build fastest when your phone is face down.

It is designed with ADHD brains in mind: starting is hard, long lists are a wall, and guilt makes people quit. [RESEARCH.md](RESEARCH.md) lists the studies behind it and how strong they are.

<p align="center">
  <img src="docs/home.png" alt="Home: a small island, one task and a Go button" width="24%">
  <img src="docs/steps.png" alt="Steps: the robot stands on step 3 of 5" width="24%">
  <img src="docs/reward.png" alt="Reward: a chest opens and a goat jumps out" width="24%">
  <img src="docs/choices.png" alt="Choices: three things to build next" width="24%">
</p>

## What it does

- **One task, one button.** Home shows a suggestion. Tap **Something else** to switch to anything, at any hour.
- **Where do I start?** Tap a task and a robot climbs a staircase of small steps. Each step says what to do and where to begin. **I'm stuck** helps you make it smaller.
- **Away time pays.** The robots build only when you work. A counted minute with the phone away builds twice as much as one with the app open. Switching to another app normally earns none. If you unlock straight into another app, that time may still count as away.
- **Focus mode.** Rounds and breaks, with a treasure chest after each full round. It can shut Instagram and Snapchat and silence notifications until you are done. Calls and alarms still ring.
- **A village that is yours.** Pick what to build, spend stars on upgrades and tools, move things around. 7 ages, 28 buildings, 24 treasures. The first treasure is a goat.
- **Trouble, gently.** Idle for hours on a work day and goats eat the scaffolding. Building pauses until you do ten minutes. Nothing is ever destroyed.
- **Widgets.** Your town with a Go button, a mic to say a task, and robots who notice when you vanish.
- **Also inside:** a 12-week home training plan, one learning topic at a time, and a list of everything you finished.

<p align="center">
  <img src="docs/picker.png" alt="Picker: What are you on now?" width="24%">
  <img src="docs/focus.png" alt="Focus mode: a closed chest waits for a full round" width="24%">
  <img src="docs/city.png" alt="A later age of the village" width="24%">
</p>

## Install

1. Download `OneThing.apk` from the [latest release](../../releases/latest) on your phone.
2. Open it and allow your browser or file app to install apps when Android asks.
3. Open One Thing and allow notifications.

The app starts with a few example tasks. Change or remove them under **Menu > Tasks** and **Menu > Learn**.

**On Samsung phones**, set Settings > Apps > One Thing > Battery to **Unrestricted**, or reminders may not arrive. Auto Blocker may also stop the installation; it is under Settings > Security and privacy.

### Optional: let Focus mode block apps and notifications

Both are off until you switch them on. Focus mode works without them.

| What | Where | Good to know |
|---|---|---|
| Shut Instagram and Snapchat | Menu > Setup > Block Instagram and Snapchat | Uses an accessibility service. If the switch is greyed out, open Settings > Apps > One Thing > ⋮ > **Allow restricted settings**. Some banking apps refuse to run while any accessibility service is on. Websites are not blocked. |
| Silence notifications | Timer icon > Set up | Uses Do Not Disturb. The app cannot read your notifications. |

## First five minutes

1. Pick your first building.
2. Tap the task on the card and do only step 1.
3. Tap **Go**, switch the screen off and put the phone face down.
4. Come back and see what they built.
5. Add the widgets: **Menu > Widgets**.

## Privacy

- **No internet permission.** The app cannot make direct network connections. It can still open other apps and use Android services. No account, no analytics, no ads.
- **Tasks and the village are stored on the phone, with a voice-input exception:** your phone's speech provider is a separate app with its own network access and may send speech off the phone. The offline preference is only a hint. Backups are off, so uninstalling the app or losing the phone loses your village.
- **The app blocker** is told when a window opens in Instagram or Snapchat. It ignores the window's text, cannot read the rest of the screen, and is not told about other apps. The current implementation subscribes only to those two packages; Android lets future service code change its subscription.
- **Reminder privacy:** task-bearing notifications explicitly use private visibility, subject to Android's lock-screen settings. **Menu > Setup > Hide task names in reminders** replaces task names and first steps with general text, including in the town widget. It is off by default.
- The build rejects unexpected permissions, exported components, changes to the blocker's complete XML attribute list, and the listed screen-reading APIs in Android source. These checks cover the current implementation, not every possible future privacy change.

## Build it yourself

You need Docker. The image holds Flutter and the Android SDK, about 7 GB. The first build also downloads about 1 GB of Android build tools.

```sh
docker build -t one-thing-builder .
docker run --rm -v "$PWD:/w" -v one-thing-gradle:/root/.gradle -v one-thing-android:/root/.android one-thing-builder
adb install -r OneThing.apk
```

This enforces `locked/pubspec.yaml` and `locked/pubspec.lock`, runs the analyzer (including infos), Flutter tests, Python checks and APK privacy checks, then writes `OneThing.apk`. The image includes Python; art-only Python checks skip if Pillow or NumPy is missing. After the APK build it also compiles and runs the Kotlin mood and deadline checks when Gradle's compiler jars are available; otherwise it prints that they were skipped. Any check failure stops the build. The `one-thing-android` volume keeps the local development signing key. Keep it for installable updates to your own builds; your build cannot update the published app.

**Public builds are the default.** For your own tasks, copy `app_src/seed.dart`, `steps.dart` or `training.dart` to the git-ignored `personal/` folder and edit them. Opt in explicitly inside the container:

```sh
docker run --rm -e PERSONAL=1 -v "$PWD:/w" -v one-thing-gradle:/root/.gradle -v one-thing-android:/root/.android one-thing-builder
```

This prints **PERSONAL BUILD: do not share** and writes `OneThing-personal.apk`. A public rebuild replaces all Dart sources so personal leftovers cannot carry over.

For a public release, commit the reviewed sources and lockfiles, then run:

```sh
KEY_DIR=/absolute/path/outside/this/repository sh release.sh
```

That folder must contain `release.jks` and `pass.txt` (its password). Keep them outside the repository. `release.sh` builds a clean clone of committed `HEAD`, with no `personal/` folder or signing-key mount. A second container signs the checked APK with networking disabled and the key folder mounted read-only, verifies its signature, prints its SHA-256, and copies it to `OneThing.apk`. Uncommitted edits are excluded. On a slow connection, `SDK_MOUNTS` can add read-only Docker mounts with build tools you already downloaded.

| Folder | What is in it |
|---|---|
| `app_src/` | The app, in Dart |
| `android_src/` | Widgets, app blocker, quiet mode, voice capture, in Kotlin |
| `app_test/` | Flutter and Python checks; Kotlin checks when compiler jars are cached |
| `locked/` | Exact dependency manifest and lockfile |
| `assets/` | Cleaned sprites |
| `art/` | The prompts behind the pictures |
| `docs/` | Pictures, and [DESIGN.md](docs/DESIGN.md) with every rule in detail |

## Honest limits

- This app was completely vibe-coded: I described what I wanted, and AI wrote the code and drew the pictures. I made it for my own use.
- A personal project, tested on one Samsung phone.
- Screen state is sampled when One Thing stops. If you unlock straight into another app, that time may still count as away; switching away before locking may miss away time.
- A reboot ends Focus mode's app block and quiet mode. Moving the wall clock does not extend their deadlines. On older Android releases, cleanup restores a DND setting only if it still equals what One Thing set.
- Loading damaged state keeps the last three broken texts and tries the daily good snapshot, then a fresh village. An earlier snapshot can lose recent edits; recovery shows one friendly message.
- No study has tested this app. The research guided it; it does not prove it.
- It is not medical advice or treatment. **Do not rely on it for medication**: reminders can be late, and their style changes on purpose.
- English only.

## Credits

Planned, reviewed and tested with Claude. Much of the code and all of the pictures were made with OpenAI Codex. Inspired by Forest, Pharaoh, Polytopia and Townscaper.

[MIT license](LICENSE)
