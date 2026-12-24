import SwiftUI

/// A menu with every action. Actions that need more input open a sheet.
struct ActionPicker: View {
    @Binding var action: Action?
    /// Text for "no choice", such as "Same as default". Nil hides it.
    var noneTitle: String?
    var offersStandard = false
    var offersRing = true

    private enum Sheet: Identifiable {
        case shortcut, link, text
        var id: Self { self }
    }

    @State private var sheet: Sheet?
    @State private var isChoosingFile = false
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            if let noneTitle { Button(noneTitle) { action = nil } }
            if offersStandard { Button("Built-in function") { action = .standard } }
            Button("Nothing") { action = .nothing }
            if offersRing { choice(.ring) }
            Divider()
            ForEach(SystemAction.Category.allCases, id: \.self) { category in
                Menu(category.rawValue) {
                    ForEach(SystemAction.allCases.filter { $0.category == category }) { choice(.system($0)) }
                }
            }
            Menu("Mouse") { ForEach(MouseCommand.allCases) { choice(.mouse($0)) } }
            if !model.appleShortcuts.isEmpty {
                Menu("Apple Shortcuts") { ForEach(model.appleShortcuts, id: \.self) { choice(.appleShortcut($0)) } }
            }
            ForEach(model.extensions.extensions.filter { model.config.enabledExtensions.contains($0.id) }) { owner in
                Menu(owner.manifest.name) {
                    ForEach(owner.manifest.actions) { choice(.plugin(extensionID: owner.id, actionID: $0.id)) }
                }
            }
            Divider()
            Button("Keyboard Shortcut…", systemImage: "command") { sheet = .shortcut }
            Button("Open App, File or Folder…", systemImage: "app") { isChoosingFile = true }
            Button("Open Link…", systemImage: "link") { sheet = .link }
            Button("Type Text…", systemImage: "text.cursor") { sheet = .text }
        } label: {
            Text(action.map(model.title(of:)) ?? noneTitle ?? "Choose…")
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

    private var currentLink: String { if case .openLink(let link) = action { link } else { "" } }
    private var currentText: String { if case .text(let text) = action { text } else { "" } }

    private func choice(_ new: Action) -> some View {
        Button(model.title(of: new), systemImage: model.symbol(of: new)) { action = new }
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
        @Bindable var model = model
        if !model.config.profiles.isEmpty {
            Picker("Setup", selection: $model.editedApp) {
                Text("All apps").tag(String?.none)
                Divider()
                ForEach(model.config.profiles) { Text($0.name).tag(String?.some($0.bundleID)) }
            }
            .fixedSize()
        }
    }
}
