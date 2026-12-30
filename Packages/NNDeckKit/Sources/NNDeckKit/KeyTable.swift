import Foundation

/// Bảng phím dùng chung. Phím ký tự được đổi sang mã phím theo bố cục bàn phím đang dùng trên Mac;
/// mã trong bảng (bố cục ANSI) chỉ là phương án dự phòng.
public enum KeyTable {
    public struct Entry: Sendable {
        public let name: String
        public let code: UInt16
        public let display: String
        public let isCharacter: Bool
    }

    public struct Section: Sendable {
        public let title: String
        public let keys: [Entry]
    }

    private static func chars(_ list: [(String, UInt16)]) -> [Entry] {
        list.map { Entry(name: $0.0, code: $0.1, display: $0.0.uppercased(), isCharacter: true) }
    }
    private static func special(_ list: [(String, UInt16, String)]) -> [Entry] {
        list.map { Entry(name: $0.0, code: $0.1, display: $0.2, isCharacter: false) }
    }

    public static let sections: [Section] = [
        Section(title: "Chữ cái", keys: chars([
            ("a", 0), ("b", 11), ("c", 8), ("d", 2), ("e", 14), ("f", 3), ("g", 5), ("h", 4), ("i", 34), ("j", 38),
            ("k", 40), ("l", 37), ("m", 46), ("n", 45), ("o", 31), ("p", 35), ("q", 12), ("r", 15), ("s", 1),
            ("t", 17), ("u", 32), ("v", 9), ("w", 13), ("x", 7), ("y", 16), ("z", 6)])),
        Section(title: "Số và ký hiệu", keys: chars([
            ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25), ("0", 29),
            ("-", 27), ("=", 24), ("[", 33), ("]", 30), ("\\", 42), (";", 41), ("'", 39), (",", 43), (".", 47),
            ("/", 44), ("`", 50)])),
        Section(title: "Điều hướng", keys: special([
            ("left", 123, "←"), ("right", 124, "→"), ("up", 126, "↑"), ("down", 125, "↓"),
            ("home", 115, "Home"), ("end", 119, "End"), ("pageup", 116, "Page Up"), ("pagedown", 121, "Page Down")])),
        Section(title: "Phím đặc biệt", keys: special([
            ("space", 49, "Space"), ("return", 36, "Return"), ("tab", 48, "Tab"), ("escape", 53, "Esc"),
            ("delete", 51, "⌫"), ("forwarddelete", 117, "⌦"), ("enter", 76, "Enter (số)")])),
        Section(title: "Phím chức năng", keys: special([
            ("f1", 122, "F1"), ("f2", 120, "F2"), ("f3", 99, "F3"), ("f4", 118, "F4"), ("f5", 96, "F5"),
            ("f6", 97, "F6"), ("f7", 98, "F7"), ("f8", 100, "F8"), ("f9", 101, "F9"), ("f10", 109, "F10"),
            ("f11", 103, "F11"), ("f12", 111, "F12"), ("f13", 105, "F13"), ("f14", 107, "F14"), ("f15", 113, "F15"),
            ("f16", 106, "F16"), ("f17", 64, "F17"), ("f18", 79, "F18"), ("f19", 80, "F19")])),
        Section(title: "Bàn phím số", keys: special([
            ("num0", 82, "Num 0"), ("num1", 83, "Num 1"), ("num2", 84, "Num 2"), ("num3", 85, "Num 3"),
            ("num4", 86, "Num 4"), ("num5", 87, "Num 5"), ("num6", 88, "Num 6"), ("num7", 89, "Num 7"),
            ("num8", 91, "Num 8"), ("num9", 92, "Num 9"), ("num.", 65, "Num ."), ("num+", 69, "Num +"),
            ("num-", 78, "Num −"), ("num*", 67, "Num ×"), ("num/", 75, "Num ÷")])),
    ]

    private static let byName: [String: Entry] =
        Dictionary(uniqueKeysWithValues: sections.flatMap(\.keys).map { ($0.name, $0) })
    private static let byCode: [UInt16: Entry] =
        Dictionary(sections.flatMap(\.keys).map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })

    public static func entry(_ name: String) -> Entry? { byName[name.lowercased()] }
    public static func entry(code: UInt16) -> Entry? { byCode[code] }
    public static func display(_ name: String) -> String { entry(name)?.display ?? (name.isEmpty ? "?" : name) }
}
