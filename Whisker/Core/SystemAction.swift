import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

enum SystemAction: String, Codable, CaseIterable, Identifiable {
    case missionControl, appExpose, showDesktop, apps, desktopLeft, desktopRight, spotlight, lockScreen
    case screenshotArea, screenshotTools
    case playPause, nextTrack, previousTrack, mute, volumeUp, volumeDown, brightnessUp, brightnessDown
    case copy, paste, cut, undo, redo, selectAll, emoji
    case back, forward, middleClick, closeWindow, newTab, reopenTab, previousTab, nextTab, zoomIn, zoomOut

    enum Category: String, CaseIterable {
        case system = "System", media = "Media", editing = "Editing", browsing = "Windows and browsing"
    }

    enum Effect {
        case app(String)
        case key(Int, CGEventFlags)
        /// Finds the key that types this letter, because its position depends on the keyboard layout.
        case letter(Character, CGEventFlags)
        case media(Int32)
        case click(CGMouseButton)
        case showDesktop
    }

    var id: Self { self }
    var title: String { info.title }
    var symbol: String { info.symbol }
    var category: Category { info.category }
    var effect: Effect { info.effect }

    private var info: (title: String, symbol: String, category: Category, effect: Effect) {
        // macOS expects these flags on arrow keys, as if they came from a real keyboard.
        let arrow: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
        return switch self {
        case .missionControl: ("Mission Control", "rectangle.3.group", .system, .app("/System/Applications/Mission Control.app"))
        case .appExpose: ("App Exposé", "macwindow.on.rectangle", .system, .key(kVK_DownArrow, arrow))
        case .showDesktop: ("Show Desktop", "menubar.dock.rectangle", .system, .showDesktop)
        case .apps: ("Apps", "square.grid.3x3", .system, .app("/System/Applications/Apps.app"))
        case .desktopLeft: ("Desktop Left", "arrow.left.square", .system, .key(kVK_LeftArrow, arrow))
        case .desktopRight: ("Desktop Right", "arrow.right.square", .system, .key(kVK_RightArrow, arrow))
        case .spotlight: ("Spotlight", "magnifyingglass", .system, .key(kVK_Space, .maskCommand))
        case .lockScreen: ("Lock Screen", "lock.fill", .system, .letter("q", [.maskControl, .maskCommand]))
        case .screenshotArea: ("Screenshot Area", "camera.viewfinder", .system, .key(kVK_ANSI_4, [.maskShift, .maskCommand]))
        case .screenshotTools: ("Screenshot Tools", "camera.badge.ellipsis", .system, .key(kVK_ANSI_5, [.maskShift, .maskCommand]))
        case .playPause: ("Play/Pause", "playpause.fill", .media, .media(NX_KEYTYPE_PLAY))
        case .nextTrack: ("Next Track", "forward.end.fill", .media, .media(NX_KEYTYPE_NEXT))
        case .previousTrack: ("Previous Track", "backward.end.fill", .media, .media(NX_KEYTYPE_PREVIOUS))
        case .mute: ("Mute", "speaker.slash.fill", .media, .media(NX_KEYTYPE_MUTE))
        case .volumeUp: ("Volume Up", "speaker.wave.3.fill", .media, .media(NX_KEYTYPE_SOUND_UP))
        case .volumeDown: ("Volume Down", "speaker.wave.1.fill", .media, .media(NX_KEYTYPE_SOUND_DOWN))
        case .brightnessUp: ("Brightness Up", "sun.max.fill", .media, .media(NX_KEYTYPE_BRIGHTNESS_UP))
        case .brightnessDown: ("Brightness Down", "sun.min.fill", .media, .media(NX_KEYTYPE_BRIGHTNESS_DOWN))
        case .copy: ("Copy", "doc.on.doc", .editing, .letter("c", .maskCommand))
        case .paste: ("Paste", "doc.on.clipboard", .editing, .letter("v", .maskCommand))
        case .cut: ("Cut", "scissors", .editing, .letter("x", .maskCommand))
        case .undo: ("Undo", "arrow.uturn.backward", .editing, .letter("z", .maskCommand))
        case .redo: ("Redo", "arrow.uturn.forward", .editing, .letter("z", [.maskShift, .maskCommand]))
        case .selectAll: ("Select All", "selection.pin.in.out", .editing, .letter("a", .maskCommand))
        case .emoji: ("Emoji", "face.smiling", .editing, .key(kVK_Space, [.maskControl, .maskCommand]))
        case .back: ("Back", "chevron.backward", .browsing, .click(CGMouseButton(rawValue: 3)!))
        case .forward: ("Forward", "chevron.forward", .browsing, .click(CGMouseButton(rawValue: 4)!))
        case .middleClick: ("Middle Click", "computermouse", .browsing, .click(.center))
        case .closeWindow: ("Close Window", "xmark.square", .browsing, .letter("w", .maskCommand))
        case .newTab: ("New Tab", "plus.square.on.square", .browsing, .letter("t", .maskCommand))
        case .previousTab: ("Previous Tab", "arrow.left.to.line", .browsing, .key(kVK_Tab, [.maskControl, .maskShift]))
        case .nextTab: ("Next Tab", "arrow.right.to.line", .browsing, .key(kVK_Tab, .maskControl))
        // The number pad has these keys in the same place on every layout.
        case .zoomIn: ("Zoom In", "plus.magnifyingglass", .browsing, .key(kVK_ANSI_KeypadPlus, [.maskCommand, .maskNumericPad]))
        case .zoomOut: ("Zoom Out", "minus.magnifyingglass", .browsing, .key(kVK_ANSI_KeypadMinus, [.maskCommand, .maskNumericPad]))
        case .reopenTab: ("Reopen Tab", "arrow.counterclockwise", .browsing, .letter("t", [.maskShift, .maskCommand]))
        }
    }
}
