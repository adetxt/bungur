// The actions Bungur offers in Shortcuts. Apple reads them only from Swift, so this file and nothing else is
// in Swift. Each one asks for permission and hands a JSON request to the app, as AppleScript does.
import AppIntents
import AppKit

public typealias Ask = @convention(c) (UnsafePointer<CChar>, @escaping @convention(block) (UnsafePointer<CChar>) -> Void) -> Void
public typealias Look = @convention(c) () -> UnsafePointer<CChar>

nonisolated(unsafe) private var ask: Ask?
nonisolated(unsafe) private var look: Look?

/// Called by `native/mac.m` once it has loaded this library.
@_cdecl("bungur_shortcuts_attach")
public func attach(_ request: Ask, _ read: Look) {
    ask = request
    look = read
}

enum Refusal: Error, CustomLocalizedStringResourceConvertible {
    case notReady, notAllowed, gone, other(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "Bungur isn't ready yet."
        case .notAllowed: "Bungur doesn't allow Shortcuts."
        case .gone: "The terminal no longer exists."
        case .other(let why): "\(why)"
        }
    }
}

typealias Fields = [String: Any]

private func fields(_ json: String) -> Fields {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? Fields ?? [:]
}

@MainActor private func state() -> Fields { look.map { fields(String(cString: $0())) } ?? [:] }

@MainActor private func list(_ kind: String) -> [Fields] { state()[kind] as? [Fields] ?? [] }

/// Follows `macos-shortcuts`. "Allow" is remembered; a refusal is asked again next time.
@MainActor private func mayRun() -> Bool {
    switch state()["shortcuts"] as? String {
    case "allow": return true
    case "deny": return false
    default: break
    }
    let key = "ShortcutsAllowed"
    if UserDefaults.standard.bool(forKey: key) { return true }
    let alert = NSAlert()
    alert.messageText = "Allow Shortcuts to interact with Bungur?"
    alert.addButton(withTitle: "Allow")
    alert.addButton(withTitle: "Don't Allow")
    guard alert.runModal() == .alertFirstButtonReturn else { return false }
    UserDefaults.standard.set(true, forKey: key)
    return true
}

@MainActor private func run(_ command: String, _ more: Fields = [:]) async throws -> Fields {
    guard let ask else { throw Refusal.notReady }
    guard mayRun() else { throw Refusal.notAllowed }
    let body = more.merging(["cmd": command]) { mine, _ in mine }
    let text = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    let answer = await withCheckedContinuation { next in
        ask(text) { next.resume(returning: String(cString: $0)) }
    }
    let out = fields(answer)
    if out["ok"] as? Bool == true { return out }
    let why = out["error"] as? String ?? "Bungur did not answer."
    throw why.contains("no longer available") ? Refusal.gone : Refusal.other(why)
}

// MARK: Terminals

struct TerminalEntity: AppEntity {
    let id: String
    @Property(title: "Title") var title: String
    @Property(title: "Working Directory") var folder: String?
    @Property(title: "PID") var pid: Int?
    @Property(title: "TTY") var tty: String?
    @Property(title: "Kind") var kind: Kind

    enum Kind: String, AppEnum {
        case normal, quick
        static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Terminal Kind")
        static let caseDisplayRepresentations: [Kind: DisplayRepresentation] = [.normal: "Normal", .quick: "Quick"]
    }

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Terminal")
    static let defaultQuery = TerminalQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ f: Fields) {
        id = f["id"] as? String ?? ""
        let own = f["override"] as? String ?? ""
        title = own.isEmpty ? f["title"] as? String ?? "" : own
        folder = f["cwd"] as? String
        pid = f["pid"] as? Int
        tty = f["tty"] as? String
        kind = f["kind"] as? String == "quick" ? .quick : .normal
    }
}

@MainActor private func terminal(_ id: Any?) -> TerminalEntity? {
    guard let id = id as? String else { return nil }
    return list("terminals").first { $0["id"] as? String == id }.map(TerminalEntity.init)
}

struct TerminalQuery: EntityStringQuery, EnumerableEntityQuery {
    @MainActor func allEntities() async throws -> [TerminalEntity] { list("terminals").map(TerminalEntity.init) }
    @MainActor func suggestedEntities() async throws -> [TerminalEntity] { try await allEntities() }
    @MainActor func entities(for ids: [String]) async throws -> [TerminalEntity] { ids.compactMap { terminal($0) } }
    @MainActor func entities(matching text: String) async throws -> [TerminalEntity] {
        try await allEntities().filter { $0.title.localizedCaseInsensitiveContains(text) }
    }
}

enum Place: String, AppEnum {
    case tab, window, left, right, up, down
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Terminal Location")
    static let caseDisplayRepresentations: [Place: DisplayRepresentation] = [
        .tab: "Tab", .window: "Window", .left: "Split Left", .right: "Split Right", .up: "Split Up", .down: "Split Down",
    ]
}

struct NewTerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "New Terminal"
    static let description = IntentDescription("Create a new terminal.")
    @Parameter(title: "Location", description: "Where the terminal opens.", default: .window) var place: Place
    @Parameter(title: "Command", description: "A command to run in your shell.") var command: String?
    @Parameter(title: "Working Directory", description: "The folder to start in.", supportedContentTypes: [.folder]) var folder: IntentFile?
    @Parameter(title: "Environment Variables", description: "Variables, each as `KEY=VALUE`.", default: []) var variables: [String]
    @Parameter(title: "Parent Terminal", description: "The terminal to split, or whose window gets the tab.") var parent: TerminalEntity?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<TerminalEntity?> {
        var config: Fields = ["environment": variables.filter { $0.contains("=") }]
        // Typed into the login shell, so that its PATH applies.
        if let command, !command.isEmpty { config["initialInput"] = "\(command); exit\n" }
        if let url = folder?.fileURL { config["workingDirectory"] = (url.hasDirectoryPath ? url : url.deletingLastPathComponent()).path }
        var body: Fields = ["config": config]
        let made: Fields
        switch place {
        case .window: made = try await run("new_window", body)
        case .tab:
            if let window = list("terminals").first(where: { $0["id"] as? String == parent?.id })?["window"] { body["window"] = window }
            made = try await run("new_tab", body)
        default:
            let front = list("windows").first?["selected"] as? String
            guard let target = parent?.id ?? list("tabs").first(where: { $0["id"] as? String == front })?["focused"] as? String else { throw Refusal.gone }
            body["terminal"] = target
            body["direction"] = place.rawValue
            made = try await run("split", body)
        }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        return .result(value: terminal(made["terminal"]))
    }
}

struct CloseTerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "Close Terminal"
    static let description = IntentDescription("Close an existing terminal.")
    @Parameter(title: "Terminal", description: "The terminal to close.") var target: TerminalEntity
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await run("close", ["terminal": target.id])
        return .result()
    }
}

struct FocusTerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "Focus Terminal"
    static let description = IntentDescription("Move focus to an existing terminal.")
    @Parameter(title: "Terminal", description: "The terminal to focus.") var target: TerminalEntity
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await run("focus", ["terminal": target.id])
        return .result()
    }
}

struct QuickTerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "Open the Quick Terminal"
    static let description = IntentDescription("Open the quick terminal. Does nothing when it is already open.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[TerminalEntity]> {
        let made = try await run("quick_terminal")
        return .result(value: terminal(made["terminal"]).map { [$0] } ?? [])
    }
}

// MARK: Actions

/// A line of the command palette for one terminal; the identifier is `terminal:action`.
struct CommandEntity: AppEntity {
    let id: String
    @Property(title: "Title") var title: String
    @Property(title: "Description") var detail: String
    @Property(title: "Action") var action: String
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Command Palette Command")
    static let defaultQuery = CommandQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(detail)") }

    init(_ f: Fields, _ terminal: String) {
        let name = f["action"] as? String ?? ""
        id = "\(terminal):\(name)"
        title = f["title"] as? String ?? ""
        detail = f["description"] as? String ?? ""
        action = name
    }
}

struct CommandQuery: EntityQuery {
    @IntentParameterDependency<CommandPaletteIntent>(\.$target) var chosen

    @MainActor private func all(_ terminal: String) async throws -> [CommandEntity] {
        (try await run("commands")["commands"] as? [Fields] ?? []).map { CommandEntity($0, terminal) }
    }
    @MainActor func entities(for ids: [String]) async throws -> [CommandEntity] {
        var out: [CommandEntity] = []
        for id in ids {
            let terminal = String(id.prefix { $0 != ":" })
            out += try await all(terminal).filter { $0.id == id }
        }
        return out
    }
    @MainActor func suggestedEntities() async throws -> [CommandEntity] {
        guard let target = chosen?.target else { return [] }
        return try await all(target.id)
    }
}

struct CommandPaletteIntent: AppIntent {
    static let title: LocalizedStringResource = "Invoke Command Palette Action"
    @Parameter(title: "Terminal", description: "The terminal to run the command in.") var target: TerminalEntity
    @Parameter(title: "Command", description: "The command to run.", optionsProvider: CommandQuery()) var command: CommandEntity
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: try await run("perform_action", ["terminal": target.id, "action": command.action])["result"] as? Bool ?? false)
    }
}

struct KeybindIntent: AppIntent {
    static let title: LocalizedStringResource = "Invoke a Keybind Action"
    @Parameter(title: "Terminal", description: "The terminal to do it in.") var target: TerminalEntity
    @Parameter(title: "Action", description: "Any action a key can be bound to in the config file.") var action: String
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: try await run("perform_action", ["terminal": target.id, "action": action])["result"] as? Bool ?? false)
    }
}

enum Detail: String, AppEnum {
    case title, workingDirectory, allContents, selectedText, visibleText
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Terminal Detail")
    static let caseDisplayRepresentations: [Detail: DisplayRepresentation] = [
        .title: "Title", .workingDirectory: "Working Directory", .allContents: "Full Contents",
        .selectedText: "Selected Text", .visibleText: "Visible Text",
    ]
}

struct GetTerminalDetailsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Details of Terminal"
    @Parameter(title: "Detail", description: "What to read.") var detail: Detail
    @Parameter(title: "Terminal", description: "The terminal to read it from.") var target: TerminalEntity
    static var parameterSummary: some ParameterSummary { Summary("Get \(\.$detail) from \(\.$target)") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String?> {
        .result(value: try await run("details", ["terminal": target.id, "detail": detail.rawValue])["text"] as? String)
    }
}

// MARK: Input

enum Modifier: String, AppEnum {
    case shift, control, option, command
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Modifier Key")
    static let caseDisplayRepresentations: [Modifier: DisplayRepresentation] = [
        .shift: "Shift", .control: "Control", .option: "Option", .command: "Command",
    ]
}

enum Press: String, AppEnum {
    case press, release
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Event Type")
    static let caseDisplayRepresentations: [Press: DisplayRepresentation] = [.press: "Press", .release: "Release"]
}

enum Button: String, AppEnum {
    case left, right, middle
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Mouse Button")
    static let caseDisplayRepresentations: [Button: DisplayRepresentation] = [.left: "Left", .right: "Right", .middle: "Middle"]
}

enum Momentum: String, AppEnum {
    case none, began, changed, ended, cancelled, mayBegin = "may_begin", stationary
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Scroll Momentum")
    static let caseDisplayRepresentations: [Momentum: DisplayRepresentation] = [
        .none: "None", .began: "Began", .changed: "Changed", .ended: "Ended", .cancelled: "Cancelled",
        .mayBegin: "May Begin", .stationary: "Stationary",
    ]
}

enum KeyName: String, AppEnum {
    case a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z
    case zero = "0", one = "1", two = "2", three = "3", four = "4", five = "5", six = "6", seven = "7", eight = "8", nine = "9"
    case enter, tab, space, escape, backspace, delete, insert, home, end
    case pageUp = "page_up", pageDown = "page_down", up, down, left, right
    case minus, equal, comma, period, slash, backslash, semicolon, quote, backquote
    case bracketLeft = "bracket_left", bracketRight = "bracket_right"
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Key")
    static let caseDisplayRepresentations: [KeyName: DisplayRepresentation] = [
        .a: "A", .b: "B", .c: "C", .d: "D", .e: "E", .f: "F", .g: "G", .h: "H", .i: "I", .j: "J", .k: "K", .l: "L", .m: "M",
        .n: "N", .o: "O", .p: "P", .q: "Q", .r: "R", .s: "S", .t: "T", .u: "U", .v: "V", .w: "W", .x: "X", .y: "Y", .z: "Z",
        .zero: "0", .one: "1", .two: "2", .three: "3", .four: "4", .five: "5", .six: "6", .seven: "7", .eight: "8", .nine: "9",
        .enter: "Enter", .tab: "Tab", .space: "Space", .escape: "Escape", .backspace: "Backspace", .delete: "Delete",
        .insert: "Insert", .home: "Home", .end: "End", .pageUp: "Page Up", .pageDown: "Page Down", .up: "Arrow Up",
        .down: "Arrow Down", .left: "Arrow Left", .right: "Arrow Right", .minus: "Minus", .equal: "Equal", .comma: "Comma",
        .period: "Period", .slash: "Slash", .backslash: "Backslash", .semicolon: "Semicolon", .quote: "Quote",
        .backquote: "Backquote", .bracketLeft: "Left Bracket", .bracketRight: "Right Bracket", .f1: "F1", .f2: "F2", .f3: "F3",
        .f4: "F4", .f5: "F5", .f6: "F6", .f7: "F7", .f8: "F8", .f9: "F9", .f10: "F10", .f11: "F11", .f12: "F12",
    ]
}

private func joined(_ held: [Modifier]) -> String { held.map(\.rawValue).joined(separator: ",") }

struct InputTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Input Text to Terminal"
    @Parameter(title: "Text", description: "The text. It arrives the way a paste does.",
               inputOptions: String.IntentInputOptions(capitalizationType: .none, multiline: true, autocorrect: false, smartQuotes: false, smartDashes: false))
    var text: String
    @Parameter(title: "Terminal", description: "The terminal it goes to.") var target: TerminalEntity
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await run("input_text", ["terminal": target.id, "text": text])
        return .result()
    }
}

struct KeyEventIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Keyboard Event to Terminal"
    static let description = IntentDescription("Send one key. To type text, use Input Text instead.")
    @Parameter(title: "Key", description: "The key to send.", default: .enter) var key: KeyName
    @Parameter(title: "Modifier(s)", description: "The modifiers held with it.", default: []) var held: [Modifier]
    @Parameter(title: "Event Type", description: "A key press or release.", default: .press) var press: Press
    @Parameter(title: "Terminal", description: "The terminal it goes to.") var target: TerminalEntity
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await run("send_key", ["terminal": target.id, "key": key.rawValue, "action": press.rawValue, "modifiers": joined(held)])
        return .result()
    }
}

struct MouseButtonIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Mouse Button Event to Terminal"
    @Parameter(title: "Button", description: "The mouse button.", default: .left) var button: Button
    @Parameter(title: "Action", description: "Whether to press or release it.", default: .press) var press: Press
    @Parameter(title: "Modifier(s)", description: "The modifiers held with it.", default: []) var held: [Modifier]
    @Parameter(title: "Terminal", description: "The terminal it goes to.") var target: TerminalEntity
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await run("send_mouse_button", ["terminal": target.id, "button": button.rawValue, "action": press.rawValue, "modifiers": joined(held)])
        return .result()
    }
}

struct MousePositionIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Mouse Position Event to Terminal"
    static let description = IntentDescription("Move the mouse in a terminal, for programs that follow it.")
    @Parameter(title: "X Position", description: "How far from the left.", default: 0) var x: Double
    @Parameter(title: "Y Position", description: "How far from the top.", default: 0) var y: Double
    @Parameter(title: "Modifier(s)", description: "The modifiers held with it.", default: []) var held: [Modifier]
    @Parameter(title: "Terminal", description: "The terminal it goes to.") var target: TerminalEntity
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await run("send_mouse_position", ["terminal": target.id, "x": x, "y": y, "modifiers": joined(held)])
        return .result()
    }
}

struct MouseScrollIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Mouse Scroll Event to Terminal"
    static let description = IntentDescription("Scroll in a terminal.")
    @Parameter(title: "X Scroll Delta", description: "The amount sideways.", default: 0) var x: Double
    @Parameter(title: "Y Scroll Delta", description: "The amount up.", default: 0) var y: Double
    @Parameter(title: "High Precision", description: "The amounts are points, as from a trackpad.", default: false) var precision: Bool
    @Parameter(title: "Momentum Phase", description: "The phase of a scroll that runs on by itself.", default: Momentum.none) var momentum: Momentum
    @Parameter(title: "Terminal", description: "The terminal it goes to.") var target: TerminalEntity
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await run("send_mouse_scroll", ["terminal": target.id, "x": x, "y": y, "precision": precision, "momentum": momentum.rawValue])
        return .result()
    }
}
