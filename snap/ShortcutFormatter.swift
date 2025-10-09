import AppKit

struct ShortcutComponents: Sendable {
    let keyCode: UInt16
    let modifiers: UInt
}

enum ShortcutFormatter {
    private static let modifierMap: [(symbol: String, flag: UInt)] = [
        ("⌘", NSEvent.ModifierFlags.command.rawValue),
        ("⇧", NSEvent.ModifierFlags.shift.rawValue),
        ("⌥", NSEvent.ModifierFlags.option.rawValue),
        ("⌃", NSEvent.ModifierFlags.control.rawValue)
    ]

    private static let keyCodeToDisplay: [UInt16: String] = [
        0: "A",
        1: "S",
        2: "D",
        3: "F",
        4: "H",
        5: "G",
        6: "Z",
        7: "X",
        8: "C",
        9: "V",
        11: "B",
        12: "Q",
        13: "W",
        14: "E",
        15: "R",
        16: "Y",
        17: "T",
        18: "1",
        19: "2",
        20: "3",
        21: "4",
        22: "6",
        23: "5",
        24: "=",
        25: "9",
        26: "7",
        27: "-",
        28: "8",
        29: "0",
        30: "]",
        31: "O",
        32: "U",
        33: "[",
        34: "I",
        35: "P",
        36: "↩",
        37: "L",
        38: "J",
        39: "'",
        40: "K",
        41: ";",
        42: "\\",
        43: ",",
        44: "/",
        45: "N",
        46: "M",
        47: ".",
        48: "⇥",
        49: "Space",
        50: "`",
        51: "⌫",
        53: "⎋",
        65: ".",
        67: "*",
        69: "+",
        71: "Clear",
        75: "/",
        76: "Enter",
        78: "-",
        81: "=",
        82: "0",
        83: "1",
        84: "2",
        85: "3",
        86: "4",
        87: "5",
        88: "6",
        89: "7",
        91: "8",
        92: "9",
        123: "←",
        124: "→",
        125: "↓",
        126: "↑"
    ]

    private static let displayToKeyCode: [String: UInt16] = {
        var mapping: [String: UInt16] = [:]
        for (keyCode, display) in keyCodeToDisplay {
            mapping[display] = keyCode
            mapping[display.uppercased()] = keyCode
        }
        return mapping
    }()

    static func displayString(for keyCode: UInt16, modifiers: UInt) -> String {
        var components: [String] = []

        for entry in modifierMap where modifiers & entry.flag != 0 {
            components.append(entry.symbol)
        }

        let keyDisplay = keyCodeToDisplay[keyCode] ?? "Key\(keyCode)"
        components.append(keyDisplay)

        return components.joined()
    }

    static func parse(displayString: String) -> ShortcutComponents? {
        guard !displayString.isEmpty else { return nil }

        var remaining = displayString
        var modifiers: UInt = 0

        for entry in modifierMap {
            if remaining.contains(entry.symbol) {
                modifiers |= entry.flag
                remaining = remaining.replacingOccurrences(of: entry.symbol, with: "")
            }
        }

        remaining = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remaining.isEmpty else { return nil }

        let keyCode = displayToKeyCode[remaining] ?? displayToKeyCode[remaining.uppercased()]
        guard let resolvedKeyCode = keyCode else {
            return nil
        }

        return ShortcutComponents(keyCode: resolvedKeyCode, modifiers: modifiers)
    }
}
