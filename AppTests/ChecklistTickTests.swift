import Foundation
import Testing
@testable import Nudge

struct ChecklistTickTests {
    let id = UUID()

    @Test func aTickFindsItsItemAfterOneIsAddedAbove() {
        let tick = ChecklistTick(reminderID: id, itemIndex: 0, isChecked: true, itemText: "Milk")
        let notes = "- [ ] Bread\n- [ ] Milk\n- [ ] Eggs"
        #expect(tick.applied(to: notes) == "- [ ] Bread\n- [x] Milk\n- [ ] Eggs")
    }

    @Test func aTickForAnItemThatsGoneChangesNothing() {
        let tick = ChecklistTick(reminderID: id, itemIndex: 0, isChecked: true, itemText: "Milk")
        let notes = "- [ ] Bread\n- [ ] Eggs"
        #expect(tick.applied(to: notes) == notes)
    }

    @Test func thePositionPicksBetweenItemsThatReadTheSame() {
        let tick = ChecklistTick(reminderID: id, itemIndex: 2, isChecked: true, itemText: "Milk")
        let notes = "- [ ] Milk\n- [ ] Eggs\n- [ ] Milk"
        #expect(tick.applied(to: notes) == "- [ ] Milk\n- [ ] Eggs\n- [x] Milk")
    }

    /// Ticks written before the words were kept only know where the item was.
    @Test func anOlderTickFallsBackToItsPosition() throws {
        let old = Data(#"{"reminderID":"\#(id.uuidString)","itemIndex":1,"isChecked":true}"#.utf8)
        let tick = try JSONDecoder().decode(ChecklistTick.self, from: old)
        #expect(tick.itemText == nil)
        #expect(tick.applied(to: "- [ ] Milk\n- [ ] Eggs") == "- [ ] Milk\n- [x] Eggs")
        #expect(tick.index(in: "- [ ] Milk") == nil)
    }
}
