# Motion contract (#382)

Use `CampusMotion` in foundations/tokens.dart. Feedback: 120 ms; local content:
180 ms; modal entry: 260 ms; modal exit: 180 ms; theme: 200 ms. Selection uses
easeOutCubic; animations 3.0.0 supplies the maintained fade-through curve.
Native route transitions retain platform duration/curve and interactive Back;
never replace every go_router page with a custom fade/scale route.

`CampusContentSwitch(stateKey, child)` changes local content, with outgoing
content excluded from taps and semantics. Use only when the semantic state
changes; keep forms with ongoing edits mounted rather than replacing them.
`CampusSelectionFeedback` animates surface/border selection without movement.
`showCampusSheet`/`showCampusDialog` retain native scrim/focus/Back/keyboard and
use the central policy. Standard button ripples remain native.

Both MediaQuery.disableAnimations (Android) and MediaQuery.reduceMotion (iOS)
render final custom content immediately, suppress modal/theme durations and
replace the busy action spinner with a static hourglass. The catalog overrides
both flags for custom previews; actual platform flags also govern framework
AnimationController behavior. No decorative repeating animation is added.

`CampusMotionVisibility` uses TickerMode plus AppLifecycleListener. Place it
around retained inactive branches and the app content; parent TickerMode is
respected by Flutter. The listener is disposed. PageTransitionSwitcher owns
and disposes its controllers; implicit feedback has no manually owned ticker.
Rapid replacement/disposal and actual lifecycle transitions are tested.

Application state is applied as soon as the controller emits it. Never await
an animation to submit a command, complete an API future, display an error or
claim success. Animation completion is not a business event. Gesture Back,
keyboard dismissal, route pop and async mounted checks retain native behavior.

Catalog: Motion / Content feedback and modals. Compare normal/reduced motion
using the same controls, including content, selection, sheet and dialog.
The catalog's palette/theme selectors and Controls / Actions preview the
theme transition and busy indicator using the same reduced-motion toggle.
Tests: `flutter test test/core/design_system/motion_test.dart` and the design
system/l10n/app suites. Widget tests prove final state and lifecycle, not FPS.

## Reproducible profile

`benchmark/motion_profile.dart` runs 16 local-content changes, 16 sheet
open/close cycles and 16 dialog cycles in each mode, after a 2-second warmup.
It uses the actual shared primitives and bundles no backend/auth/durable data.
FrameTiming reports build/raster p95 and counts above a 60 Hz (16.67 ms)
reference budget. No performance pass/fail threshold is inferred on emulators.

```sh
cd app
campus-heavy flutter build apk --profile --target-platform android-x64 \
  -t benchmark/motion_profile.dart
adb -s emulator-5580 install -r build/app/outputs/flutter-apk/app-profile.apk
adb -s emulator-5580 shell am start -n \
  io.github.romanandr.campus/.MainActivity
adb -s emulator-5580 logcat -v raw -s flutter:I
# Save the single MOTION_PROFILE_JSON line after the finite run.
```

This is a synthetic primitive check, not the application profile required by
#437: it does not switch shell tabs or open a listing. Its fixed 60 Hz counts
and phase assignment by callback delivery time are not device acceptance data.
Use the real application procedure below. Source guidance:
[Flutter performance profiling](https://docs.flutter.dev/perf/ui-performance),
[disableAnimations](https://api.flutter.dev/flutter/widgets/MediaQueryData/disableAnimations.html).

### Physical Android application profile (#437)

Run these blocks in Bash from the worktree root. Do not use an emulator,
debug/release APK, the catalog, or the synthetic entry point as substitutes.
If `win-adb devices -l` has no authorized device, stop: no numbers or acceptance
claim are possible. RMX5101 / Android 16 is the expected target, not an
observation until the following commands succeed.

#### Build identity and device conditions

```sh
win-adb devices -l
SERIAL='<serial from the device row>'
win-adb -s "$SERIAL" get-state
test -z "$(git status --porcelain)" || exit 1
ROOT="$PWD"
OUT="$ROOT/app/build/motion-profile/$(git rev-parse --short HEAD)"
mkdir -p "$OUT"
git rev-parse HEAD > "$OUT/commit.txt"
flutter --version > "$OUT/flutter-version.txt"
win-adb -s "$SERIAL" shell getprop ro.product.model
win-adb -s "$SERIAL" shell getprop ro.build.version.release
win-adb -s "$SERIAL" shell getprop ro.build.fingerprint > "$OUT/fingerprint.txt"
win-adb -s "$SERIAL" shell wm size > "$OUT/size.txt"
win-adb -s "$SERIAL" shell wm density > "$OUT/density.txt"
win-adb -s "$SERIAL" shell dumpsys display > "$OUT/display-before.txt"
win-adb -s "$SERIAL" shell dumpsys battery > "$OUT/battery-before.txt"
win-adb -s "$SERIAL" shell dumpsys thermalservice > "$OUT/thermal-before.txt"
for key in window_animation_scale transition_animation_scale animator_duration_scale; do
  win-adb -s "$SERIAL" shell settings get global "$key" |
    tr -d '\r' > "$OUT/$key.before"
done
campus-heavy bash -c 'cd app && flutter pub get --enforce-lockfile &&
  flutter build apk --profile --target-platform android-arm64 -t lib/main.dart \
    --dart-define=CAMPUS_API_URL=https://campus.romanandr.ru \
    --dart-define=CAMPUS_REALTIME_URL=wss://campus.romanandr.ru/connection/websocket'
sha256sum app/build/app/outputs/flutter-apk/app-profile.apk > "$OUT/apk.sha256"
win-adb -s "$SERIAL" install -r \
  "$(wslpath -w "$ROOT/app/build/app/outputs/flutter-apk/app-profile.apk")"
```

The endpoints above are the test stand from `infra/staging.md`; record its
availability/version and any different build defines. Use a test account with
a completed profile, a stable listing with a photo, and current consent
documents. Never clear app data or uninstall to bypass a signature mismatch.
Log in before recording; do not include account details, tokens or private
content in public artifacts.

Keep portrait orientation, brightness, theme/palette, locale, text scale,
network and USB charging conditions unchanged. Disable battery saver; record
battery level, temperature and thermal status. Select a fixed refresh mode in
the phone's display settings if supported. Read the **active** mode/rate from
`dumpsys display`, cross-check DevTools' display refresh rate and capture the
dump before/after each recording. Supported modes or the advertised 144 Hz are
not measurements. If the active rate changes, split/repeat the recording.
The frame budget is `1000 / actual Hz` ms, not always 16.67 ms.

#### Normal and reduced motion; attach DevTools

For normal motion, set `SCALE=1`; repeat the same APK and scenarios with
`SCALE=0` for reduced motion. Android's `transition_animation_scale=0` sets
Flutter's `disableAnimations` flag; the catalog toggle alone does not test
this application path. Restart and reconnect after changing the setting.

```sh
SCALE=1  # Repeat this block with SCALE=0 for reduced motion.
for key in window_animation_scale transition_animation_scale animator_duration_scale; do
  win-adb -s "$SERIAL" shell settings put global "$key" "$SCALE"
  win-adb -s "$SERIAL" shell settings get global "$key"
done
win-adb -s "$SERIAL" shell am force-stop io.github.romanandr.campus
win-adb -s "$SERIAL" shell am start -W -n \
  io.github.romanandr.campus/.MainActivity --ei vm-service-port 8181
win-adb -s "$SERIAL" forward tcp:8181 tcp:8181
PID=$(win-adb -s "$SERIAL" shell pidof io.github.romanandr.campus | tr -d '\r')
win-adb -s "$SERIAL" logcat --pid="$PID" -v raw -s flutter:I |
  tee "$OUT/vm-service.log"
# After the VM-service URI appears, Ctrl+C stops logcat, not the app.
dart devtools --no-launch-browser --host=127.0.0.1 --port=9100
```

Use the VM-service URI from this process's log line, including its
authentication path, and replace only its device port with the forwarded
`8181` port if needed. Open the DevTools address printed by the last command
in a **Windows browser** and connect to that VM-service URI. Windows-adb
forwards onto Windows loopback; do not assume that forward is reachable at
WSL's `127.0.0.1`. WSL's DevTools server is normally exposed to Windows by
WSL localhost forwarding. If either connection fails, resolve that boundary
before recording; do not disable VM authentication or bind the profiler to a
public interface.

In DevTools → Performance, leave enhanced tracing (widget builds, layouts,
paints) and CPU profiling off for baseline captures. Record renderer/Impeller
from startup logs; do not change it between modes. Let loading settle, warm
each scenario three times, then clear the timeline. Record the first cold
visit separately if investigating startup/image decoding; do not silently
mix it with warm measurements. Confirm reduced motion actually removes the
sheet/dialog transition and leaves a usable final state.

#### Transition captures

Start a fresh Performance recording for **one row and one mode**; perform ten
cycles with about a second between actions, stop, and Export/save the JSON
under `$OUT/<normal|reduced>-<case>.json`. Include both directions in each
cycle and state this in the report; do not mix unrelated cases or mode changes.

| Case | Repeatable application action |
| --- | --- |
| `shell` | Главная → Мои дела → Чаты → Профиль → Главная using bottom tabs; keep branch data/scroll unchanged. |
| `listing` | From the same feed position, tap the same listing card, wait for its photo/content, then Android Back. Record the fixture ID and cache state privately. |
| `sheet` | Tap shell `+` / Создать (`shell-create`), then Android Back without choosing an action. |
| `dialog` | Настройки → Согласия и документы → the same loaded document → Закрыть. Do not change any consent. |

Save `dumpsys display`, `dumpsys battery` and `dumpsys thermalservice` alongside
each JSON before/after its run, named by mode/case. No screen recording,
performance overlay or inspector during the baseline. Inspect the frame
chart for each direction; if a problem appears, capture that direction in
isolation with diagnostic tracing in a separate run.

Flutter profile builds already publish `Flutter.Frame` from the scheduler's
`addTimingsCallback`: `build`, `raster` and `elapsed` are FrameTiming durations
in microseconds. DevTools 2.61 exports these in `flutterFrames` (possibly
inside a wrapper). Derive the following stats for each export, using its
observed active refresh rate. Use one recording per file. The command
requires a positive rate and numbered frames with nonnegative durations.
Repeated copies of a frame must agree on the two measured durations.
Discard the output if jq exits with an error.

```sh
TRACE="$OUT/normal-shell.json"
HZ='<observed active Hz for this recording>'
jq -e --argjson hz "$HZ" '
  def p95: sort | .[((length * 0.95 | ceil) - 1)];
  def nonnegative: type == "number" and isfinite and . >= 0;
  if ($hz | nonnegative and . > 0) then .
  else error("Invalid refresh rate") end |
  [.. | objects | select(has("flutterFrames")) | .flutterFrames |
    if type == "array" then .[] else error("Invalid frame list") end |
    if type == "object" and (.number | nonnegative and . == floor)
       and (.build | nonnegative) and (.raster | nonnegative)
    then {number, build, raster} else error("Invalid FrameTiming") end] |
  group_by(.number) | map(
    if (unique | length) == 1 then .[0]
    else error("Conflicting FrameTiming values") end
  ) as $f |
  if ($f | length) == 0 then error("No FrameTiming frames") else
    {frames: ($f | length), hz: $hz, budget_ms: (1000 / $hz),
     build_p95_ms: ($f | map(.build / 1000) | p95),
     build_max_ms: ($f | map(.build / 1000) | max),
     raster_p95_ms: ($f | map(.raster / 1000) | p95),
     raster_max_ms: ($f | map(.raster / 1000) | max),
     over_budget_frames: ($f | map(select(
       .build > (1000000 / $hz) or .raster > (1000000 / $hz))) | length)}
  end' "$TRACE" > "${TRACE%.json}-stats.json"
```

Do not add build and raster times as a missed-frame test: the pipeline overlaps
them. The count above is the union, not UI plus raster counts. Retain the raw
export and inspect spikes, not just p95. FrameTiming is not a presentation-FPS
or input-latency measurement; network wait is not itself a slow frame.

Restore the original settings after both modes and stop the profile app:

```sh
for key in window_animation_scale transition_animation_scale animator_duration_scale; do
  IFS= read -r original < "$OUT/$key.before"
  if [ "$original" = null ]; then
    win-adb -s "$SERIAL" shell settings delete global "$key"
  else
    win-adb -s "$SERIAL" shell settings put global "$key" "$original"
  fi
done
win-adb -s "$SERIAL" shell am force-stop io.github.romanandr.campus
win-adb -s "$SERIAL" forward --remove tcp:8181
```

#### Issue report template (leave unmeasured values blank)

```text
Устройство/Android/build fingerprint: …
Активная частота по display dump / DevTools; бюджет кадра: …
Коммит приложения / Flutter, engine, Dart / SHA-256 APK: …
Profile lib/main.dart, arm64; renderer; defines; версия стенда: …
Условия: дата, тема, язык, text scale, яркость, ориентация, сеть,
USB/заряд, заряд батареи, температура/thermal status до/после: …
Обычный режим scales=1 / уменьшенный scales=0, эффект подтверждён: …
Разогрев: 3 цикла; запись: 10 циклов, оба направления; fixture/cache: …

Режим | Переход | Hz | Кадры | Build p95/max, ms | Raster p95/max, ms | >budget, n/N | Артефакт
normal | shell   | … | … | … | … | … | …
normal | listing | … | … | … | … | … | …
normal | sheet   | … | … | … | … | … | …
normal | dialog  | … | … | … | … | … | …
reduced | shell   | … | … | … | … | … | …
reduced | listing | … | … | … | … | … | …
reduced | sheet   | … | … | … | … | … | …
reduced | dialog  | … | … | … | … | … | …

Наблюдения/спайки, кадры и направление, повторы, ссылки на bug issues: …
Ограничения / что не измерено: …
```

Post the completed report on #437. File each reproducible jank finding as a
separate Russian-language bug issue under epic #373, with this commit/device,
mode, exact steps and the relevant frame/trace. Do not optimize within #437.
Keep it open/blocked until real-device data exists; preparation is not acceptance.
