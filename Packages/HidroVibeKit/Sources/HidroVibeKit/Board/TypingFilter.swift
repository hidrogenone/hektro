/// Does a key press count as the user typing into a console?
/// Shortcuts, Esc, arrows and function keys must not dismiss a pending resume offer.
public enum TypingFilter {
    public static func isTyping(characters: String?, command: Bool, control: Bool) -> Bool {
        guard !command, !control, let characters, !characters.isEmpty else { return false }
        return characters.unicodeScalars.contains { scalar in
            let value = scalar.value
            if value == 0x0D || value == 0x7F { return true }            // Return, Backspace
            if value == 0x03 { return true }                             // keypad Enter (fn+Return): SwiftTerm sends Return
            if value < 0x20 { return false }                             // Esc and other controls
            if (0xF700...0xF8FF).contains(value) { return false }        // AppKit arrow/function keys
            return true
        }
    }
}
