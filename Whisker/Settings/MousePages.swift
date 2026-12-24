import SwiftUI

/// Settings that are stored in the mouse. Each one is only shown if the mouse has it.
struct ScrollingPage: View {
    let mouse: Mouse
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if let dpi = mouse.settings.dpi, let low = mouse.dpiValues.first, let high = mouse.dpiValues.last, low < high {
                Section("Pointer") {
                    SliderRow(title: "Speed", value: dpi, range: low...high, step: step, label: "\(dpi) DPI") {
                        model.change(\.dpi, to: $0, on: mouse)
                    }
                }
            }
            if let isRatchet = mouse.settings.isRatchet, let threshold = mouse.settings.smartShift {
                Section {
                    Picker("Wheel", selection: Binding { isRatchet } set: { model.change(\.isRatchet, to: $0, on: mouse) }) {
                        Text("Clicks").tag(true)
                        Text("Spins freely").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if isRatchet {
                        Toggle("Spin freely when I scroll fast", isOn: Binding { threshold < MouseSettings.neverFree } set: {
                            model.change(\.smartShift, to: $0 ? 12 : MouseSettings.neverFree, on: mouse)
                        })
                        if threshold < MouseSettings.neverFree {
                            SliderRow(title: "Speed needed", value: min(threshold, 50), range: 1...50, step: 1, label: "\(min(threshold, 50))") {
                                model.change(\.smartShift, to: $0, on: mouse)
                            }
                        }
                    }
                    if let torque = mouse.settings.torque {
                        SliderRow(title: "Click strength", value: torque, range: 1...100, step: 1, label: "\(torque) %") {
                            model.change(\.torque, to: $0, on: mouse)
                        }
                    }
                } header: {
                    Text("Scroll wheel")
                } footer: {
                    Text("Logitech calls the automatic change SmartShift.").foregroundStyle(.secondary)
                }
            }
            if let isInverted = mouse.settings.isWheelInverted, let isFine = mouse.settings.isWheelHighResolution {
                Section {
                    Toggle("Reverse direction", isOn: Binding { isInverted } set: { model.change(\.isWheelInverted, to: $0, on: mouse) })
                    Toggle("Finer scroll steps", isOn: Binding { isFine } set: { model.change(\.isWheelHighResolution, to: $0, on: mouse) })
                } footer: {
                    Text("Reversing happens in the mouse, so your trackpad keeps its direction. Turn finer steps off again if scrolling gets too fast.")
                        .foregroundStyle(.secondary)
                }
            }
            if let isInverted = mouse.settings.isThumbWheelInverted {
                Section("Thumb wheel") {
                    Toggle("Reverse direction", isOn: Binding { isInverted } set: { model.change(\.isThumbWheelInverted, to: $0, on: mouse) })
                }
            }
        }
        .formStyle(.grouped)
    }

    private var step: Int { zip(mouse.dpiValues.dropFirst(), mouse.dpiValues).map { $0 - $1 }.min() ?? 50 }
}

struct HapticsPage: View {
    let mouse: Mouse
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if let level = mouse.settings.hapticLevel {
            Form {
                Section("Vibration") {
                    SliderRow(title: "Strength", value: level, range: 0...100, step: 5, label: level == 0 ? "Off" : "\(level) %") {
                        model.change(\.hapticLevel, to: $0, on: mouse)
                    }
                }
                Section("Ring") {
                    WaveformPicker(title: "When it opens", waveform: $model.config.ringOpenWave, mouse: mouse)
                    WaveformPicker(title: "When I move to an item", waveform: $model.config.ringMoveWave, mouse: mouse)
                }
                if let force = mouse.settings.panelForce, let range = mouse.forceRange {
                    Section {
                        SliderRow(
                            title: "Pressure needed", value: force, range: range, step: 1,
                            label: "\(Int((Double(force - range.lowerBound) / Double(range.count - 1) * 100).rounded())) %"
                        ) { model.change(\.panelForce, to: $0, on: mouse) }
                    } header: {
                        Text("Haptic panel")
                    } footer: {
                        Text("0 % reacts to a light press, 100 % needs a firm one.").foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No vibration", systemImage: "hand.tap", description: Text("\(mouse.name) cannot vibrate."))
        }
    }
}

private struct WaveformPicker: View {
    let title: String
    @Binding var waveform: Int?
    let mouse: Mouse

    var body: some View {
        HStack {
            Picker(title, selection: $waveform) {
                Text("No vibration").tag(Int?.none)
                Divider()
                ForEach(mouse.waveforms) { Text($0.name).tag(Int?.some($0.id)) }
            }
            Button("Play", systemImage: "play.fill") { if let waveform { mouse.play(waveform) } }
                .labelStyle(.iconOnly)
                .disabled(waveform == nil)
        }
        .onChange(of: waveform) { _, new in if let new { mouse.play(new) } }
    }
}

struct SliderRow<Value: BinaryInteger>: View {
    let title: String
    let value: Value
    let range: ClosedRange<Value>
    let step: Value
    let label: String
    let onChange: (Value) -> Void

    var body: some View {
        LabeledContent(title) {
            HStack {
                // Rounded by hand, because a slider with a step draws a tick mark for each one.
                Slider(value: Binding { Double(value) } set: { new in
                    let steps = ((new - Double(range.lowerBound)) / Double(step)).rounded()
                    let rounded = min(range.lowerBound + Value(steps) * step, range.upperBound)
                    if rounded != value { onChange(rounded) }
                }, in: Double(range.lowerBound)...Double(range.upperBound)) { Text(title) }
                    .labelsHidden()
                    .frame(minWidth: 180)
                Text(label).monospacedDigit().foregroundStyle(.secondary).frame(width: 76, alignment: .trailing)
            }
        }
    }
}

struct DevicesPage: View {
    let mouse: Mouse
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var hub = model.hub
        Form {
            if hub.mice.count > 1 {
                Picker("Mouse", selection: Binding { mouse.id } set: { hub.selectedID = $0 }) {
                    ForEach(hub.mice) { Text($0.name).tag($0.id) }
                }
            }
            Section(mouse.name) {
                LabeledContent("Connection", value: mouse.isOnReceiver ? "Logi Bolt receiver" : "Bluetooth")
                if let battery = mouse.battery {
                    LabeledContent("Battery") {
                        Gauge(value: Double(battery), in: 0...100) { Text("Battery") } currentValueLabel: { Text("\(battery) %") }
                            .gaugeStyle(.accessoryLinearCapacity)
                            .labelsHidden()
                            .tint(battery <= 15 && !mouse.isCharging ? .red : .green)
                            .frame(width: 140)
                        Text("\(battery) %\(mouse.isCharging ? ", charging" : "")").monospacedDigit()
                    }
                }
            }
            if !mouse.computers.isEmpty {
                Section {
                    ForEach(mouse.computers) { computer in
                        LabeledContent("\(computer.id + 1). \(computer.isPaired ? computer.name : "Empty")") {
                            if computer.isCurrent {
                                Text("Connected").foregroundStyle(.secondary)
                            } else if computer.isPaired {
                                Button("Switch") { mouse.switchComputer(to: computer.id) }
                            }
                        }
                    }
                } header: {
                    Text("Computers")
                } footer: {
                    Text("After switching, use the button under the mouse to come back.").foregroundStyle(.secondary)
                }
            }
            if !mouse.features.isEmpty {
                Section {
                    DisclosureGroup("HID++ features (\(mouse.features.count))") {
                        Text(mouse.features.map { String(format: "%04X", Int($0)) }.joined(separator: "  "))
                            .font(.caption).monospaced().textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
