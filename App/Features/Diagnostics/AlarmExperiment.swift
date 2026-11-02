#if DEBUG
/// One thing about AlarmKit that Apple doesn't document and only a real iPhone can show.
enum AlarmExperiment: String, CaseIterable, Identifiable {
    case ignoredRing
    case alarmSound
    case shortSound
    case countdownToTime
    case snooze
    case buttonsAfterForceQuit
    case stopWhileRinging
    case cancelWhileRinging
    case weeklyRepeat
    case pauseResume
    case survivesRestart
    case longTimer
    case limit
    case longTitle
    case liveActivity

    /// Classic Bell, in both of the lengths the sound library comes in.
    static let alarmSoundFile = "bell-classic-alarm.caf"
    static let shortSoundFile = "bell-classic.caf"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ignoredRing: "Ignored alarm"
        case .alarmSound: "Custom sound, 28 s"
        case .shortSound: "Custom sound, 4 s"
        case .countdownToTime: "Countdown to a set time"
        case .snooze: "Snooze button"
        case .buttonsAfterForceQuit: "Buttons after force-quit"
        case .stopWhileRinging: "Stop while ringing"
        case .cancelWhileRinging: "Cancel while ringing"
        case .weeklyRepeat: "Weekly repeat"
        case .pauseResume: "Pause and resume"
        case .survivesRestart: "Survives a restart"
        case .longTimer: "9-hour timer"
        case .limit: "Alarm limit"
        case .longTitle: "Long title"
        case .liveActivity: "Live Activity look"
        }
    }

    var instructions: String {
        switch self {
        case .ignoredRing:
            "Rings in 10 s with the default sound. Keep this screen open and don't touch the phone. The log times how long it rings."
        case .alarmSound:
            "Rings in 10 s with a 28 s sound. Keep this screen open. Does it play once or loop, and what happens when the sound ends?"
        case .shortSound:
            "Rings in 10 s with a 4 s sound. Keep this screen open. Does it play once or loop, and what happens when the sound ends?"
        case .countdownToTime:
            "Rings in 60 s, with a countdown over the last 30 s. Lock the phone. Does the countdown appear on the Lock Screen 30 s in?"
        case .snooze:
            "Rings in 10 s. Tap Snooze. It should count down from 30 s on the Lock Screen and then ring again."
        case .buttonsAfterForceQuit:
            "Rings in 45 s. Swipe the app away and lock the phone. Tap Done when it rings, then reopen the Lab: did the button run? Repeat with Stop."
        case .stopWhileRinging:
            "Rings in 5 s, and the app stops it 4 s after that. Does the sound end straight away?"
        case .cancelWhileRinging:
            "Rings in 5 s, and the app cancels it 4 s after that. Does the sound end straight away?"
        case .weeklyRepeat:
            "Rings at the next full minute and repeats weekly. Stop it, and the log should show it scheduled again. Cancel it from the list below afterwards."
        case .pauseResume:
            "A 60 s timer. Pause and resume it from the Lock Screen and from the list below. It should ring late by the time spent paused."
        case .survivesRestart:
            "Rings in 5 minutes. Restart the phone straight away and don't unlock it. Does it ring anyway?"
        case .longTimer:
            "Start it at bedtime. After 8 hours, is the countdown still on the Lock Screen? Does it ring at 9 hours?"
        case .limit:
            "Sets silent alarms a month away until iOS refuses or 300 are set, then removes them. Takes a few seconds."
        case .longTitle:
            "A 345-character title with a countdown and Snooze, well over ActivityKit's 4 KB limit. Lock the phone. Does it show the countdown 10 s in and ring at 30 s?"
        case .liveActivity:
            "Draws the countdown on the Lock Screen and Dynamic Island, paused after 10 s and gone after 20 s. No alarm is set, so its buttons do nothing. Also works in the Simulator."
        }
    }
}
#endif
