import SwiftUI

struct RingPage: View {
    @State private var selection: RingSelection? = RingSelection(item: 0)
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let items = model.editedRing
        let geometry = RingGeometry(layout: model.config.layout, items: items)
        HStack(spacing: 0) {
            GeometryReader { space in
                let scale = min(1, space.size.width / geometry.size, space.size.height / geometry.size)
                RingView(items: items, geometry: geometry, selection: selection) { selection = $0 }
                    .scaleEffect(scale)
                    .frame(width: space.size.width, height: space.size.height)
            }
            .background(.quaternary.opacity(0.3))
            Form {
                if model.editedApp != nil { ownRingSection }
                if let selection, items.indices.contains(selection.item) { itemSections(selection) }
                layoutSection
            }
            .formStyle(.grouped)
            .frame(width: 350)
        }
        .toolbar {
            ScopePicker()
            Button("Try It", systemImage: "play.fill") {
                model.ring.open(items: items, layout: model.config.layout, model: model)
            }
        }
        .onChange(of: model.editedApp) { selection = RingSelection(item: 0) }
    }

    private var hasOwnRing: Bool { model.config.profile(for: model.editedApp)?.ring != nil }

    private var ownRingSection: some View {
        Section {
            Toggle("Use its own ring", isOn: Binding { hasOwnRing } set: { isOn in
                guard let index = model.config.profiles.firstIndex(where: { $0.bundleID == model.editedApp }) else { return }
                model.config.profiles[index].ring = isOn ? model.config.ring : nil
            })
        } footer: {
            if !hasOwnRing { Text("Editing an item turns this on.").foregroundStyle(.secondary) }
        }
    }

    // MARK: Items

    /// The selected item or submenu item. It stays valid while items are being removed.
    private func item(_ selection: RingSelection) -> Binding<RingItem> {
        Binding {
            guard model.editedRing.indices.contains(selection.item) else { return RingItem() }
            let item = model.editedRing[selection.item]
            guard let child = selection.child else { return item }
            return item.children.indices.contains(child) ? item.children[child] : RingItem()
        } set: { new in
            guard model.editedRing.indices.contains(selection.item) else { return }
            if let child = selection.child {
                guard model.editedRing[selection.item].children.indices.contains(child) else { return }
                model.editedRing[selection.item].children[child] = new
            } else {
                model.editedRing[selection.item] = new
            }
        }
    }

    @ViewBuilder private func itemSections(_ selection: RingSelection) -> some View {
        let item = item(selection)
        Section(selection.child == nil ? "Item \(selection.item + 1)" : "Submenu item \((selection.child ?? 0) + 1)") {
            if !item.wrappedValue.isFolder {
                LabeledContent("Action") {
                    ActionPicker(action: Binding { item.wrappedValue.action } set: { item.wrappedValue.action = $0 ?? .nothing }, offersRing: false)
                }
            }
            TextField("Name", text: item.title, prompt: Text(model.title(of: item.wrappedValue)))
            SymbolPicker(symbol: item.symbol, current: model.symbol(of: item.wrappedValue))
            HStack {
                Button("Move back", systemImage: "arrow.counterclockwise") { move(selection, by: -1) }
                Button("Move forward", systemImage: "arrow.clockwise") { move(selection, by: 1) }
                Spacer()
                Button("Remove", systemImage: "trash", role: .destructive) { remove(selection) }
                    .disabled(selection.child == nil && model.editedRing.count <= RingLayout.itemCounts.lowerBound)
            }
            .labelStyle(.iconOnly)
        }
        if selection.child == nil {
            Section("Submenu") {
                ForEach(item.wrappedValue.children) { child in
                    Button {
                        self.selection = RingSelection(item: selection.item, child: item.wrappedValue.children.firstIndex(of: child))
                    } label: {
                        HStack {
                            ActionIcon(action: child.action, symbol: model.symbol(of: child), size: 13).frame(width: 24)
                            Text(model.title(of: child))
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                Button(item.wrappedValue.isFolder ? "Add Submenu Item" : "Turn into Submenu", systemImage: "plus") { addChild(to: selection.item) }
                    .disabled(item.wrappedValue.children.count >= RingLayout.maxChildren)
            }
        } else {
            Button("Back to the Submenu", systemImage: "chevron.left") { self.selection?.child = nil }
        }
    }

    private func addChild(to index: Int) {
        let item = model.editedRing[index]
        // The item's own action moves into the submenu, so nothing is lost.
        model.editedRing[index].children.append(RingItem(item.isFolder ? .nothing : item.action))
        selection = RingSelection(item: index, child: item.children.count)
    }

    private func move(_ selection: RingSelection, by step: Int) {
        if let child = selection.child {
            let count = model.editedRing[selection.item].children.count
            guard (0..<count).contains(child + step) else { return }
            model.editedRing[selection.item].children.swapAt(child, child + step)
            self.selection?.child = child + step
        } else {
            let count = model.editedRing.count, target = (selection.item + step + count) % count
            model.editedRing.swapAt(selection.item, target)
            self.selection?.item = target
        }
    }

    private func remove(_ selection: RingSelection) {
        if let child = selection.child {
            var item = model.editedRing[selection.item]
            let removed = item.children.remove(at: child)
            // The last item takes the submenu's place again.
            if item.children.isEmpty { item.action = removed.action }
            self.selection?.child = nil
            model.editedRing[selection.item] = item
        } else {
            self.selection = RingSelection(item: max(0, selection.item - 1))
            model.editedRing.remove(at: selection.item)
        }
    }

    // MARK: Layout

    private var layoutSection: some View {
        @Bindable var model = model
        return Section("Size and spacing") {
            Stepper("Items: \(model.editedRing.count)", value: Binding { model.editedRing.count } set: { count in
                if count > model.editedRing.count { model.editedRing.append(RingItem()) } else { model.editedRing.removeLast() }
                selection = RingSelection(item: min(selection?.item ?? 0, count - 1))
            }, in: RingLayout.itemCounts)
            LayoutSlider(title: "Item size", value: $model.config.layout.itemSize, range: 40...90)
            LayoutSlider(title: "Space between", value: $model.config.layout.gap, range: 4...50)
            LayoutSlider(title: "Distance from cursor", value: $model.config.layout.distance, range: 80...220)
            LayoutSlider(title: "Movement to select", value: $model.config.layout.deadZone, range: 20...75)
            Button("Reset Size and Spacing") { model.config.layout = RingLayout() }.disabled(model.config.layout == RingLayout())
        }
    }
}

private struct LayoutSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(title, value: "\(Int(value)) pt").monospacedDigit()
            Slider(value: Binding { value } set: { value = $0.rounded() }, in: range) { Text(title) }.labelsHidden()
        }
    }
}

private struct SymbolPicker: View {
    @Binding var symbol: String
    let current: String
    @State private var isOpen = false

    private static let symbols = [
        "star.fill", "heart.fill", "bolt.fill", "flame.fill", "sparkles", "flag.fill", "bookmark.fill", "tag.fill",
        "folder.fill", "doc.fill", "tray.fill", "paperplane.fill", "envelope.fill", "message.fill", "phone.fill", "video.fill",
        "camera.fill", "photo.fill", "music.note", "mic.fill", "headphones", "gamecontroller.fill", "tv.fill", "display",
        "terminal.fill", "hammer.fill", "wrench.adjustable.fill", "paintbrush.fill", "pencil", "scissors", "ruler.fill", "cube.fill",
        "globe", "map.fill", "house.fill", "building.2.fill", "cart.fill", "creditcard.fill", "calendar", "clock.fill",
        "lightbulb.fill", "moon.fill", "sun.max.fill", "cloud.fill", "leaf.fill", "pawprint.fill", "person.fill", "gearshape.fill",
    ]

    var body: some View {
        LabeledContent("Symbol") {
            Button { isOpen = true } label: {
                if current.isEmpty { Text("App icon") } else { Image(systemName: current).frame(width: 24) }
            }
            .popover(isPresented: $isOpen) {
                VStack {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(30)), count: 8)) {
                        ForEach(Self.symbols, id: \.self) { name in
                            Button { symbol = name; isOpen = false } label: { Image(systemName: name).frame(width: 26, height: 26) }
                                .buttonStyle(.borderless)
                                .foregroundStyle(name == symbol ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        }
                    }
                    Button("Use the Action's Symbol") { symbol = ""; isOpen = false }
                }
                .padding(12)
            }
        }
    }
}
