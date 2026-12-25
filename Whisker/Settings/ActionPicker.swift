import SwiftUI

/// Shows an action and opens a searchable list of all of them. Actions that need more input open a sheet.
struct ActionPicker: View {
    @Binding var action: Action?
    /// Text for "no choice", such as "Same as default". Nil hides it.
    var noneTitle: String?
    var offersStandard = false
    var offersRing = true

    @State private var sheet: ActionChoice.Input?
    @State private var isChoosingFile = false
    @Environment(AppModel.self) private var model

    var body: some View {
        Dropdown(title: action.map(model.title(of:)) ?? noneTitle ?? "Choose…") {
            ActionTile(action: action ?? .standard)
        } content: {
            ActionList(action: action, noneTitle: noneTitle, offersStandard: offersStandard, offersRing: offersRing, onChoose: choose)
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.application, .folder, .item]) { result in
            if case .success(let url) = result { action = .openFile(path: url.path) }
        }
        .fileDialogDefaultDirectory(.applicationDirectory)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .shortcut: ShortcutSheet { action = .shortcut($0) }
            case .link: TextSheet(title: "Open a link", prompt: "example.com", text: currentLink, isMultiline: false) { action = .openLink($0) }
            case .text: TextSheet(title: "Type this text", prompt: "", text: currentText, isMultiline: true) { action = .text($0) }
            }
        }
    }

    private func choose(_ choice: ActionChoice) {
        switch choice {
        case .action(let new): action = new
        case .input(let input): sheet = input
        case .file: isChoosingFile = true
        }
    }

    private var currentLink: String { if case .openLink(let link) = action { link } else { "" } }
    private var currentText: String { if case .text(let text) = action { text } else { "" } }
}

enum ActionChoice: Hashable {
    enum Input: Identifiable {
        case shortcut, link, text
        var id: Self { self }
    }

    /// Nil is "no choice".
    case action(Action?)
    case input(Input)
    case file

    func matches(_ action: Action?) -> Bool {
        switch (self, action) {
        case (.action(let own), _): own == action
        case (.input(.shortcut), .shortcut), (.input(.link), .openLink), (.input(.text), .text), (.file, .openFile): true
        default: false
        }
    }
}

/// The icon of an action on a tile in the colour of its category. Files and apps show their own icon.
private struct ActionTile: View {
    let action: Action
    @Environment(AppModel.self) private var model

    var body: some View {
        if case .openFile(let path) = action {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 24, height: 24)
        } else {
            IconTile(symbol: model.symbol(of: action), color: color)
        }
    }

    private var color: Color {
        switch action {
        case .standard, .nothing: .gray
        case .ring: .purple
        case .system(let action):
            switch action.category {
            case .system: .blue
            case .media: .pink
            case .editing: .orange
            case .browsing: .teal
            }
        case .mouse: .green
        case .shortcut, .openFile, .openLink, .text: .indigo
        case .appleShortcut: .red
        case .plugin: .brown
        }
    }
}

private struct ActionList: View {
    let action: Action?
    let noneTitle: String?
    let offersStandard: Bool
    let offersRing: Bool
    let onChoose: (ActionChoice) -> Void

    @State private var search = ""
    @State private var highlighted: ActionChoice?
    @FocusState private var isSearching: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    private struct Entry: Identifiable {
        let id: ActionChoice
        let title: String
        /// The action whose icon is shown.
        let icon: Action
    }

    var body: some View {
        let sections = sections
        let entries = sections.flatMap(\.entries)
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search actions", text: $search)
                    .textFieldStyle(.plain)
                    .focused($isSearching)
                    .onSubmit { if let choice = highlighted ?? entries.first?.id { dismiss(); onChoose(choice) } }
                    .onKeyPress(.downArrow) { move(1, in: entries) }
                    .onKeyPress(.upArrow) { move(-1, in: entries) }
            }
            .padding(12)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sections, id: \.title) { section in
                            if !section.title.isEmpty {
                                Text(section.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(section.entries) { entry in
                                DropdownRow(title: entry.title, isCurrent: entry.id.matches(action), isHighlighted: entry.id == highlighted) {
                                    onChoose(entry.id)
                                } icon: {
                                    ActionTile(action: entry.icon)
                                }
                            }
                        }
                        if entries.isEmpty {
                            Text("No action found").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: highlighted) { _, choice in if let choice { scroll.scrollTo(choice) } }
            }
        }
        .frame(width: 300, height: 420)
        .onAppear { isSearching = true }
        .onChange(of: search) { highlighted = nil }
    }

    private func move(_ step: Int, in entries: [Entry]) -> KeyPress.Result {
        guard !entries.isEmpty else { return .handled }
        let current = entries.firstIndex { $0.id == highlighted } ?? (step > 0 ? -1 : entries.count)
        highlighted = entries[min(max(current + step, 0), entries.count - 1)].id
        return .handled
    }

    private var sections: [(title: String, entries: [Entry])] {
        func entries(_ actions: [Action]) -> [Entry] { actions.map { Entry(id: .action($0), title: model.title(of: $0), icon: $0) } }
        let none = noneTitle.map { [Entry(id: .action(nil), title: $0, icon: .standard)] } ?? []
        var all = [
            ("", none + entries((offersStandard ? [.standard] : []) + [.nothing] + (offersRing ? [.ring] : []))),
            ("Your own", [
                Entry(id: .input(.shortcut), title: "Keyboard Shortcut…", icon: .shortcut(KeyCombo(keyCode: 0, flags: 0, label: ""))),
                Entry(id: .file, title: "Open App, File or Folder…", icon: .openFile(path: "/Applications")),
                Entry(id: .input(.link), title: "Open Link…", icon: .openLink("")),
                Entry(id: .input(.text), title: "Type Text…", icon: .text("")),
            ]),
        ]
        all += SystemAction.Category.allCases.map { category in
            (category.rawValue, entries(SystemAction.allCases.filter { $0.category == category }.map(Action.system)))
        }
        all.append(("Mouse", entries(MouseCommand.allCases.map(Action.mouse))))
        all.append(("Apple Shortcuts", entries(model.appleShortcuts.map(Action.appleShortcut))))
        all += model.extensions.extensions.filter { model.config.enabledExtensions.contains($0.id) }.map { owner in
            (owner.manifest.name, entries(owner.manifest.actions.map { .plugin(extensionID: owner.id, actionID: $0.id) }))
        }
        return all
            .map { title, entries in (title, entries.filter { search.isEmpty || $0.title.localizedStandardContains(search) }) }
            .filter { !$0.1.isEmpty }
    }
}

private struct ShortcutSheet: View {
    let onSave: (KeyCombo) -> Void
    @State private var combo: KeyCombo?
    @State private var monitor: Any?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Text("Press the shortcut").font(.headline)
            Text(combo?.label ?? "Waiting for keys…")
                .font(.title.weight(.medium))
                .foregroundStyle(combo == nil ? .secondary : .primary)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(.quaternary, in: .rect(cornerRadius: 12))
            Text("Shortcuts that macOS already uses may run instead of being recorded.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save") { if let combo { onSave(combo) }; dismiss() }.buttonStyle(.borderedProminent).disabled(combo == nil)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                combo = KeyCombo(event: event)
                return nil
            }
        }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

private struct TextSheet: View {
    let title: String
    let prompt: String
    @State var text: String
    let isMultiline: Bool
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            TextField(title, text: $text, prompt: Text(prompt), axis: isMultiline ? .vertical : .horizontal)
                .labelsHidden()
                .lineLimit(isMultiline ? 4...10 : 1...1)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Save") { onSave(text); dismiss() }
                    .keyboardShortcut(isMultiline ? nil : .defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

/// Chooses whether the default setup or one app's changes are edited.
struct ScopePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.config.profiles.isEmpty {
            Dropdown(title: model.config.profile(for: model.editedApp)?.name ?? "All Apps", hasBackground: false) {
                icon(model.editedApp)
            } content: {
                VStack(spacing: 0) {
                    row(nil, "All Apps")
                    Divider().padding(.vertical, 4)
                    ForEach(model.config.profiles) { row($0.bundleID, $0.name) }
                }
                .padding(8)
                .frame(width: 240)
            }
            .fixedSize()
        }
    }

    private func row(_ app: String?, _ name: String) -> some View {
        DropdownRow(title: name, isCurrent: model.editedApp == app) { model.editedApp = app } icon: { icon(app) }
    }

    @ViewBuilder private func icon(_ app: String?) -> some View {
        if let app { AppIcon(bundleID: app, size: 24) } else { IconTile(symbol: "square.grid.2x2.fill", color: .blue) }
    }
}
