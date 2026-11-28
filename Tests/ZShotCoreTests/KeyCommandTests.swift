import Testing
import ZShotCore

@Test func keyMapping() {
    #expect(Command.from(keyCode: 53, characters: "\u{1b}", command: false, shift: false) == .escape)
    #expect(Command.from(keyCode: 51, characters: "\u{7f}", command: false, shift: false) == .delete)
    #expect(Command.from(keyCode: 117, characters: "\u{F728}", command: false, shift: false) == .delete)
    #expect(Command.from(keyCode: 36, characters: "\r", command: false, shift: false) == .finish)
    #expect(Command.from(keyCode: 76, characters: "\u{3}", command: false, shift: false) == .finish)
    #expect(Command.from(keyCode: 8, characters: "c", command: true, shift: false) == .finish)
    #expect(Command.from(keyCode: 6, characters: "z", command: true, shift: false) == .undo)
    #expect(Command.from(keyCode: 6, characters: "Z", command: true, shift: true) == .redo)
    #expect(Command.from(keyCode: 3, characters: "f", command: false, shift: false) == .fullDisplay)
    #expect(Command.from(keyCode: 0, characters: "a", command: false, shift: false) == .selectTool(.arrow))
    #expect(Command.from(keyCode: 37, characters: "L", command: false, shift: true) == .selectTool(.line))
    #expect(Command.from(keyCode: 35, characters: "p", command: false, shift: false) == .selectTool(.pen))
    #expect(Command.from(keyCode: 15, characters: "r", command: false, shift: false) == .selectTool(.rectangle))
    #expect(Command.from(keyCode: 31, characters: "o", command: false, shift: false) == .selectTool(.circle))
    #expect(Command.from(keyCode: 17, characters: "t", command: false, shift: false) == .selectTool(.text))
}

@Test func keyMappingFollowsLayoutCharactersNotKeyCodes() {
    // On AZERTY the key with ANSI code 12 (Q) types "a".
    #expect(Command.from(keyCode: 12, characters: "a", command: false, shift: false) == .selectTool(.arrow))
}

@Test func unmappedKeysReturnNil() {
    #expect(Command.from(keyCode: 0, characters: "a", command: true, shift: false) == nil)
    #expect(Command.from(keyCode: 8, characters: "c", command: true, shift: true) == nil)
    #expect(Command.from(keyCode: 7, characters: "x", command: false, shift: false) == nil)
    #expect(Command.from(keyCode: 8, characters: "c", command: false, shift: false) == nil)
    #expect(Command.from(keyCode: 122, characters: nil, command: false, shift: false) == nil)
}

private func typingKey(_ keyCode: UInt16, _ typed: String?, command: Bool = false, shift: Bool = false) -> Input? {
    Input.whileTyping(keyCode: keyCode, typed: typed, characters: typed?.lowercased(), command: command, shift: shift)
}

@Test func whileTypingLettersTypeInsteadOfPickingTools() {
    #expect(typingKey(0, "a") == .typed("a"))
    #expect(typingKey(3, "f") == .typed("f"))
    #expect(typingKey(17, "T", shift: true) == .typed("T"))
    #expect(typingKey(49, " ") == .typed(" "))
    #expect(typingKey(0, "\u{e5}") == .typed("\u{e5}"))
}

@Test func whileTypingEditingKeys() {
    #expect(typingKey(53, "\u{1b}") == .discardText)
    #expect(typingKey(36, "\r") == .commitText)
    #expect(typingKey(36, "\r", shift: true) == .typed("\n"))
    #expect(typingKey(51, "\u{7f}") == .deleteBackward)
    #expect(typingKey(76, "\u{3}") == .command(.finish))
}

@Test func whileTypingCommandShortcutsStillWork() {
    #expect(typingKey(8, "c", command: true) == .command(.finish))
    #expect(typingKey(6, "z", command: true) == .command(.undo))
    #expect(typingKey(6, "Z", command: true, shift: true) == .command(.redo))
    #expect(typingKey(0, "a", command: true) == nil)
}

@Test func whileTypingArrowAndControlKeysTypeNothing() {
    #expect(typingKey(123, "\u{F702}") == nil)
    #expect(typingKey(48, "\t") == nil)
    #expect(typingKey(122, nil) == nil)
}
