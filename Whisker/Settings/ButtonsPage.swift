import SwiftUI

struct ButtonsPage: View {
    let mouse: Mouse
    @State private var selection: UInt16?
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            if let url = mouse.profile?.modelURL {
                MouseModelView(
                    url: url, controls: mouse.controls, selection: selection, held: mouse.held, thumbWheelPosition: mouse.thumbWheelPosition
                ) { selection = $0 }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .showsPressesOnly()
            }
            List(selection: $selection) {
                ForEach(mouse.controls) { control in
                    ControlRow(control: control, isHeld: mouse.held.contains(control.id)).tag(control.id)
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
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: control.symbol)
                .font(.title3)
                .frame(width: 26)
                .foregroundStyle(isHeld ? .green : .secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(control.name).fontWeight(.medium)
                if control.isChangeable {
                    ActionPicker(
                        action: Binding { model.editedAction(for: control.id) } set: { model.setEditedAction($0, for: control.id) },
                        noneTitle: model.editedApp == nil ? "Built-in function" : "Same as in all apps",
                        offersStandard: model.editedApp != nil
                    )
                } else {
                    Text("Always works as usual").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}
