import Cocoa
import Carbon.HIToolbox

// MARK: - Theme

enum Theme {
    static let bg        = NSColor(srgbRed: 0.031, green: 0.047, blue: 0.039, alpha: 1)
    static let bgRaised  = NSColor(srgbRed: 0.055, green: 0.078, blue: 0.063, alpha: 1)
    static let mid       = NSColor(srgbRed: 0.54,  green: 0.60,  blue: 0.56,  alpha: 1)
    static let dim       = NSColor(srgbRed: 0.23,  green: 0.29,  blue: 0.24,  alpha: 1)
    static let accent    = NSColor(srgbRed: 1.0,   green: 0.16,  blue: 0.16,  alpha: 1)
    static let accentDim = NSColor(srgbRed: 0.40,  green: 0.07,  blue: 0.07,  alpha: 1)
    static let reticle   = NSColor(srgbRed: 0.16,  green: 0.23,  blue: 0.18,  alpha: 1)

    static func font(_ size: CGFloat, bold: Bool = false) -> NSFont {
        let name = bold ? "Menlo-Bold" : "Menlo"
        return NSFont(name: name, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
}

// MARK: - Settings

struct Settings: Codable {
    var wpm: Int
    var keyCode: UInt32
    var keyMods: UInt32
    var skipWords: Int

    init(wpm: Int = 350, keyCode: UInt32 = UInt32(kVK_ANSI_R), keyMods: UInt32 = UInt32(optionKey), skipWords: Int = 5) {
        self.wpm = wpm
        self.keyCode = keyCode
        self.keyMods = keyMods
        self.skipWords = skipWords
    }

    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/rsvp/config.json")

    static func load() -> Settings {
        guard let data = try? Data(contentsOf: file),
              let s = try? JSONDecoder().decode(Settings.self, from: data)
        else { return Settings() }
        return s
    }

    func save() {
        let dir = Settings.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Settings.file)
    }
}

func hotkeyLabel(code: UInt32, mods: UInt32) -> String {
    var s = ""
    if mods & UInt32(controlKey) != 0 { s += "⌃" }
    if mods & UInt32(optionKey) != 0  { s += "⌥" }
    if mods & UInt32(shiftKey) != 0   { s += "⇧" }
    if mods & UInt32(cmdKey) != 0     { s += "⌘" }
    if let ev = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true) {
        var len = 0, chars = [UniChar](repeating: 0, count: 4)
        ev.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &len, unicodeString: &chars)
        if len > 0 { s += String(utf16CodeUnits: chars, count: len).uppercased() }
    }
    return s
}

// MARK: - Text engine

struct Token { let isCode: Bool; let value: String }

func orp(_ word: String) -> Int {
    if isPath(word) { return 0 }
    let n = word.filter(\.isLetter).count
    if n <= 1 { return 0 }
    if n <= 5 { return 1 }
    if n <= 9 { return 2 }
    if n <= 13 { return 3 }
    return 4
}

func stripMarkdown(_ text: String) -> String {
    var s = text
    for (pat, rep) in [
        ("(?m)^#{1,6}\\s+", ""),
        ("\\*\\*(.+?)\\*\\*", "$1"), ("__(.+?)__", "$1"),
        ("\\*(.+?)\\*", "$1"), ("_(.+?)_", "$1"), ("~~(.+?)~~", "$1"),
        ("`([^`]+)`", "$1"),
        ("\\[([^\\]]+)\\]\\([^)]+\\)", "$1"),
        ("!\\[([^\\]]*)\\]\\([^)]+\\)", "$1"),
        ("(?m)^[\\t ]*[-*+]\\s+", ""),
        ("(?m)^[\\t ]*\\d+\\.\\s+", ""),
        ("(?m)^>\\s*", ""),
    ] as [(String, String)] {
        s = s.replacingOccurrences(of: pat, with: rep, options: .regularExpression)
    }
    return s
}

func isTableLine(_ line: String) -> Bool {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty { return false }
    // Markdown table: starts or ends with |
    if (trimmed.hasPrefix("|") || trimmed.hasSuffix("|")) && trimmed.filter({ $0 == "|" }).count >= 2 { return true }
    // ASCII box-drawing: +---+---+
    if trimmed.hasPrefix("+") && trimmed.hasSuffix("+") && trimmed.contains("-") { return true }
    // Unicode box-drawing: ┌─┬─┐ ├─┼─┤ └─┴─┘ │...│
    let boxChars: Set<Character> = ["┌","┐","└","┘","├","┤","┬","┴","┼","─","│","╔","╗","╚","╝","╠","╣","╦","╩","╬","═","║"]
    if let first = trimmed.first, let last = trimmed.last, boxChars.contains(first) && boxChars.contains(last) { return true }
    // Tab-delimited: 2+ tabs
    if trimmed.filter({ $0 == "\t" }).count >= 2 { return true }
    return false
}

func isCodeLine(_ line: String) -> Bool {
    // Lines indented with 4+ spaces (but not just whitespace)
    let content = line.trimmingCharacters(in: .whitespaces)
    if content.isEmpty { return false }
    let leadingSpaces = line.prefix(while: { $0 == " " }).count
    return leadingSpaces >= 4 || line.hasPrefix("\t")
}

func isStructuredBlock(_ lines: [String], from start: Int) -> (kind: String, end: Int)? {
    // Table block: consecutive table lines
    if isTableLine(lines[start]) {
        var end = start
        while end < lines.count && (isTableLine(lines[end]) || lines[end].trimmingCharacters(in: .whitespaces).isEmpty) {
            end += 1
        }
        let nonEmpty = lines[start..<end].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if nonEmpty.count >= 2 { return ("table", end) }
    }
    // Code block: consecutive indented lines (3+ non-empty)
    if isCodeLine(lines[start]) {
        var end = start
        while end < lines.count && (isCodeLine(lines[end]) || lines[end].trimmingCharacters(in: .whitespaces).isEmpty) {
            end += 1
        }
        // Trim trailing blank lines
        while end > start && lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        let nonEmpty = lines[start..<end].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if nonEmpty.count >= 2 { return ("code", end) }
    }
    return nil
}

func tokenizeProse(_ prose: String) -> [Token] {
    var out = [Token]()
    let lines = prose.components(separatedBy: "\n")
    var i = 0, accum = ""

    while i < lines.count {
        if let block = isStructuredBlock(lines, from: i) {
            // Flush accumulated prose
            for w in stripMarkdown(accum).split(whereSeparator: \.isWhitespace) {
                out.append(Token(isCode: false, value: String(w)))
            }
            accum = ""
            let content = lines[i..<block.end].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(Token(isCode: true, value: content))
            i = block.end
        } else {
            accum += lines[i] + "\n"; i += 1
        }
    }
    for w in stripMarkdown(accum).split(whereSeparator: \.isWhitespace) {
        out.append(Token(isCode: false, value: String(w)))
    }
    return out
}

func tokenize(_ text: String) -> [Token] {
    var out = [Token]()
    let ns = text as NSString
    let re = try! NSRegularExpression(pattern: "```\\w*\\n?([\\s\\S]*?)```")
    var cursor = 0
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        let prose = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
        out.append(contentsOf: tokenizeProse(prose))
        let code = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !code.isEmpty { out.append(Token(isCode: true, value: code)) }
        cursor = m.range.location + m.range.length
    }
    out.append(contentsOf: tokenizeProse(ns.substring(from: cursor)))
    return out
}

func isPath(_ word: String) -> Bool {
    word.contains("/") && word.split(separator: "/").count >= 2
}

func wordDelay(_ word: String, wpm: Int) -> TimeInterval {
    var mult = 1.0
    if isPath(word) { mult *= 3.0 }
    else if word.range(of: "[.!?][\"'\\)\\]]*$", options: .regularExpression) != nil { mult *= 2.5 }
    else if word.range(of: "[,;:][\"'\\)\\]]*$", options: .regularExpression) != nil { mult *= 1.5 }
    if word.filter(\.isLetter).count > 8 { mult *= 1.15 }
    return (60.0 / Double(wpm)) * mult
}

// MARK: - Borderless key window

class Panel: NSWindow {
    override var canBecomeKey: Bool { true }
}

// MARK: - Reader view

class ReaderView: NSView {
    var pre = "", orpChar = "", post = ""
    var statusText: String?
    var hintText = "SPC pause · ←→ skip · ↑↓ speed · ESC exit"
    var wpmText = "350 WPM"
    var counterText = "0 / 0"
    var progress: CGFloat = 0
    var codeBlock: String?

    var onKey: ((UInt16) -> Void)?
    var onScroll: ((CGFloat) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with e: NSEvent) { onKey?(e.keyCode) }
    override func scrollWheel(with e: NSEvent) { onScroll?(e.scrollingDeltaY) }

    private func attrs(_ size: CGFloat, color: NSColor, bold: Bool = false) -> [NSAttributedString.Key: Any] {
        [.font: Theme.font(size, bold: bold), .foregroundColor: color]
    }

    private func drawCentered(_ text: String, y: CGFloat, attrs: [NSAttributedString.Key: Any]) {
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: y), withAttributes: attrs)
    }

    override func draw(_: NSRect) {
        let clip = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        clip.addClip()
        Theme.bg.setFill(); clip.fill()

        if progress > 0 {
            Theme.accentDim.setFill()
            NSRect(x: 0, y: bounds.height - 4, width: bounds.width * progress, height: 4).fill()
        }

        let hud = attrs(11, color: Theme.dim)
        wpmText.draw(at: NSPoint(x: 16, y: bounds.height - 24), withAttributes: hud)
        let cSize = counterText.size(withAttributes: hud)
        counterText.draw(at: NSPoint(x: bounds.width - cSize.width - 16, y: bounds.height - 24), withAttributes: hud)

        let hint = attrs(9, color: Theme.reticle)

        if let code = codeBlock {
            let codeAttrs = attrs(12, color: Theme.mid)
            let rect = NSRect(x: 24, y: 36, width: bounds.width - 48, height: bounds.height - 72)
            Theme.bgRaised.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            code.draw(in: rect.insetBy(dx: 12, dy: 8), withAttributes: codeAttrs)
            drawCentered("press any key to continue", y: 12, attrs: hint)
            return
        }

        let cx = bounds.midX, cy = bounds.midY + 6
        let fullWord = pre + orpChar + post
        var fontSize: CGFloat = 46
        let isLong = fullWord.count > 20
        if isLong { fontSize = min(46, bounds.width * 0.85 / CGFloat(fullWord.count) * 1.6) }
        fontSize = max(18, fontSize)

        let preA  = attrs(fontSize, color: Theme.mid)
        let orpA  = attrs(fontSize, color: Theme.accent, bold: true)
        let postA = attrs(fontSize, color: Theme.dim)

        if isLong {
            // Center the full word with ORP highlighted
            let rich = NSMutableAttributedString()
            rich.append(NSAttributedString(string: pre, attributes: preA))
            rich.append(NSAttributedString(string: orpChar, attributes: orpA))
            rich.append(NSAttributedString(string: post, attributes: postA))
            let totalSize = rich.size()
            let x = cx - totalSize.width / 2
            let y = cy - totalSize.height / 2
            rich.draw(at: NSPoint(x: x, y: y))
        } else {
            let orpSize = orpChar.size(withAttributes: orpA)
            let ox = cx - orpSize.width / 2, oy = cy - orpSize.height / 2
            orpChar.draw(at: NSPoint(x: ox, y: oy), withAttributes: orpA)
            let preSize = pre.size(withAttributes: preA)
            pre.draw(at: NSPoint(x: ox - preSize.width, y: oy), withAttributes: preA)
            post.draw(at: NSPoint(x: ox + orpSize.width, y: oy), withAttributes: postA)

            Theme.reticle.setFill()
            NSRect(x: cx - 1, y: oy + orpSize.height + 6, width: 2, height: 16).fill()
            NSRect(x: cx - 1, y: oy - 22, width: 2, height: 16).fill()
        }

        if let s = statusText {
            drawCentered(s, y: 30, attrs: attrs(12, color: Theme.dim))
        }
        drawCentered(hintText, y: 10, attrs: hint)
    }
}

// MARK: - Hotkey recorder field

class HotkeyField: NSView {
    var code: UInt32
    var mods: UInt32
    var recording = false
    var onChange: ((UInt32, UInt32) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    init(frame: NSRect, code: UInt32, mods: UInt32) {
        self.code = code; self.mods = mods
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with _: NSEvent) {
        recording = true
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return }

        // Escape cancels recording
        if event.keyCode == 53 {
            recording = false; needsDisplay = true; return
        }

        // Require at least one modifier
        let flags = event.modifierFlags
        var carbon: UInt32 = 0
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option)  { carbon |= UInt32(optionKey) }
        if flags.contains(.shift)   { carbon |= UInt32(shiftKey) }
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        guard carbon != 0 else { return }

        code = UInt32(event.keyCode)
        mods = carbon
        recording = false
        needsDisplay = true
        onChange?(code, mods)
    }

    override func resignFirstResponder() -> Bool {
        recording = false; needsDisplay = true; return true
    }

    override func draw(_: NSRect) {
        let bg = recording ? Theme.accent.withAlphaComponent(0.1) : Theme.bgRaised
        let border = recording ? Theme.accent.withAlphaComponent(0.4) : Theme.dim
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        bg.setFill(); path.fill()
        border.setStroke(); path.lineWidth = 1; path.stroke()

        let text = recording ? "press shortcut..." : hotkeyLabel(code: code, mods: mods)
        let color = recording ? Theme.accent : Theme.mid
        let a: [NSAttributedString.Key: Any] = [.font: Theme.font(14), .foregroundColor: color]
        let size = text.size(withAttributes: a)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                  withAttributes: a)
    }
}

// MARK: - Application

class RSVPApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var hintMenuItem: NSMenuItem?
    private var window: Panel?
    private var view: ReaderView?
    private var settingsWindow: NSWindow?
    private var hotKeyRef: EventHotKeyRef?
    private var settings = Settings.load()

    private var tokens = [Token]()
    private var idx = 0
    private var totalWords = 0
    private var playing = false
    private var paused = false
    private var done = false
    private var inCode = false
    private var timer: Timer?
    private var prevApp: NSRunningApplication?
    private var lastScroll: TimeInterval = 0

    private var wpm: Int {
        get { settings.wpm }
        set { settings.wpm = newValue }
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()
        installHotkeyHandler()
        registerHotkey(code: settings.keyCode, mods: settings.keyMods)
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.title = "◉"
        updateTooltip()

        let menu = NSMenu()
        let label = NSMenuItem(title: "RSVP Reader", action: nil, keyEquivalent: "")
        label.isEnabled = false
        menu.addItem(label)
        menu.addItem(.separator())

        let hint = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        hintMenuItem = hint
        updateHintLabel()
        menu.addItem(hint)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    private func updateTooltip() {
        statusItem?.button?.toolTip = "RSVP Reader — \(hotkeyLabel(code: settings.keyCode, mods: settings.keyMods))"
    }

    private func updateHintLabel() {
        hintMenuItem?.title = "Copy text, then \(hotkeyLabel(code: settings.keyCode, mods: settings.keyMods)) to read"
    }

    // MARK: Settings window

    @objc private func openSettings() {
        if settingsWindow == nil { buildSettingsWindow() }
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildSettingsWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 170),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "RSVP Settings"
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false

        let content = w.contentView!

        // Hotkey row
        let hotkeyLabel = NSTextField(labelWithString: "Hotkey")
        hotkeyLabel.font = Theme.font(13)
        hotkeyLabel.textColor = Theme.mid
        hotkeyLabel.frame = NSRect(x: 20, y: 115, width: 80, height: 20)
        content.addSubview(hotkeyLabel)

        let field = HotkeyField(frame: NSRect(x: 110, y: 108, width: 160, height: 34),
                                code: settings.keyCode, mods: settings.keyMods)
        field.onChange = { [weak self] code, mods in
            self?.applyHotkey(code: code, mods: mods)
        }
        content.addSubview(field)

        let hint = NSTextField(labelWithString: "Click the field, then press your shortcut")
        hint.font = Theme.font(10)
        hint.textColor = Theme.dim
        hint.frame = NSRect(x: 20, y: 88, width: 280, height: 16)
        content.addSubview(hint)

        // Skip words row
        let skipLabel = NSTextField(labelWithString: "Skip words")
        skipLabel.font = Theme.font(13)
        skipLabel.textColor = Theme.mid
        skipLabel.frame = NSRect(x: 20, y: 48, width: 80, height: 20)
        content.addSubview(skipLabel)

        let skipValue = NSTextField(labelWithString: "\(settings.skipWords)")
        skipValue.font = Theme.font(13, bold: true)
        skipValue.textColor = Theme.accent
        skipValue.alignment = .right
        skipValue.frame = NSRect(x: 260, y: 48, width: 40, height: 20)
        content.addSubview(skipValue)

        let slider = NSSlider(value: Double(settings.skipWords), minValue: 1, maxValue: 50,
                              target: nil, action: nil)
        slider.frame = NSRect(x: 110, y: 48, width: 145, height: 20)
        slider.allowsTickMarkValuesOnly = true
        slider.numberOfTickMarks = 10
        slider.target = self
        slider.action = #selector(skipSliderChanged(_:))
        slider.tag = 1
        content.addSubview(slider)

        skipValueLabel = skipValue
        skipSlider = slider

        // Bottom hint
        let bottomHint = NSTextField(labelWithString: "Words skipped per ←/→ arrow press")
        bottomHint.font = Theme.font(10)
        bottomHint.textColor = Theme.dim
        bottomHint.frame = NSRect(x: 20, y: 18, width: 280, height: 16)
        content.addSubview(bottomHint)

        settingsWindow = w
    }

    private var skipValueLabel: NSTextField?
    private var skipSlider: NSSlider?

    @objc private func skipSliderChanged(_ sender: NSSlider) {
        let val = Int(sender.doubleValue.rounded())
        settings.skipWords = val
        settings.save()
        skipValueLabel?.stringValue = "\(val)"
    }

    private func applyHotkey(code: UInt32, mods: UInt32) {
        settings.keyCode = code
        settings.keyMods = mods
        settings.save()

        if let ref = hotKeyRef { UnregisterEventHotKey(ref); hotKeyRef = nil }
        registerHotkey(code: code, mods: mods)
        updateTooltip()
        updateHintLabel()
    }

    // MARK: Global hotkey

    private func installHotkeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ud -> OSStatus in
            guard let ud else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<RSVPApp>.fromOpaque(ud).takeUnretainedValue()
            DispatchQueue.main.async { app.onHotkey() }
            return noErr
        }, 1, &spec, ctx, nil)
    }

    private func registerHotkey(code: UInt32, mods: UInt32) {
        let id = EventHotKeyID(signature: OSType(0x52535650), id: 1)
        RegisterEventHotKey(code, mods, id, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    private func onHotkey() {
        if window?.isVisible == true { dismiss(); return }
        prevApp = NSWorkspace.shared.frontmostApplication
        beginReading()
    }

    // MARK: Reader window

    private func buildReaderWindow() {
        let w = Panel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 210),
                      styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = true
        w.level = .floating; w.delegate = self; w.isReleasedWhenClosed = false

        let v = ReaderView(frame: w.contentView!.bounds)
        v.autoresizingMask = [.width, .height]
        v.onKey = { [weak self] code in self?.handleKey(code) }
        v.onScroll = { [weak self] dy in self?.handleScroll(dy) }
        w.contentView = v
        window = w; view = v
    }

    private func present() {
        if window == nil { buildReaderWindow() }
        view?.statusText = nil; view?.codeBlock = nil; view?.wpmText = "\(wpm) WPM"
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(view)
    }

    private func dismiss() {
        window?.delegate = nil
        timer?.invalidate(); timer = nil
        playing = false; paused = false; done = false
        window?.orderOut(nil)
        prevApp?.activate()
        window?.delegate = self
    }

    func windowDidResignKey(_ n: Notification) {
        guard (n.object as? NSWindow) === window else { return }
        dismiss()
    }

    // MARK: Playback

    private func beginReading() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        tokens = tokenize(text)
        guard !tokens.isEmpty else { return }
        totalWords = tokens.filter { !$0.isCode }.count
        idx = 0; playing = true; paused = false; done = false; inCode = false
        view?.hintText = "SPC pause · ←→ skip · ↑↓ speed · ESC exit"
        present(); tick()
    }

    private func tick() {
        guard idx < tokens.count else { finish(); return }
        let token = tokens[idx]
        render(token)
        guard !token.isCode else { return }
        let wait = wordDelay(token.value, wpm: wpm)
        timer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            self?.idx += 1; self?.tick()
        }
    }

    private let defaultSize = NSSize(width: 700, height: 210)

    private func resizeWindow(for text: String?) {
        guard let w = window else { return }
        if let text = text {
            let font = Theme.font(12)
            let maxWidth = NSScreen.main?.frame.width ?? 1440
            let measure = text as NSString
            let textSize = measure.boundingRect(
                with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin],
                attributes: [.font: font])
            let width = min(maxWidth * 0.85, max(defaultSize.width, textSize.width + 72))
            let height = min(800, max(defaultSize.height, textSize.height + 100))
            let frame = NSRect(x: w.frame.midX - width / 2, y: w.frame.midY - height / 2,
                               width: width, height: height)
            w.setFrame(frame, display: true, animate: true)
        } else {
            let frame = NSRect(x: w.frame.midX - defaultSize.width / 2,
                               y: w.frame.midY - defaultSize.height / 2,
                               width: defaultSize.width, height: defaultSize.height)
            w.setFrame(frame, display: true, animate: true)
        }
    }

    private func render(_ token: Token) {
        guard let v = view else { return }
        if token.isCode {
            inCode = true; v.codeBlock = token.value
            v.pre = ""; v.orpChar = ""; v.post = ""
            resizeWindow(for: token.value)
        } else {
            if inCode { resizeWindow(for: nil) }
            inCode = false; v.codeBlock = nil
            let chars = Array(token.value); let o = orp(token.value)
            v.pre     = String(chars.prefix(o))
            v.orpChar = o < chars.count ? String(chars[o]) : ""
            v.post    = o + 1 < chars.count ? String(chars[(o + 1)...]) : ""
        }
        v.counterText = "\(currentWordNum()) / \(totalWords)"
        v.progress = CGFloat(idx + 1) / CGFloat(tokens.count)
        v.wpmText = "\(wpm) WPM"
        v.needsDisplay = true
    }

    private func currentWordNum() -> Int {
        (0...min(idx, tokens.count - 1)).reduce(0) { $0 + (tokens[$1].isCode ? 0 : 1) }
    }

    private func finish() {
        playing = false; done = true
        view?.statusText = "COMPLETE"; view?.hintText = "press any key to exit"
        view?.needsDisplay = true
    }

    private func togglePause() {
        if paused {
            paused = false; playing = true
            view?.statusText = nil; view?.needsDisplay = true; tick()
        } else if playing {
            timer?.invalidate(); timer = nil
            paused = true; playing = false
            view?.statusText = "PAUSED"; view?.needsDisplay = true
        }
    }

    private func adjustSpeed(_ delta: Int) {
        wpm = max(50, min(1200, wpm + delta))
        view?.wpmText = "\(wpm) WPM"; view?.needsDisplay = true
        settings.save()
    }

    private func skip(_ count: Int) {
        timer?.invalidate(); timer = nil
        idx = max(0, min(tokens.count - 1, idx + count))
        render(tokens[idx])
        if playing, !paused, !tokens[idx].isCode {
            let wait = wordDelay(tokens[idx].value, wpm: wpm)
            timer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
                self?.idx += 1; self?.tick()
            }
        }
    }

    // MARK: Input

    private func handleKey(_ code: UInt16) {
        if code == 53 { dismiss(); return }
        if done { dismiss(); return }
        if inCode {
            if code == 123 { // Left arrow: go back
                skip(-settings.skipWords)
            } else {
                inCode = false; idx += 1
                if paused { idx < tokens.count ? render(tokens[idx]) : finish() } else { tick() }
            }
            return
        }
        switch code {
        case 49:  togglePause()
        case 123: skip(-settings.skipWords)
        case 124: skip(settings.skipWords)
        case 126: adjustSpeed(25)
        case 125: adjustSpeed(-25)
        default:  break
        }
    }

    private func handleScroll(_ dy: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastScroll > 0.08 else { return }
        lastScroll = now
        adjustSpeed(dy > 0 ? 25 : -25)
    }
}

// MARK: - Entry

let app = NSApplication.shared
let delegate = RSVPApp()
app.delegate = delegate
app.run()
