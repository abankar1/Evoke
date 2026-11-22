import ReminderCore
import SwiftData
import SwiftUI

struct CategoriesView: View {
    @Environment(ReminderStore.self) private var store
    @Query(sort: \CategoryItem.sortOrder) private var items: [CategoryItem]
    @State private var editing: CategorySpec?
    @State private var isNew = false

    var body: some View {
        List {
            ForEach(items.map(\.spec)) { category in
                Button {
                    isNew = false
                    editing = category
                } label: {
                    Label {
                        Text(category.name)
                            .foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: category.symbolName)
                            .foregroundStyle(category.color)
                    }
                }
            }
            .onDelete { offsets in
                let categories = items.map(\.spec)
                for offset in offsets {
                    store.deleteCategory(id: categories[offset].id)
                }
            }
            .onMove { store.moveCategories(from: $0, to: $1) }
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    "No Categories", systemImage: "tag",
                    description: Text("Categories let you filter your reminders and timers."))
            }
        }
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Category", systemImage: "plus") {
                    isNew = true
                    editing = CategorySpec(
                        name: "", colorHex: CategoryStyle.defaultColor, symbolName: CategoryStyle.defaultSymbol,
                        sortOrder: (items.map(\.sortOrder).max() ?? -1) + 1)
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                EditButton()
            }
        }
        .sheet(item: $editing) { category in
            CategoryEditorView(category: category, isNew: isNew)
        }
    }
}

private struct CategoryEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ReminderStore.self) private var store

    @State var category: CategorySpec
    let isNew: Bool

    private let columns = [GridItem(.adaptive(minimum: 44), spacing: 12)]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $category.name)
                }
                Section("Color") {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(CategoryStyle.colors, id: \.self) { hex in
                            Button {
                                category.colorHex = hex
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 36, height: 36)
                                    .overlay {
                                        if category.colorHex == hex {
                                            Image(systemName: "checkmark")
                                                .font(.footnote.bold())
                                                .foregroundStyle(Theme.Palette.onColor)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(CategoryStyle.colorName(hex))
                            .accessibilityAddTraits(category.colorHex == hex ? .isSelected : [])
                        }
                    }
                }
                Section("Symbol") {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(CategoryStyle.symbols, id: \.self) { symbol in
                            Button {
                                category.symbolName = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .frame(width: 36, height: 36)
                                    .foregroundStyle(category.symbolName == symbol ? .white : category.color)
                                    .background(category.symbolName == symbol ? category.color : .clear, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(symbol.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "))
                            .accessibilityAddTraits(category.symbolName == symbol ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        category.name = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.save(category)
                        dismiss()
                    }
                    .disabled(category.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
