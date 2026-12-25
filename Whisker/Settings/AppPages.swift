import ServiceManagement
import SwiftUI

struct ProfilesPage: View {
    @AppStorage("settingsPage") private var page = SettingsPage.profiles
    @State private var isChoosingApp = false
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                ForEach(model.config.profiles) { profile in
                    HStack {
                        AppIcon(bundleID: profile.bundleID)
                        VStack(alignment: .leading) {
                            Text(profile.name)
                            Text(summary(profile)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Buttons") { edit(profile, on: .buttons) }
                        Button("Ring") { edit(profile, on: .ring) }
                        Button("Remove", systemImage: "trash", role: .destructive) { remove(profile) }.labelStyle(.iconOnly)
                    }
                }
                Dropdown(title: "Add App") {
                    IconTile(symbol: "plus", color: .orange)
                } content: {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(runningApps, id: \.bundleID) { app in
                                DropdownRow(title: app.name) { add(app.bundleID, app.name) } icon: { AppIcon(bundleID: app.bundleID, size: 24) }
                            }
                            Divider().padding(.vertical, 4)
                            DropdownRow(title: "Other…") { isChoosingApp = true } icon: { IconTile(symbol: "folder.fill", color: .blue) }
                        }
                        .padding(8)
                    }
                    .frame(width: 260)
                    .frame(maxHeight: 400)
                }
            } footer: {
                Text("While one of these apps is in front, its changes apply. Everything you don't change stays the same as in all other apps.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $isChoosingApp, allowedContentTypes: [.application]) { result in
            guard case .success(let url) = result, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
            add(id, FileManager.default.displayName(atPath: url.path))
        }
        .fileDialogDefaultDirectory(.applicationDirectory)
    }

    private var runningApps: [(bundleID: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .filter { app in !model.config.profiles.contains { $0.bundleID == app.0 } }
            .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    private func summary(_ profile: AppProfile) -> String {
        let buttons = switch profile.buttons.count {
        case 0: "No button changes"
        case 1: "1 button changed"
        default: "\(profile.buttons.count) buttons changed"
        }
        return buttons + (profile.ring == nil ? "" : ", own ring")
    }

    private func add(_ bundleID: String, _ name: String) {
        guard model.config.profile(for: bundleID) == nil else { return }
        model.config.profiles.append(AppProfile(bundleID: bundleID, name: name))
    }

    private func edit(_ profile: AppProfile, on page: SettingsPage) {
        model.editedApp = profile.bundleID
        self.page = page
    }

    private func remove(_ profile: AppProfile) {
        if model.editedApp == profile.bundleID { model.editedApp = nil }
        model.config.profiles.removeAll { $0.bundleID == profile.bundleID }
    }
}

struct ExtensionsPage: View {
    @State private var error: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.extensions
        Form {
            Section {
                ForEach(store.extensions) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: isEnabled(item)) {
                            Label {
                                Text(item.manifest.name)
                                if let description = item.manifest.description { Text(description) }
                            } icon: {
                                Image(systemName: item.manifest.symbol ?? "puzzlepiece.extension")
                            }
                        }
                        ForEach(item.manifest.actions) { action in
                            HStack {
                                Label(action.title, systemImage: action.symbol ?? "play")
                                Spacer()
                                Button("Run") { model.perform(.plugin(extensionID: item.id, actionID: action.id)) }
                                    .disabled(!model.config.enabledExtensions.contains(item.id))
                            }
                            .font(.callout).padding(.leading, 28)
                        }
                        if let error = store.lastErrors[item.id] {
                            Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                        }
                    }
                }
                ForEach(store.problems.sorted(by: <), id: \.key) { folder, problem in
                    Label("\(folder): \(problem)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if store.extensions.isEmpty && store.problems.isEmpty {
                    Text("No extensions yet. Create the example to see how one is built.").foregroundStyle(.secondary)
                }
            } footer: {
                Text("An extension is a folder with a manifest.json and scripts in any language. Its scripts can read and change everything you can, so only turn on extensions you trust.")
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Create Example") { attempt { try store.createExample() } }
                    Button("Show Folder") {
                        attempt {
                            try FileManager.default.createDirectory(at: ExtensionStore.folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(ExtensionStore.folder)
                        }
                    }
                    Button("Reload") { store.reload() }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .onAppear { store.reload() }
    }

    private func isEnabled(_ item: Extension) -> Binding<Bool> {
        Binding { model.config.enabledExtensions.contains(item.id) } set: {
            if $0 { model.config.enabledExtensions.insert(item.id) } else { model.config.enabledExtensions.remove(item.id) }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work(); error = nil } catch { self.error = error.localizedDescription }
    }
}

struct PermissionsPage: View {
    var body: some View {
        Form {
            Section {
                PermissionRow(permission: .inputMonitoring)
                PermissionRow(permission: .accessibility)
            } footer: {
                Text("If a permission is on in System Settings but still missing here, quit and reopen Whisker.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

enum Permission {
    case inputMonitoring, accessibility

    var title: String { self == .inputMonitoring ? "Input Monitoring" : "Accessibility" }
    var symbol: String { self == .inputMonitoring ? "computermouse.fill" : "keyboard.fill" }
    var reason: String {
        self == .inputMonitoring
            ? "Whisker reads the buttons and settings of your mouse."
            : "Whisker presses keys for you, for example to copy, change the volume or lock the screen."
    }

    @MainActor var isGranted: Bool { self == .inputMonitoring ? MouseHub.hasAccess : Accessibility.isGranted }

    @MainActor func request(_ model: AppModel) {
        if self == .inputMonitoring { model.hub.requestAccess() } else { Accessibility.request() }
    }
}

struct PermissionRow: View {
    let permission: Permission
    var showsReason = true
    var onGranted: () -> Void = {}
    @State private var isGranted = false
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: permission.symbol).font(.title2).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title).fontWeight(.medium)
                if showsReason { Text(permission.reason).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
            if isGranted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Allow…") { permission.request(model) }
            }
        }
        // macOS does not announce permission changes.
        .task {
            isGranted = permission.isGranted
            while !Task.isCancelled {
                if permission.isGranted != isGranted {
                    isGranted.toggle()
                    if isGranted { onGranted() }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

struct LaunchAtLoginToggle: View {
    @State private var isOn = SMAppService.mainApp.status == .enabled
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading) {
            Toggle("Open Whisker when I log in", isOn: Binding { isOn } set: { new in
                do {
                    if new { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
                isOn = SMAppService.mainApp.status == .enabled
            })
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }
}

struct GeneralPage: View {
    @State private var isResetting = false
    @Environment(\.openWindow) private var openWindow
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section { LaunchAtLoginToggle() }
            Section {
                Button("Show Welcome Again") {
                    UserDefaults.standard.set(0, forKey: "onboardingStep")
                    FrontWindow.show("onboarding", openWindow)
                }
                Button("Reset All Settings…", role: .destructive) { isResetting = true }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset all settings?", isPresented: $isResetting) {
            Button("Reset", role: .destructive) {
                model.editedApp = nil
                model.config = Config()
            }
        } message: {
            Text("This removes your button actions, ring and app profiles. Values already stored in the mouse, such as its speed, stay until you turn it off.")
        }
    }
}

struct AboutPage: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            Text("Whisker").font(.largeTitle.bold())
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").foregroundStyle(.secondary)
            Text("Free and open source under the MIT license.")
            VStack(spacing: 4) {
                Text("3D model: [Logitech MX Master 4 3D Scan](https://www.printables.com/model/1750909-logitech-mx-master-4-3d-scan) by Noah, [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/), cleaned up and coloured.")
                Text("Protocol details: [Solaar](https://github.com/pwr-Solaar/Solaar) and [MXMasterMac](https://github.com/stone5202/MXMasterMac).")
                Text("Not made or endorsed by Logitech.")
            }
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 12)
        }
        .padding(40)
        .frame(maxWidth: 560, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }
}
