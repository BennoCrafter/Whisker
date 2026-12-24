import SwiftUI

struct DetectionView: View {
    static let windowID = "detection"

    let mouse: Mouse

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StatusView(mouse: mouse)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))]) {
                ForEach(mouse.controls) { control in
                    ControlTile(control: control, isHeld: mouse.held.contains(control.id))
                }
            }
            HStack(alignment: .top, spacing: 16) {
                DeviceInfo(mouse: mouse)
                GroupBox("Events") {
                    List(mouse.log) { entry in
                        HStack {
                            Text(entry.date, format: .dateTime.hour().minute().second().secondFraction(.fractional(2)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Text(entry.text)
                        }
                    }
                }
            }
        }
        .padding()
        .frame(minWidth: 620, minHeight: 480)
        .onAppear { mouse.isDetecting = true }
        .onDisappear { mouse.isDetecting = false }
    }
}

private struct ControlTile: View {
    let control: Control
    let isHeld: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: control.symbol).font(.title2)
            Text(control.name)
            Text(String(format: "0x%04X", Int(control.id))).font(.caption).monospaced().opacity(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .foregroundStyle(isHeld ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(isHeld ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityValue(isHeld ? "Pressed" : "Not pressed")
    }
}

private struct DeviceInfo: View {
    let mouse: Mouse

    var body: some View {
        GroupBox("Device") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Battery", value: mouse.battery.map { "\($0) %\(mouse.isCharging ? ", charging" : "")" } ?? "–")
                LabeledContent("DPI", value: mouse.dpi.map(String.init) ?? "–")
                LabeledContent("Thumb wheel", value: "\(mouse.thumbWheel)")
                LabeledContent("HID++ features", value: "\(mouse.features.count)")
                ScrollView {
                    Text(mouse.features.map { String(format: "%04X", Int($0)) }.joined(separator: "  "))
                        .font(.caption)
                        .monospaced()
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(4)
        }
        .frame(width: 220)
    }
}
