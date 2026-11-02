# AlarmKit Lab

Apple documents very little about how AlarmKit behaves, so the delivery code is built on measurements. The Lab is a debug-only screen for taking them: in a Debug build, open Settings, then AlarmKit Lab. Every run is logged with millisecond timestamps to `Documents/alarm-lab.log`, which you can share from the Lab or open in Files.

Alarms only work on a real iPhone. The iOS 27.2 Simulator refuses AlarmKit outright (see below).

## Measured so far

These come from the iPhone 18 Pro Simulator on iOS 27.2, on 2026-10-31.

| Finding | Evidence | What it means for the code |
|---|---|---|
| The Simulator denies AlarmKit with no prompt. | `requestAuthorization()` returned `.denied`. `mobiletimerd` logged the denial, and `simctl privacy` has no AlarmKit service. | Anything that schedules an alarm needs a device. Everything else, including notifications, can be tested in the Simulator. |
| A denied `schedule` throws a generic error. | `Error Domain=com.apple.AlarmKit.Alarm Code=1`, not an `AlarmError` case. | Check `authorizationState` first rather than matching the error, and treat any schedule failure as "fall back to a notification". |
| ActivityKit caps attributes at about 4,096 bytes of JSON. | A title sweep passed at 4,031 bytes and failed with `attributesTooLarge` at 4,231. | See below. |
| Alarm presentations are much bigger than they look. | Each `LocalizedStringResource` encodes to about 850 bytes (sandbox token, bundle URL, locale, and the text twice). Each `AlarmButton` is about 1,500 bytes. | Keep presentations to what an alarm can use. |

Sizes from the Simulator, where bundle paths are longer than on a device:

| Presentation | Bytes | ActivityKit |
|---|---|---|
| Alert only | 1,463 | Accepted |
| Alert + Snooze | 2,939 | Accepted |
| Alert + Snooze + countdown | 3,780 | Accepted |
| Alert + countdown with Pause | 3,738 | Accepted |
| Alert + countdown with Pause + paused with Resume | 6,012 | Refused |
| Snooze + countdown with Pause + paused with Resume | 7,488 | Refused |
| Alert + Snooze + countdown, 84-character title | 4,158 | Refused |

**Still open:** those requests went through ActivityKit directly. `AlarmManager.schedule` may not apply the same limit, because Apple's own sample passes all of these buttons to it. The Long title and Pause and resume experiments settle this.

Until then the code plays safe. Reminder alarms have their titles shortened to fit under 4,000 bytes. Countdown timers need Pause and Resume, which can't fit whatever the title, so they're sent as they are. If iOS refuses one, that timer falls back to a notification, and Settings > Schedule counts refused alarms. If that's what happens, the pause controls need to move out of the presentation and into the widget.

The Lab's Live Activity look experiment also showed that `Text(timerInterval:)` takes all the width it's offered, which wrapped the Stop button onto two lines until the clock got a maximum width.

## To measure on an iPhone

Run these from the Lab. Timings land in the log by themselves. What you see or hear can go in the note field beside the log.

| Experiment | Question | Decides |
|---|---|---|
| Ignored alarm | How long does an unanswered alarm ring, and what does iOS do afterwards? | Minimum Nag-Me spacing for alarms |
| Custom sound, 28 s | Does it play once or loop? What happens when it ends? | Whether the alarm-length sound files do their job |
| Custom sound, 4 s | Same, for a short sound | Whether short sounds can be used for alarms at all |
| Countdown to a set time | Does a pre-alert countdown start before a fixed date? | Per-step countdowns in timer queues |
| Snooze button | Does `.countdown` count down and ring again? | The Snooze button on alarms |
| Buttons after force-quit | Does iOS launch the app to run a button's intent? | Whether Done can be trusted when the app isn't running |
| Stop while ringing | Does `stop(id:)` end the sound at once? | Done from elsewhere in the app |
| Cancel while ringing | Does `cancel(id:)` end the sound at once? | Removing an alarm that's ringing |
| Weekly repeat | Does a repeating alarm stay scheduled after it rings? | Repeating alarms |
| Pause and resume | Do the Live Activity buttons work, and does the ring move? | Timer controls, and the attributes limit above |
| Survives a restart | Does an alarm ring if the phone restarted and hasn't been unlocked? | What the app can promise |
| 9-hour timer | Does the countdown outlive Live Activities' 8-hour limit? | Long timers |
| Alarm limit | How many alarms will iOS accept, and how long does setting them take? | `PlannerBudget.alarms` |
| Long title | Does `schedule` enforce the 4 KB limit? | Title truncation |
