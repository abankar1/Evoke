import SwiftUI
import TipKit

struct QuickAddTip: Tip {
    var title: Text { Text("Add a Reminder in Two Taps") }
    var message: Text? { Text("Type a title, then tap a time.") }
    var image: Image? { Image(systemName: "bolt.fill") }
}

struct SwipeToFinishTip: Tip {
    var title: Text { Text("Finish or Snooze") }
    var message: Text? { Text("Swipe right to mark a reminder done. Touch and hold it to snooze or move it.") }
    var image: Image? { Image(systemName: "hand.draw") }
}

struct SuperSizeTip: Tip {
    var title: Text { Text("Super Size") }
    var message: Text? { Text("Tap a running timer for digits you can read across the room.") }
    var image: Image? { Image(systemName: "arrow.up.left.and.arrow.down.right") }
}

struct AlarmStyleTip: Tip {
    var title: Text { Text("Can't Miss It?") }
    var message: Text? { Text("Choose Alarm to ring through Silent mode and Focus.") }
    var image: Image? { Image(systemName: "alarm") }
}
