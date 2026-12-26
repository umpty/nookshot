import NookshotCore
import Testing

private struct Letters: KeyboardLayout {
  let keys: [UInt16: String]
  func character(for keyCode: UInt16) -> String? { keys[keyCode] }
}

private let american = Letters(keys: [14: "e", 2: "d", 21: "4", 36: "\r"])
private let dvorak = Letters(keys: [14: ".", 2: "e", 21: "4"])
private let commandE = Shortcut(keyCode: 14, character: "e", modifiers: .command)

@Test func shortcutKeepsItsPlaceOnTheLayoutItWasMadeOn() {
  #expect(commandE.keyCode(in: american) == 14)
}

@Test func shortcutFollowsItsLetterToAnotherLayout() {
  #expect(commandE.keyCode(in: dvorak) == 2)
}

@Test func shortcutKeepsItsPlaceWhenNoKeyHasTheLetter() {
  #expect(commandE.keyCode(in: Letters(keys: [:])) == 14)
}

@Test func namedKeyNeverMoves() {
  let commandReturn = Shortcut(keyCode: 36, character: "e", modifiers: .command)
  #expect(commandReturn.keyCode(in: dvorak) == 36)
}

@Test func labelListsModifiersInTheOrderOfTheSystem() {
  let all: Shortcut.Modifiers = [.command, .shift, .option, .control]
  #expect(Shortcut(keyCode: 14, character: "e", modifiers: all).label == "⌃⌥⇧⌘E")
  #expect(Shortcut(keyCode: 49, character: nil, modifiers: .option).label == "⌥Space")
  #expect(Shortcut(keyCode: 200, character: nil, modifiers: .command).label == "⌘Key 200")
}

@Test func keyThatWouldBlockTypingIsNotUsable() {
  #expect(!Shortcut(keyCode: 14, character: "e", modifiers: []).isUsable)
  #expect(!Shortcut(keyCode: 14, character: "e", modifiers: .shift).isUsable)
  #expect(commandE.isUsable)
  #expect(Shortcut(keyCode: 105, character: nil, modifiers: []).isUsable)
}

@Test func standardShortcutsDiffer() {
  let shortcuts = [Action: Shortcut].standard
  #expect(Set(shortcuts.values).count == Action.allCases.count)
}
