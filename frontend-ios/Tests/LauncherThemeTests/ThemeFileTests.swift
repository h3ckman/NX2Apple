import Foundation
import LauncherTheme
import Testing

/// The two files the Mac and the iPhone app exchange, against frontend-ios/LauncherTheme/Schemas.
@Suite struct ThemeFileTests {
    static let schemas = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("LauncherTheme/Schemas")
    static func data(_ name: String) throws -> Data { try Data(contentsOf: schemas.appendingPathComponent(name)) }
    static func schema() throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: data("theme.schema.json")) as? [String: Any]) }

    static let examples: [(String, ThemeOptions)] = [
        ("theme-from-mac.example.json", ThemeOptions(accent: .palette(.ocean), background: .tinted, icon: .builtIn("DPad"), name: AppName("My games"))),
        ("theme-from-device.example.json", ThemeOptions(accent: .custom(ThemeColor(hex: "#7A3FF2")!), icon: .picture("0123456789abcdef")))
    ]

    @Test func theExamplesFitTheSchemaAndReadBack() throws {
        for (file, options) in Self.examples {
            let data = try Self.data(file)
            #expect(SchemaCheck.problems(try JSONSerialization.jsonObject(with: data), try Self.schema()) == [], "\(file)")
            let read = try ThemeFile.decode(data)
            #expect(read.options == options && read.unreadable == [], "\(file)")
            #expect(String(decoding: try ThemeFile.encode(options), as: UTF8.self) + "\n" == String(decoding: data, as: UTF8.self), "\(file)")
        }
    }

    @Test func everythingTheAppsCanWriteFitsTheSchema() throws {
        let schema = try Self.schema()
        var all: [ThemeOptions] = [ThemeOptions()]
        all += ThemePalette.allCases.map { ThemeOptions(accent: .palette($0)) } + ThemeBackground.allCases.map { ThemeOptions(background: $0) }
        all += ["我的遊戲", "a \"b\" \\ c", "👨‍👩‍👧"].map { ThemeOptions(icon: .standard, name: AppName($0)) }
        for options in all {
            let data = try ThemeFile.encode(options)
            #expect(SchemaCheck.problems(try JSONSerialization.jsonObject(with: data), schema) == [])
            #expect(try ThemeFile.decode(data).options == options)
        }
    }

    /// The checker itself must notice a bad file, or the two tests above prove nothing.
    @Test(arguments: [#"{}"#, #"{"version":2}"#, #"{"version":1,"background":"white"}"#, #"{"version":1,"accent":{"custom":"red"}}"#, #"{"version":1,"accent":{}}"#,
                      #"{"version":1,"icon":{"picture":"../../x"}}"#, #"{"version":1,"name":""}"#, #"{"version":1,"name":7}"#])
    func theSchemaRefusesBadFiles(text: String) throws {
        #expect(SchemaCheck.problems(try JSONSerialization.jsonObject(with: Data(text.utf8)), try Self.schema()) != [])
    }

    @Test func aFieldFromANewerAppIsIgnored() throws {
        let read = try ThemeFile.decode(Data(#"{"version":1,"background":"black","sparkles":true}"#.utf8))
        #expect(read.options == ThemeOptions(background: .black) && read.unreadable == [])
    }

    /// A palette this app does not know, from a newer one, costs that option only, and it is named so the log can say so.
    @Test func anUnreadableOptionIsNamedAndTheRestIsKept() throws {
        let read = try ThemeFile.decode(Data(#"{"version":1,"accent":{"palette":"neon"},"background":"black","icon":{"picture":"../../x"},"name":"a\nb"}"#.utf8))
        #expect(read.options == ThemeOptions(background: .black))
        #expect(read.unreadable == ["accent", "icon", "name"])
    }

    @Test(arguments: ["", "{", "[]", "{}", #"{"version":"1"}"#, #"{"version":0}"#])
    func aDamagedFileIsAnError(text: String) { #expect(throws: ThemeFile.ReadError.damaged) { try ThemeFile.decode(Data(text.utf8)) } }

    @Test func aFileOfALaterVersionIsAnErrorThatSaysWhich() {
        #expect(throws: ThemeFile.ReadError.laterVersion(2)) { try ThemeFile.decode(Data(#"{"version":2,"background":"black"}"#.utf8)) }
    }
}

/// The part of JSON Schema that theme.schema.json uses. An unknown keyword is a problem, so the schema cannot outgrow this check unnoticed.
enum SchemaCheck {
    static func problems(_ value: Any, _ schema: [String: Any], at path: String = "$") -> [String] {
        var found: [String] = []
        for (keyword, rule) in schema {
            switch keyword {
            case "$schema", "title", "description": break
            case "type":
                let ok = switch rule as? String {
                case "object": value is [String: Any]
                case "string": value is String
                case "integer": (value as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == $0.doubleValue.rounded() } ?? false
                default: false
                }
                if !ok { found.append("\(path): not \(rule)") }
            case "required":
                for key in rule as? [String] ?? [] where (value as? [String: Any])?[key] == nil { found.append("\(path).\(key): missing") }
            case "properties":
                for (key, sub) in rule as? [String: [String: Any]] ?? [:] {
                    if let inner = (value as? [String: Any])?[key] { found += problems(inner, sub, at: "\(path).\(key)") }
                }
            case "const": if (value as? NSNumber) != (rule as? NSNumber) { found.append("\(path): not \(rule)") }
            case "enum": if !(rule as? [String] ?? []).contains(value as? String ?? "") { found.append("\(path): not one of \(rule)") }
            case "minLength": if (value as? String ?? "").unicodeScalars.count < (rule as? Int ?? 0) { found.append("\(path): too short") }
            case "pattern": if (value as? String)?.range(of: rule as? String ?? "", options: .regularExpression) == nil { found.append("\(path): does not match") }
            case "oneOf":
                let fitting = (rule as? [[String: Any]] ?? []).filter { problems(value, $0, at: path).isEmpty }
                if fitting.count != 1 { found.append("\(path): fits \(fitting.count) of the choices") }
            default: found.append("\(path): the check does not know \(keyword)")
            }
        }
        return found
    }
}
