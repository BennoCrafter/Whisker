import SwiftUI

/// The ring itself. The settings window shows the same view as a preview.
struct RingView: View {
    let items: [RingItem]
    let geometry: RingGeometry
    let selection: RingSelection?
    var showsTitle = true
    let onPick: (RingSelection) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            ForEach(items) { item in
                let index = items.firstIndex(of: item) ?? 0
                RingBubble(
                    item: item, size: geometry.layout.itemSize, isSelected: selection?.item == index,
                    isDimmed: selection?.child != nil && selection?.item != index
                ) { onPick(RingSelection(item: index)) }
                .offset(offset(geometry.angle(of: index), geometry.radius))
            }
            if let selection, items.indices.contains(selection.item) {
                let folder = items[selection.item]
                ForEach(folder.children) { child in
                    let index = folder.children.firstIndex(of: child) ?? 0
                    RingBubble(item: child, size: geometry.childSize, isSelected: selection.child == index, isDimmed: false) {
                        onPick(RingSelection(item: selection.item, child: index))
                    }
                    .offset(offset(geometry.angle(of: index, in: selection.item), geometry.childRadius))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if showsTitle {
                    Text(model.title(of: selection.child.map { folder.children[$0] } ?? folder))
                        .font(.callout.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(8)
                        .frame(width: max(80, 2 * geometry.radius - geometry.layout.itemSize - 24))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(width: geometry.size, height: geometry.size)
        .animation(.spring(duration: 0.18), value: selection)
    }

    private func offset(_ angle: Double, _ radius: Double) -> CGSize {
        CGSize(width: sin(angle) * radius, height: -cos(angle) * radius)
    }
}

struct RingOverlay: View {
    let ring: RingController
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RingView(items: ring.items, geometry: ring.geometry, selection: ring.selection) {
            ring.select($0)
            ring.pick()
        }
        .scaleEffect(isShown || reduceMotion ? 1 : 0.5)
        .opacity(isShown ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.22, bounce: 0.25)) { isShown = true } }
    }
}

private struct RingBubble: View {
    let item: RingItem
    let size: Double
    let isSelected: Bool
    let isDimmed: Bool
    let onPick: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(action: onPick) {
            ActionIcon(action: item.action, symbol: model.symbol(of: item), size: size * 0.38)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(isSelected ? .regular.tint(.accentColor) : .regular, in: .circle)
        .overlay(alignment: .bottomTrailing) {
            if item.isFolder {
                Image(systemName: "ellipsis.circle.fill").font(.system(size: size * 0.24)).foregroundStyle(.secondary)
            }
        }
        .scaleEffect(isSelected ? 1.12 : 1)
        .opacity(isDimmed ? 0.45 : 1)
        .accessibilityLabel(model.title(of: item))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Shows the real icon for apps and files, and a symbol for everything else.
struct ActionIcon: View {
    let action: Action
    let symbol: String
    let size: Double

    var body: some View {
        if case .openFile(let path) = action, symbol.isEmpty {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().scaledToFit().frame(width: size * 1.6, height: size * 1.6)
        } else {
            Image(systemName: symbol.isEmpty ? "questionmark" : symbol).font(.system(size: size, weight: .medium))
        }
    }
}
