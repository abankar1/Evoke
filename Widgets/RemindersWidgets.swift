import SwiftUI
import WidgetKit

@main
struct RemindersWidgets: WidgetBundle {
    var body: some Widget {
        UpNextWidget()
        if #available(iOS 26.0, *) {
            AlarmLiveActivity()
        }
        TimerLiveActivity()
    }
}
