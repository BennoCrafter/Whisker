import SwiftUI

struct ButtonsPage: View {
    let mouse: Mouse
    @State private var selection: UInt16?
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            if let url = mouse.profile?.modelURL {
                MouseModelView(
                    url: url, controls: mouse.controls, selection: selection, held: mouse.held, turning: Set(mouse.turning.keys)
                ) { selection = $0 }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .showsPressesOnly()
            }
            List(selection: $selection) {
                ForEach(mouse.controls) { control in
                    ControlRow(control: control, isHeld: mouse.held.contains(control.id)).tag(control.id)
                }
                if mouse.thumbWheelResolution != nil {
                    ThumbWheelRow(isTurning: mouse.turning[.thumb] != nil).tag(Control.thumbWheelRight)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: mouse.profile?.modelURL == nil ? .infinity : 320)
        }
        .toolbar { ScopePicker() }
    }
}

private struct ControlRow: View {
    let control: Control
    let isHeld: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: control.symbol)
                .font(.title3)
                .frame(width: 26)
                .foregroundStyle(isHeld ? .green : .secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(control.name).fontWeight(.medium)
                if control.isChangeable {
                    ControlActionPicker(id: control.id)
                } else {
                    Text("Always works as usual").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct ThumbWheelRow: View {
    let isTurning: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.left.and.right")
                .font(.title3)
                .frame(width: 26)
                .foregroundStyle(isTurning ? .green : .secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("Thumb wheel").fontWeight(.medium)
                Grid(alignment: .leading) {
                    GridRow {
                        Text("Left").foregroundStyle(.secondary)
                        ControlActionPicker(id: Control.thumbWheelLeft, standardTitle: "Scroll left", offersRing: false)
                    }
                    GridRow {
                        Text("Right").foregroundStyle(.secondary)
                        ControlActionPicker(id: Control.thumbWheelRight, standardTitle: "Scroll right", offersRing: false)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct ControlActionPicker: View {
    let id: UInt16
    var standardTitle = "Built-in function"
    /// The ring closes when a button is released, which a wheel cannot do.
    var offersRing = true
    @Environment(AppModel.self) private var model

    var body: some View {
        ActionPicker(
            action: Binding { model.editedAction(for: id) } set: { model.setEditedAction($0, for: id) },
            noneTitle: model.editedApp == nil ? standardTitle : "Same as in all apps",
            offersStandard: model.editedApp != nil,
            offersRing: offersRing
        )
    }
}
