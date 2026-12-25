import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case buttons, scrolling, haptics, devices, ring, profiles, extensions, test, permissions, general, about

    var id: Self { self }

    static let sections: [(title: String, pages: [SettingsPage])] = [
        ("Mouse", [.buttons, .scrolling, .haptics, .devices, .test]),
        ("Actions", [.ring, .profiles, .extensions]),
        ("App", [.general, .permissions, .about]),
    ]

    var title: String {
        switch self {
        case .buttons: "Buttons"
        case .scrolling: "Pointer & Scrolling"
        case .haptics: "Haptics"
        case .devices: "Devices"
        case .ring: "Ring"
        case .profiles: "App Profiles"
        case .extensions: "Extensions"
        case .test: "Test"
        case .permissions: "Permissions"
        case .general: "General"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .buttons: "computermouse.fill"
        case .scrolling: "arrow.up.and.down.and.arrow.left.and.right"
        case .haptics: "hand.tap.fill"
        case .devices: "battery.75percent"
        case .ring: "circle.hexagongrid.fill"
        case .profiles: "square.stack.3d.up.fill"
        case .extensions: "puzzlepiece.extension.fill"
        case .test: "waveform.path.ecg"
        case .permissions: "lock.fill"
        case .general: "gearshape.fill"
        case .about: "info"
        }
    }

    var color: Color {
        switch self {
        case .buttons: .blue
        case .scrolling: .cyan
        case .haptics: .pink
        case .devices: .green
        case .ring: .purple
        case .profiles: .orange
        case .extensions: .indigo
        case .test: .red
        case .permissions: .yellow
        case .general, .about: .gray
        }
    }

    private var keywords: String {
        switch self {
        case .buttons: "3D model remap assign shortcut back forward gesture wheel click"
        case .scrolling: "DPI speed SmartShift ratchet torque invert direction smooth thumb wheel"
        case .haptics: "vibration strength pressure force panel waveform"
        case .devices: "battery computer switch Bluetooth Bolt receiver HID++"
        case .ring: "submenu size distance spacing items picker"
        case .profiles: "per app override"
        case .extensions: "script plugin custom action"
        case .test: "detect buttons events log vibration"
        case .permissions: "accessibility input monitoring"
        case .general: "launch at login"
        case .about: "version credits license"
        }
    }

    func matches(_ search: String) -> Bool {
        search.isEmpty || title.localizedCaseInsensitiveContains(search) || keywords.localizedCaseInsensitiveContains(search)
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("settingsPage") private var page = SettingsPage.buttons
    @State private var search = ""
    @State private var columns = NavigationSplitViewVisibility.all
    @FocusState private var isSearching: Bool

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: Binding($page)) {
                ForEach(SettingsPage.sections, id: \.title) { section in
                    let pages = section.pages.filter { $0.matches(search) }
                    if !pages.isEmpty {
                        Section(section.title) {
                            ForEach(pages) { page in
                                Label {
                                    Text(page.title)
                                } icon: {
                                    PageIcon(page: page)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search settings")
            .searchFocused($isSearching)
            // Return opens the first match.
            .onSubmit(of: .search) {
                if let match = SettingsPage.sections.flatMap(\.pages).first(where: { $0.matches(search) }) { page = match }
            }
            .navigationSplitViewColumnWidth(230)
        } detail: {
            detail.navigationTitle(page.title)
                // The standard header turns grey above only the part that scrolls, so this covers it in the page's colour.
                .overlay(alignment: .top) {
                    Color.clear.frame(height: 0).background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: .top)
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .frame(minWidth: 860, minHeight: 600)
        .background {
            Button("Search") {
                columns = .all
                isSearching = true
            }
            .keyboardShortcut("f")
            .hidden()
        }
        .task { await model.loadAppleShortcuts() }
        .task(id: page) { await model.hub.current?.refreshSettings() }
        .onAppear { model.hub.renewTakeover() }
        .alert("Settings could not be saved", isPresented: .constant(model.saveError != nil)) {} message: {
            Text(model.saveError ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .buttons: WithMouse { ButtonsPage(mouse: $0) }
        case .scrolling: WithMouse { ScrollingPage(mouse: $0) }
        case .haptics: WithMouse { HapticsPage(mouse: $0) }
        case .devices: WithMouse { DevicesPage(mouse: $0) }
        case .test: WithMouse { TestPage(mouse: $0) }
        case .ring: RingPage()
        case .profiles: ProfilesPage()
        case .extensions: ExtensionsPage()
        case .permissions: PermissionsPage()
        case .general: GeneralPage()
        case .about: AboutPage()
        }
    }
}

private struct PageIcon: View {
    let page: SettingsPage

    var body: some View {
        IconTile(symbol: page.symbol, color: page.color)
    }
}

/// Pages about the mouse need one to be connected.
private struct WithMouse<Content: View>: View {
    @ViewBuilder let content: (Mouse) -> Content
    @Environment(AppModel.self) private var model

    var body: some View {
        if let mouse = model.hub.current {
            content(mouse).id(mouse.id)
        } else if !model.hub.isOpen {
            ContentUnavailableView {
                Label("Input Monitoring is off", systemImage: "lock.fill")
            } description: {
                Text("Whisker needs it to read your mouse.")
            } actions: {
                Button("Allow…") { model.hub.requestAccess() }
            }
        } else if model.hub.isConnecting {
            ProgressView("Connecting to your mouse…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("No mouse found", systemImage: "computermouse")
            } description: {
                Text("Turn on your Logitech mouse and connect it with Bluetooth or a Logi Bolt receiver.")
            } actions: {
                Button("Look Again") { model.hub.retry() }
            }
        }
    }
}
