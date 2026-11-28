extension Command {
    /// Maps a key press in Screenshot mode. `characters` is `charactersIgnoringModifiers`, so letters follow the keyboard layout.
    public static func from(keyCode: UInt16, characters: String?, command: Bool, shift: Bool) -> Command? {
        switch keyCode {
        case 53: return .escape
        case 36, 76: return .finish
        case 51, 117: return .delete
        default: break
        }
        guard let key = characters?.lowercased(), key.count == 1 else { return nil }
        if command {
            switch key {
            case "c": return shift ? nil : .finish
            case "z": return shift ? .redo : .undo
            default: return nil
            }
        }
        switch key {
        case "f": return .fullDisplay
        case "a": return .selectTool(.arrow)
        case "l": return .selectTool(.line)
        case "p": return .selectTool(.pen)
        case "r": return .selectTool(.rectangle)
        case "o": return .selectTool(.circle)
        case "t": return .selectTool(.text)
        default: return nil
        }
    }
}

extension Input {
    /// Maps a key press while a text is being typed. Keys type, so letters never switch Tools; Command shortcuts still work.
    /// `typed` is `characters`, which carries Shift and Option; `characters` is `charactersIgnoringModifiers`, as in `Command.from`.
    public static func whileTyping(keyCode: UInt16, typed: String?, characters: String?, command: Bool, shift: Bool) -> Input? {
        switch keyCode {
        case 53: return .discardText
        case 36: return shift ? .typed("\n") : .commitText
        case 76: return .command(.finish)
        case 51: return .deleteBackward
        default: break
        }
        if command {
            return Command.from(keyCode: keyCode, characters: characters, command: true, shift: shift).map { Input.command($0) }
        }
        guard let typed, !typed.isEmpty, typed.unicodeScalars.allSatisfy(isTypeable) else { return nil }
        return .typed(typed)
    }

    /// Control characters and the private-use characters AppKit sends for arrow and function keys type nothing.
    private static func isTypeable(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
    }
}
