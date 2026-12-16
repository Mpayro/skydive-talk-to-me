import AppKit
import Carbon.HIToolbox

final class SpeakerPanel: NSPanel {
  var acceptsTyping = false
  override var canBecomeKey: Bool { acceptsTyping }
  override func cancelOperation(_ sender: Any?) {
    (NSApp.delegate as? Reader)?.dismiss()
  }
}

final class Cross: NSButton {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func draw(_ rect: NSRect) {
    let black = (superview as? Bubble)?.black ?? false
    let fg: NSColor = black ? .black : .white
    let bg: NSColor = black ? .white : .black
    bg.withAlphaComponent(isHighlighted ? 1 : 0.86).setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2)).fill()
    fg.setStroke()
    let x = NSBezierPath()
    for sign: CGFloat in [-1, 1] {
      x.move(to: NSPoint(x: bounds.midX - 3, y: bounds.midY + 3 * sign))
      x.line(to: NSPoint(x: bounds.midX + 3, y: bounds.midY - 3 * sign))
    }
    x.lineCapStyle = .round
    x.lineWidth = 1.5
    x.stroke()
  }
}

final class Bubble: NSView {
  var black = false
  var isEditing = false
  let cross = Cross(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
  private var tracking: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let previous = tracking { removeTrackingArea(previous) }
    let area = NSTrackingArea(
      rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited], owner: self)
    tracking = area
    addTrackingArea(area)
    resetHover()
  }
  func resetHover() {
    guard let w = window else {
      cross.isHidden = true
      return
    }
    cross.isHidden = !bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil))
  }
  override func mouseEntered(with event: NSEvent) { cross.isHidden = false }
  override func mouseExited(with event: NSEvent) { cross.isHidden = true }

  override var mouseDownCanMoveWindow: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    let hit = super.hitTest(point)
    if let label = hit as? NSTextField, !label.isEditable { return self }
    if hit is NSBox { return self }
    return hit
  }
  override func mouseDown(with event: NSEvent) {
    window?.performDrag(with: event)
  }
  override func draw(_ dirtyRect: NSRect) {
    let pill = bounds.insetBy(dx: 6, dy: 6)
    let path = NSBezierPath(roundedRect: pill, xRadius: 21, yRadius: 21)
    let ink: NSColor = black ? .white : .black
    let fill: NSColor = black ? .black : .white
    fill.setFill()
    path.fill()
    if isEditing {
      ink.withAlphaComponent(0.22).setStroke()
      path.lineWidth = 1
      path.stroke()
    }
  }
}

final class Reader: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
  var keys = [EventHotKeyRef]()
  var black = false
  var closeWhenDone = false
  var hiddenByUser = false
  var item: NSStatusItem!
  let status = NSMenuItem()
  let field = NSTextField()
  let last = NSTextField(wrappingLabelWithString: "")
  let divider = NSBox()
  var queue = [String]()
  var editing = false

  let panel = SpeakerPanel(
    contentRect: NSRect(x: 0, y: 0, width: 392, height: 70),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  // Only the transparent editor can take keyboard focus.
  let editorPanel = SpeakerPanel(
    contentRect: NSRect(x: 0, y: 0, width: 314, height: 24),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  var engine: Process?
  var generation = 0
  var input: FileHandle?
  var ready = false
  var pending = 0
  let voices = [("af_heart", "Heart · English"), ("am_michael", "Michael · English"),
                ("ef_dora", "Dora · Español"), ("em_alex", "Alex · Español")]
  let voiceMenu = NSMenu()
  var voiceID = "af_heart"

  func configureVoices() {
    voiceMenu.autoenablesItems = false
    if let saved = UserDefaults.standard.string(forKey: "voice"),
       voices.contains(where: { $0.0 == saved }) { voiceID = saved }
    for (id, title) in voices {
      let option = voiceMenu.addItem(withTitle: title, action: #selector(selectVoice(_:)), keyEquivalent: "")
      option.target = self
      option.representedObject = id
    }
    refreshVoices()
  }

  func refreshVoices() {
    for option in voiceMenu.items {
      option.isEnabled = pending == 0 && (ready || engine?.isRunning != true)
      option.state = option.representedObject as? String == voiceID ? .on : .off
    }
  }

  @objc func selectVoice(_ option: NSMenuItem) {
    guard pending == 0, let id = option.representedObject as? String,
          voices.contains(where: { $0.0 == id }), id != voiceID || !ready else { return }
    ready = false
    voiceID = id
    // EOF lets the idle worker remove its temporary files before exiting.
    try? input?.close()
    launch()
  }

  @objc func copyInstructions() {
    guard let file = Bundle.main.url(forResource: "instructions", withExtension: "txt"),
          let text = try? String(contentsOf: file, encoding: .utf8) else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    signal(SIGPIPE, SIG_IGN)
    setupPanel()
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.image = NSImage(
      systemSymbolName: "bubble.left", accessibilityDescription: "Voice bubble")
    let menu = NSMenu()
    status.isEnabled = false
    menu.addItem(status)
    configureVoices()
    let selector = menu.addItem(withTitle: "Voice", action: nil, keyEquivalent: "")
    selector.submenu = voiceMenu
    let copy = menu.addItem(withTitle: "Copy Skydive Instructions", action: #selector(copyInstructions), keyEquivalent: "")
    copy.target = self
    menu.addItem(.separator())
    for (title, action) in [
      ("White bubble    ⌃⌥⇧⌘K", #selector(showWhite)),
      ("Black bubble    ⌃⌥⇧⌘B", #selector(showBlack)),
      ("Next display    ⌃⌥⇧⌘N", #selector(nextScreen)),
      ("Hide after speech    ⌃⌥⇧⌘J", #selector(closeAfterSpeech)),
      ("Quit Skydive Talk to Me", #selector(quit)),
    ] {
      let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
      entry.target = self
      menu.addItem(entry)
    }
    item.menu = menu
    var event = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let installed = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, e, _ in
        guard let e = e else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
          id.signature == 0x4B4F_4B4F && (1...4).contains(id.id)
        else { return OSStatus(eventNotHandledErr) }
        let action = id.id
        DispatchQueue.main.async {
          guard let app = NSApp.delegate as? Reader else { return }
          switch action {
          case 1, 3:
            app.black = action == 3
            app.showField()
          case 2: app.closeAfterSpeech()
          case 4: app.nextScreen()
          default: break
          }
        }
        return noErr
      }, 1, &event, nil, nil)
    let modifiers = UInt32(cmdKey | controlKey | optionKey | shiftKey)
    let shortcuts = [(kVK_ANSI_K, "K"), (kVK_ANSI_J, "J"), (kVK_ANSI_B, "B"), (kVK_ANSI_N, "N")]
    for (index, shortcut) in shortcuts.enumerated() {
      var key: EventHotKeyRef?
      let result = RegisterEventHotKey(
        UInt32(shortcut.0), modifiers,
        EventHotKeyID(signature: 0x4B4F_4B4F, id: UInt32(index + 1)), GetApplicationEventTarget(),
        UInt32(kEventHotKeyExclusive), &key)
      guard result == noErr, installed == noErr, let key = key else {
        let alert = NSAlert()
        alert.messageText = "Could not register ⌃⌥⇧⌘" + shortcut.1
        alert.informativeText = "Check whether another app uses this shortcut."
        alert.runModal()
        quit()
        return
      }
      keys.append(key)
    }
    launch()
  }

  func setupPanel() {
    panel.title = ""
    panel.isReleasedWhenClosed = false
    panel.isFloatingPanel = true
    panel.animationBehavior = .none
    panel.becomesKeyOnlyIfNeeded = true
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isRestorable = false
    let surface = Bubble(frame: panel.contentRect(forFrameRect: panel.frame))
    panel.isMovableByWindowBackground = true
    panel.contentView = surface
    let system = NSFont.systemFont(ofSize: 20, weight: .regular)
    last.font = system
    last.textColor = .black
    last.alignment = .center
    last.maximumNumberOfLines = 0
    last.isSelectable = false
    last.lineBreakMode = .byWordWrapping
    last.setAccessibilityLabel("Last sentence")
    surface.addSubview(last)
    divider.boxType = .separator
    surface.addSubview(divider)
    field.setAccessibilityLabel("Text to speak")
    field.font = system
    field.textColor = .black
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.isEditable = true
    field.isSelectable = true
    field.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.delegate = self
    field.target = self
    field.action = #selector(speak)
    field.isAutomaticTextCompletionEnabled = false
    field.cell?.sendsActionOnEndEditing = false
    editorPanel.isOpaque = false
    editorPanel.backgroundColor = .clear
    editorPanel.isReleasedWhenClosed = false
    editorPanel.animationBehavior = .none
    editorPanel.hidesOnDeactivate = false
    editorPanel.level = .floating
    editorPanel.acceptsTyping = true
    editorPanel.hasShadow = false
    editorPanel.isRestorable = false
    editorPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    editorPanel.contentView?.addSubview(field)
    surface.cross.isBordered = false
    surface.cross.setAccessibilityLabel("Close bubble")
    surface.cross.toolTip = "Close"
    surface.cross.isHidden = true
    surface.cross.target = self
    surface.cross.action = #selector(hideBubble)
    surface.addSubview(surface.cross)
    editorPanel.initialFirstResponder = field
  }

  private func palette() {
    let ink: NSColor = black ? .white : .black
    last.textColor = ink
    field.textColor = ink
    editorPanel.appearance = NSAppearance(named: black ? .darkAqua : .aqua)
    if let editor = field.currentEditor() as? NSTextView {
      editor.insertionPointColor = ink
      editor.textColor = ink
    }
    if let bubble = panel.contentView as? Bubble {
      bubble.black = black
      bubble.cross.needsDisplay = true
      bubble.needsDisplay = true
    }
  }

  func arrange(on destination: NSScreen? = nil, at pointer: CGPoint? = nil) {
    let visible = !last.stringValue.isEmpty
    let natural = ceil(
      (last.stringValue as NSString).size(withAttributes: [.font: last.font!]).width)
    let inner = min(400, max(editing ? 260 : 20, natural + 11))
    let width = inner + 30
    let editorHeight: CGFloat = editing && visible ? 42 : 0
    last.preferredMaxLayoutWidth = inner
    let measured = ceil(
      last.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner, height: 2000)).height ?? 24)
    let height: CGFloat = visible ? max(24, measured) : 24
    let size = CGSize(width: width, height: height + editorHeight + 30)
    var origin = CGPoint(x: panel.frame.midX - width / 2, y: panel.frame.minY)
    if let screen = destination, let point = pointer {
      origin = BubblePosition.open(at: point, in: screen.visibleFrame, size: size)
    } else if let screen = panel.screen {
      origin = BubblePosition.clamp(origin, to: screen.visibleFrame, size: size)
    }
    let frame = CGRect(origin: origin, size: size)
    if panel.frame != frame { panel.setFrame(frame, display: false, animate: false) }
    field.frame = NSRect(x: 0, y: 0, width: inner, height: 25)
    if editing { alignEditor() }
    field.isHidden = !editing
    last.frame = NSRect(x: 15, y: 15 + editorHeight, width: inner, height: height)
    last.isHidden = !visible
    divider.isHidden = !visible || !editing
    divider.frame = NSRect(x: 15, y: 47, width: inner, height: 1)
    if let bubble = panel.contentView as? Bubble {
      bubble.isEditing = editing
      bubble.cross.setFrameOrigin(NSPoint(x: width - 24, y: size.height - 24))
      bubble.resetHover()
      bubble.needsDisplay = true
    }
    panel.invalidateShadow()
  }

  func alignEditor() {
    let frame = panel.frame
    let child = NSRect(x: frame.minX + 15, y: frame.minY + 15, width: frame.width - 30, height: 25)
    if child != editorPanel.frame { editorPanel.setFrame(child, display: true, animate: false) }
  }

  @objc func showWhite() {
    black = false
    showField()
  }
  @objc func showBlack() {
    black = true
    showField()
  }

  @objc func nextScreen() {
    guard panel.isVisible else { return }
    let screens = NSScreen.screens.sorted {
      $0.frame.minX == $1.frame.minX ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX
    }
    guard !screens.isEmpty else { return }
    let index = screens.firstIndex(where: { $0 == panel.screen }) ?? -1
    let screen = screens[(index + 1) % screens.count]
    let area = screen.visibleFrame
    let origin = CGPoint(
      x: area.midX - panel.frame.width / 2, y: area.midY - panel.frame.height / 2)
    panel.setFrameOrigin(origin)
    if editing {
      alignEditor()
      editorPanel.makeKeyAndOrderFront(nil)
      editorPanel.makeFirstResponder(field)
    }
  }

  func endTyping() {
    field.abortEditing()
    field.stringValue = ""
    editorPanel.makeFirstResponder(nil)
    if editorPanel.parent != nil { panel.removeChildWindow(editorPanel) }
    if editorPanel.isVisible { editorPanel.orderOut(nil) }
  }

  @objc func hideBubble() {
    hiddenByUser = true
    closeWhenDone = false
    editing = false
    endTyping()
    last.stringValue = ""
    if panel.isVisible { panel.orderOut(nil) }
  }
  @objc func closeAfterSpeech() {
    if pending > 0 {
      closeWhenDone = true
    } else {
      hideBubble()
    }
  }
  @objc func showField() {
    hiddenByUser = false
    closeWhenDone = false
    // Check the pointer again even when the editor is already open.
    let pointer = NSEvent.mouseLocation
    let screens = NSScreen.screens
    let destination =
      BubblePosition.screen(at: pointer, frames: screens.map { $0.frame }).map { screens[$0] }
      ?? NSScreen.main
    let alreadyEditing = editing
    editing = true
    palette()
    arrange(on: destination, at: pointer)
    panel.orderFrontRegardless()
    alignEditor()
    if editorPanel.parent == nil { panel.addChildWindow(editorPanel, ordered: .above) }
    editorPanel.makeKeyAndOrderFront(nil)
    (panel.contentView as? Bubble)?.resetHover()
    editorPanel.makeFirstResponder(field)
    if !alreadyEditing { field.selectText(nil) }
    if let editor = field.currentEditor() as? NSTextView {
      editor.insertionPointColor = black ? .white : .black
      editor.isAutomaticTextReplacementEnabled = false
      editor.isAutomaticSpellingCorrectionEnabled = false
      editor.isContinuousSpellCheckingEnabled = false
      editor.isAutomaticQuoteSubstitutionEnabled = false
      editor.isAutomaticDashSubstitutionEnabled = false
    }
  }
  func dismiss() {
    editing = false
    endTyping()
    if last.stringValue.isEmpty {
      hideBubble()
      return
    }
    // Keep the same panel visible when releasing focus.
    arrange()
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    if command == #selector(NSResponder.cancelOperation(_:)) {
      dismiss()
      return true
    }
    if command == #selector(NSResponder.insertNewline(_:)) {
      speak()
      return true
    }
    return false
  }
  @objc func speak() {
    guard editing else { return }
    let phrase = (field.currentEditor()?.string ?? field.stringValue).split(whereSeparator: {
      $0.isWhitespace
    }).joined(separator: " ")
    guard !phrase.isEmpty else { return }
    guard phrase.count <= 350 else {
      update("Split the sentence")
      return
    }
    guard ready, let input = input, engine?.isRunning == true else {
      update(engine?.isRunning == true ? "Loading voice…" : "Reopen Skydive Talk to Me")
      return
    }
    guard pending < 8 else {
      update("Wait for the queue to clear")
      return
    }
    do {
      try input.write(contentsOf: Data((phrase + "\n").utf8))
      queue.append(phrase)
      if pending == 0 { last.stringValue = phrase }
      pending += 1
      update("Preparing…")
      dismiss()
    } catch { update("Could not send text") }
  }

  func update(_ value: String) {
    refreshVoices()
    status.title = value
    item.button?.toolTip = status.title
    item.button?.image = NSImage(
      systemSymbolName: pending > 0 ? "bubble.left.fill" : "bubble.left",
      accessibilityDescription: "Voice bubble")
  }

  func launch() {
    guard let bridge = Bundle.main.url(forResource: "voice", withExtension: "py") else {
      update("Speech engine missing")
      return
    }
    generation += 1
    let session = generation
    let p = Process()
    let stdin = Pipe()
    let stdout = Pipe()
    let support = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/Skydive Talk to Me")
    p.executableURL = support.appendingPathComponent(".venv/bin/python")
    p.arguments = ["-I", "-B", "-u", bridge.path, support.path, voiceID]
    p.standardInput = stdin
    p.standardOutput = stdout
    p.standardError = FileHandle.nullDevice
    p.environment = [
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin",
      "LANG": "en_US.UTF-8", "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1",
      "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
    ]
    engine = p
    input = stdin.fileHandleForWriting
    p.terminationHandler = { _ in
      DispatchQueue.main.async { [weak self] in
        guard self?.generation == session else { return }
        self?.ready = false
        self?.pending = 0
        self?.queue.removeAll()
        if self?.closeWhenDone == true { self?.hideBubble() }
        self?.update("Speech engine stopped. Check the installation.")
      }
    }
    do { try p.run(); update("Loading voice…") } catch {
      update("Could not start the speech engine")
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      var buffer = Data()
      let pipe = stdout.fileHandleForReading
      while true {
        let block = pipe.availableData
        if block.isEmpty { break }
        buffer.append(block)
        while let end = buffer.firstIndex(of: 10) {
          let line = String(decoding: buffer[..<end], as: UTF8.self)
          buffer.removeSubrange(...end)
          DispatchQueue.main.async { [weak self] in
            guard self?.generation == session else { return }
            self?.receive(line)
          }
        }
      }
    }
  }
  func receive(_ line: String) {
    if line == "READY" {
      ready = true
      UserDefaults.standard.set(voiceID, forKey: "voice")
      update("Ready")
    } else if line == "START" {
      if !hiddenByUser, let current = queue.first, current != last.stringValue {
        last.stringValue = current
        arrange()
      }
      update("Speaking…")
    } else if line == "DONE" {
      if !queue.isEmpty { queue.removeFirst() }
      pending = max(0, pending - 1)
      update(pending == 0 ? "Ready" : "Preparing…")
    } else if line == "ERROR" {
      if !queue.isEmpty { queue.removeFirst() }
      pending = max(0, pending - 1)
      update("Try a shorter sentence")
    }
    if closeWhenDone && pending == 0 { hideBubble() }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showField()
    return false
  }
  func applicationWillTerminate(_ notification: Notification) {
    for key in keys { UnregisterEventHotKey(key) }
    try? input?.close()
    if pending > 0 && engine?.isRunning == true { engine?.terminate() }
  }
  @objc func quit() { NSApp.terminate(nil) }
}

@main enum TalkToMeApp {
  static func main() {
    let app = NSApplication.shared
    let reader = Reader()
    app.setActivationPolicy(.accessory)
    app.delegate = reader
    withExtendedLifetime(reader) { app.run() }
  }
}
