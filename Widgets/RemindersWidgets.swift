import SwiftUI
import WidgetKit

@main
struct RemindersWidgets: WidgetBundle {
    var body: some Widget {
        UpNextWidget()
        AlarmLiveActivity()
        TimerLiveActivity()
    }
}
