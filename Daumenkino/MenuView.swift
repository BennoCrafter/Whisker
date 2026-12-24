import SwiftUI

struct MenuView: View {
    let mouse: Mouse
    @State private var optionsPlusRuns = false
    @State private var accessibilityGranted = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(mouse.name).font(.headline)
                Spacer()
                if let battery = mouse.battery {
                    Label("\(battery) %", systemImage: mouse.isCharging ? "battery.100percent.bolt" : "battery.75percent")
                        .foregroundStyle(.secondary)
                }
            }
            StatusView(mouse: mouse)
            if optionsPlusRuns {
                Label("Logi Options+ is running and competes for the same buttons.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if !accessibilityGranted {
                PermissionRow(text: "Media keys, Lock Screen and Screenshot need Accessibility.", pane: "Privacy_Accessibility")
            }
            Divider()
            HStack {
                Button("Detect Buttons…") {
                    openWindow(id: DetectionView.windowID)
                    NSApp.activate()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .frame(width: 320)
        .onAppear {
            optionsPlusRuns = OptionsPlus.isRunning
            accessibilityGranted = Accessibility.isGranted
        }
    }
}

struct StatusView: View {
    let mouse: Mouse

    var body: some View {
        switch mouse.status {
        case .needsInputMonitoring:
            PermissionRow(text: "Reading the mouse needs Input Monitoring.", pane: "Privacy_ListenEvent")
        case .searching:
            Label("Looking for an MX Master 4 on Bluetooth…", systemImage: "magnifyingglass")
        case .connecting:
            Label("Connecting…", systemImage: "ellipsis.circle")
        case .ready:
            Label("Ready. Press the haptic panel to open the ring.", systemImage: "checkmark.circle.fill")
        case .failed(let message):
            HStack {
                Label(message, systemImage: "xmark.octagon.fill")
                Button("Retry") { mouse.reconnect() }
            }
        }
    }
}

private struct PermissionRow: View {
    let text: String
    let pane: String

    var body: some View {
        HStack {
            Label(text, systemImage: "lock.fill")
            Spacer()
            Link("Open Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        }
    }
}
