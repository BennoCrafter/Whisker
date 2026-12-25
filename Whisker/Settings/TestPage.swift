import SwiftUI

struct TestPage: View {
    let mouse: Mouse
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Press every button and turn both wheels.").font(.headline)
                    Text("Buttons only light up here. Their actions are off until you leave this page.").foregroundStyle(.secondary)
                    Toggle("Run actions anyway", isOn: $model.runsActionsInTest).toggleStyle(.switch).controlSize(.small)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))]) {
                    ForEach(mouse.controls) { ControlTile(control: $0, isHeld: mouse.held.contains($0.id)) }
                }
                HStack {
                    WheelTile(title: "Scroll wheel", symbols: ("arrow.up", "arrow.down"), direction: mouse.turning[.main])
                    WheelTile(title: "Thumb wheel", symbols: ("arrow.right", "arrow.left"), direction: mouse.turning[.thumb])
                }
                if !mouse.waveforms.isEmpty {
                    GroupBox("Vibration") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))]) {
                            ForEach(mouse.waveforms) { wave in
                                Button { mouse.play(wave.id) } label: { Text(wave.name).frame(maxWidth: .infinity) }
                            }
                        }
                        .padding(4)
                    }
                }
                GroupBox {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(mouse.log) { LogRow(entry: $0) }
                        }
                        .padding(4)
                    }
                    .frame(height: 180)
                } label: {
                    HStack {
                        Text("Events")
                        Spacer()
                        Button("Clear") { mouse.clearLog() }.controlSize(.small)
                    }
                }
            }
            .padding(20)
        }
        .showsPressesOnly()
        .onAppear { mouse.clearLog() }
        // The Buttons page has no such switch, so it must not stay on there.
        .onDisappear { model.runsActionsInTest = false }
    }
}

private struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack {
            Text(entry.date, format: .dateTime.hour().minute().second().secondFraction(.fractional(2)))
                .foregroundStyle(.secondary).monospacedDigit()
            Text(entry.text)
        }
        .font(.callout)
    }
}

private struct ControlTile: View {
    let control: Control
    let isHeld: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: control.symbol).font(.title2).frame(height: 24)
            Text(control.name)
            Text(String(format: "0x%04X", Int(control.id))).font(.caption).monospaced().opacity(0.6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .foregroundStyle(isHeld ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(isHeld ? AnyShapeStyle(.green.gradient) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .rect(cornerRadius: 12))
        .scaleEffect(isHeld ? 0.96 : 1)
        .animation(.spring(duration: 0.15), value: isHeld)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isHeld ? "Pressed" : "Not pressed")
    }
}

private struct WheelTile: View {
    let title: String
    /// The arrows for direction 1 and -1.
    let symbols: (String, String)
    let direction: Int?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            arrow(symbols.1, isLit: direction == -1)
            arrow(symbols.0, isLit: direction == 1)
        }
        .padding(14)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12))
        .animation(.snappy(duration: 0.15), value: direction)
        .accessibilityElement(children: .combine)
        .accessibilityValue(direction == nil ? "Not turning" : "Turning")
    }

    private func arrow(_ symbol: String, isLit: Bool) -> some View {
        Image(systemName: symbol)
            .fontWeight(.semibold)
            .foregroundStyle(isLit ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .frame(width: 30, height: 30)
            .background(isLit ? AnyShapeStyle(.green.gradient) : AnyShapeStyle(.quaternary), in: .circle)
    }
}
