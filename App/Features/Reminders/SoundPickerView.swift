import ReminderCore
import SwiftUI

struct SoundPickerView: View {
    @Binding var selection: String
    @State private var preview = SoundPreview()
    @State private var search = ""

    var body: some View {
        List {
            if search.isEmpty {
                Section {
                    defaultRows
                }
            }
            ForEach(Sound.Group.allCases) { group in
                let sounds = matches(in: group)
                if !sounds.isEmpty {
                    Section(group.title) {
                        ForEach(sounds) { sound in
                            row(for: sound)
                        }
                    }
                }
            }
        }
        .navigationTitle("Sound")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search sounds")
        .onDisappear { preview.stop() }
    }

    private func matches(in group: Sound.Group) -> [Sound] {
        SoundCatalog.shared.sounds.filter {
            $0.group == group && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
    }

    @ViewBuilder private var defaultRows: some View {
        let catalog = SoundCatalog.shared
        let appDefault = catalog.sound(id: SoundID.appDefault)
        SelectionRow(
            catalog.name(id: SoundID.appDefault), isSelected: selection == SoundID.appDefault,
            isPlaying: preview.playingID == appDefault?.id
        ) {
            selection = SoundID.appDefault
            if let appDefault { preview.toggle(appDefault) }
        }
        SelectionRow(catalog.name(id: SoundID.system), isSelected: selection == SoundID.system) {
            preview.stop()
            selection = SoundID.system
        }
    }

    private func row(for sound: Sound) -> some View {
        SelectionRow(sound.name, isSelected: selection == sound.id, isPlaying: preview.playingID == sound.id) {
            selection = sound.id
            preview.toggle(sound)
        }
    }
}
