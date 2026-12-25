import AppKit
import Carbon.HIToolbox

/// Sends keys and clicks. All of it needs the Accessibility permission.
enum Synthetic {
    static func press(_ key: CGKeyCode, _ flags: CGEventFlags) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    static func pressMedia(_ key: Int32) {
        for state in [0xA, 0xB] {  // key down, key up
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state) << 8),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                data1: Int(key) << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    static func click(_ button: CGMouseButton) {
        guard let position = CGEvent(source: nil)?.location else { return }
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: position, mouseButton: button)?
                .post(tap: .cghidEventTap)
        }
    }

    /// Positive is to the right. Generated events skip the "natural scrolling" setting, so it is applied here.
    static func scrollSideways(_ lines: Int) {
        let isNatural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: Int32(isNatural ? lines : -lines), wheel3: 0)?
            .post(tap: .cghidEventTap)
    }

    static func type(_ text: String) {
        // One event carries at most 20 UTF-16 units. Characters are never split.
        var chunk = ""
        func flush() {
            let units = Array(chunk.utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.flags = []
                event?.post(tap: .cghidEventTap)
            }
            chunk = ""
        }
        for character in text {
            if chunk.utf16.count + character.utf16.count > 20 { flush() }
            chunk.append(character)
        }
        if !chunk.isEmpty { flush() }
    }

    /// On a German keyboard, for example, Z and Y are swapped.
    static func keyCode(for letter: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            return (0..<CGKeyCode(128)).first { code in
                var deadKeys: UInt32 = 0, length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &characters)
                return String(utf16CodeUnits: characters, count: length) == String(letter)
            }
        }
    }

    /// shortcut: private Dock call, as macOS has no public one; replace it if a macOS update breaks it.
    static func showDesktop() {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return }
        typealias Send = @convention(c) (CFString, Int32) -> Void
        unsafeBitCast(symbol, to: Send.self)("com.apple.showdesktop.awake" as CFString, 0)
    }
}

extension SystemAction {
    func perform() {
        switch effect {
        case .app(let path): NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init())
        case .key(let code, let flags): Synthetic.press(CGKeyCode(code), flags)
        case .letter(let letter, let flags): if let code = Synthetic.keyCode(for: letter) { Synthetic.press(code, flags) }
        case .media(let key): Synthetic.pressMedia(key)
        case .click(let button): Synthetic.click(button)
        case .showDesktop: Synthetic.showDesktop()
        }
    }
}
