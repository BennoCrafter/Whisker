import SwiftUI

/// A white symbol on a coloured tile.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size = 24.0

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size / 2, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size / 4))
    }
}

struct AppIcon: View {
    let bundleID: String
    var size = 32.0

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "questionmark.app.dashed").font(.system(size: size * 0.8)).frame(width: size, height: size)
        }
    }
}

/// A button that shows the current choice and opens a list in a popover.
struct Dropdown<Icon: View, Content: View>: View {
    let title: String
    /// Toolbars already draw a background.
    var hasBackground = true
    @ViewBuilder let icon: Icon
    @ViewBuilder let content: Content
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 8) {
                icon
                Text(title).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 5)
            .background(.quaternary.opacity(hasBackground ? 0.7 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { content }
    }
}

/// One choice in a dropdown. Choosing it closes the dropdown.
struct DropdownRow<Icon: View>: View {
    let title: String
    var isCurrent = false
    var isHighlighted = false
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @State private var isHovered = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss(); action() } label: {
            HStack(spacing: 10) {
                icon
                Text(title).lineLimit(1)
                Spacer(minLength: 12)
                if isCurrent { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.quaternary.opacity(isHovered || isHighlighted ? 1 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
