import SwiftUI

struct OnboardingView: View {
    private enum Step: Int, CaseIterable {
        case welcome, inputMonitoring, accessibility, mouse, panel, done
    }

    // Stored, because macOS may restart the app after a permission is granted.
    @AppStorage("onboardingStep") private var stepNumber = 0
    @AppStorage("isOnboarded") private var isOnboarded = false
    @State private var hasOpenedRing = false
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    private var step: Step { Step(rawValue: stepNumber) ?? .welcome }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(step)
                .transition(.push(from: .trailing))
            HStack {
                if step != .welcome { Button("Back") { go(-1) } }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(Step.allCases, id: \.self) { item in
                        Circle().fill(item == step ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
                Spacer()
                Button(step == .done ? "Open Settings" : step == .welcome ? "Get Started" : "Continue") {
                    if step == .done { finish() } else { go(1) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(20)
        }
        .frame(width: 580, height: 480)
        .clipped()
        .onAppear { NSApp.activate() }
        .onChange(of: model.ring.items) { hasOpenedRing = true }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            OnboardingPage(
                symbol: "circle.hexagongrid.fill", color: .purple, title: "Welcome to Daumenkino",
                text: "Press the thumb panel on your mouse and a ring of actions opens around the cursor. You can also give the other buttons new jobs and change how the mouse scrolls, moves and vibrates."
            ) {
                if OptionsPlus.isRunning {
                    Label("Logi Options+ is running. Quit it first, because both apps use the same buttons.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        case .inputMonitoring:
            OnboardingPage(
                symbol: "computermouse.fill", color: .blue, title: "Read your mouse",
                text: "macOS calls this permission Input Monitoring, and it covers keyboards too. Daumenkino only opens Logitech mice and Bolt receivers. Nothing leaves your Mac."
            ) { PermissionRow(permission: .inputMonitoring).onboardingCard() }
        case .accessibility:
            OnboardingPage(
                symbol: "keyboard.fill", color: .indigo, title: "Press keys for you",
                text: "Copy, media keys, Lock Screen and your own shortcuts work by pressing keys. macOS needs you to allow that under Accessibility. You can skip it, but those actions won't do anything."
            ) { PermissionRow(permission: .accessibility).onboardingCard() }
        case .mouse:
            OnboardingPage(
                symbol: "dot.radiowaves.left.and.right", color: .green, title: "Connect your mouse",
                text: "Turn it on and connect it with Bluetooth or a Logi Bolt receiver. The MX Master 4 has been tested. Other Logitech mice show the buttons and settings they report."
            ) {
                Group {
                    if let mouse = model.hub.current {
                        Label("\(mouse.name) is connected\(mouse.battery.map { ", battery \($0) %" } ?? "")", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if model.hub.isOpen {
                        HStack { ProgressView().controlSize(.small); Text("Looking for a mouse…") }
                    } else {
                        Text("Input Monitoring is still off, so no mouse can be found.").foregroundStyle(.secondary)
                    }
                }
                .onboardingCard()
            }
        case .panel:
            OnboardingPage(
                symbol: "hand.tap.fill", color: .pink, title: "Try the ring",
                text: "Hold the thumb panel, move to an item and let go. Or tap the panel and click. If you don't want any of it, press Escape."
            ) {
                Group {
                    if hasOpenedRing {
                        Label("It works", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if model.hub.current?.controls.contains(where: { $0.id == Control.hapticPanel }) == false {
                        Text("Your mouse has no thumb panel. You can put the ring on another button in Settings.")
                    } else {
                        Text("Waiting for the thumb panel…").foregroundStyle(.secondary)
                    }
                }
                .onboardingCard()
            }
        case .done:
            OnboardingPage(
                symbol: "checkmark", color: .green, title: "You're set up",
                text: "Daumenkino stays in the menu bar. Open its settings there to change buttons, the ring and everything else."
            ) { LaunchAtLoginToggle().onboardingCard() }
        }
    }

    private func go(_ direction: Int) {
        withAnimation(.spring(duration: 0.35)) { stepNumber = min(max(stepNumber + direction, 0), Step.allCases.count - 1) }
    }

    private func finish() {
        isOnboarded = true
        stepNumber = 0
        openWindow(id: "settings")
        dismissWindow(id: "onboarding")
    }
}

private struct OnboardingPage<Extra: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String
    @ViewBuilder let extra: Extra

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 92, height: 92)
                .background(color.gradient, in: .rect(cornerRadius: 24))
                .shadow(color: color.opacity(0.4), radius: 18, y: 8)
            Text(title).font(.largeTitle.bold())
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            extra
        }
        .padding(.horizontal, 48)
        .padding(.top, 28)
    }
}

private extension View {
    func onboardingCard() -> some View {
        frame(maxWidth: .infinity).padding(14).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14))
    }
}
