import AppKit
import AVFoundation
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

final class Reader: NSObject, NSApplicationDelegate, NSTextFieldDelegate, AVAudioPlayerDelegate, NSWindowDelegate {
  var keys = [EventHotKeyRef]()
  var black = false
  var closeWhenDone = false
  var hiddenByUser = false
  var item: NSStatusItem!
  let status = NSMenuItem()
  let field = NSTextField()
  let last = NSTextField(wrappingLabelWithString: "")
  let divider = NSBox()
  var queue = [String]() {
    didSet {
      // App Nap must not slow down speech while no window is visible.
      if queue.isEmpty {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
      } else if activity == nil {
        activity = ProcessInfo.processInfo.beginActivity(
          options: .userInitiatedAllowingIdleSystemSleep, reason: "Speaking")
      }
    }
  }
  private var activity: NSObjectProtocol?
  struct Clip {
    let text: String
    let voice: String
    let last: Bool
    var audio: AVAudioPlayer?
    var failed = false
    var waiting: Bool { audio == nil && !failed }
  }
  /// The queued sentences as audio pieces, in order. The first one is playing or next to play.
  var clips = [Clip]()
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
  let cloud = Eleven()
  let background = Background()
  var cloudKey: String?
  var player: AVAudioPlayer?
  var ticket = 0
  var localTicket: Int?
  var cloudTicket: Int?
  var requests = 0
  var restarts = 0
  var renderLimit = 60.0
  var loadLimit = 180.0
  var begin: (AVAudioPlayer) -> Bool = { $0.play() }
  lazy var command: (url: URL, arguments: [String])? = {
    guard let bridge = Bundle.main.url(forResource: "voice", withExtension: "py") else { return nil }
    let support = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/Skydive Talk to Me")
    return (support.appendingPathComponent(".venv/bin/python"),
            ["-I", "-B", "-u", bridge.path, support.path, "--worker"])
  }()
  var muted = false
  var configuring = false
  var mode = Mode(rawValue: UserDefaults.standard.integer(forKey: "mode")) ?? .always
  let modeMenu = NSMenu()
  let remoteItem = NSMenuItem()
  let backgroundItem = NSMenuItem()
  let muteItem = NSMenuItem()

  func controls(_ menu: NSMenu) {
    let modes = menu.addItem(withTitle: "When to speak", action: nil, keyEquivalent: "")
    modes.submenu = modeMenu
    for level in Mode.allCases {
      let option = modeMenu.addItem(withTitle: level.title, action: #selector(changeMode(_:)), keyEquivalent: "")
      option.tag = level.rawValue
      option.target = self
      option.state = level == mode ? .on : .off
    }
    for (entry, title, action) in [
      (remoteItem, "Use ElevenLabs…", #selector(toggleCloud)),
      (backgroundItem, "Allow local background input", #selector(toggleBackground)),
      (muteItem, "Mute    ⌃⌥⇧⌘M", #selector(toggleMute)),
      (NSMenuItem(), "Stop now    ⌃⌥⇧⌘X", #selector(stopNow))
    ] {
      entry.title = title
      entry.action = action
      entry.target = self
      menu.addItem(entry)
    }
  }

  @objc func changeMode(_ sender: NSMenuItem) {
    guard let selected = Mode(rawValue: sender.tag), selected != mode else { return }
    stopNow()
    mode = selected
    UserDefaults.standard.set(sender.tag, forKey: "mode")
    for entry in modeMenu.items { entry.state = entry === sender ? .on : .off }
  }

  @objc func toggleCloud() {
    guard !configuring else { return }
    stopNow()
    if cloudKey != nil {
      cloudKey = nil
    } else {
      configuring = true
      defer { configuring = false }
      guard let key = Eleven.askForKey() else { return }
      background.stop()
      backgroundItem.state = .off
      cloudKey = key
    }
    remoteItem.state = cloudKey == nil ? .off : .on
    remoteItem.title = cloudKey == nil ? "Use ElevenLabs…" : "Disconnect ElevenLabs"
    update(idleStatus)
  }

  @objc func toggleBackground() {
    if backgroundItem.state == .on {
      background.stop()
      backgroundItem.state = .off
      stopNow()
      return
    }
    guard cloudKey == nil && !configuring else { update("Disconnect ElevenLabs first"); return }
    do {
      try background.start { [weak self] text in
        guard let self, self.backgroundItem.state == .on, self.cloudKey == nil,
              !self.configuring, !self.muted, !self.editing else { return }
        if self.enqueue(text) { self.closeWhenDone = true }
      }
      backgroundItem.state = .on
    } catch { update("Background input unavailable") }
  }

  var idleStatus: String {
    if muted { return "Muted" }
    if cloudKey != nil { return "ElevenLabs connected" }
    if ready { return "Ready" }
    return engine?.isRunning == true ? "Loading voice…" : "Local voice unavailable"
  }

  @objc func toggleMute() {
    muted.toggle()
    muteItem.title = muted ? "Unmute    ⌃⌥⇧⌘M" : "Mute    ⌃⌥⇧⌘M"
    stopNow()
  }

  @objc func stopNow() {
    ticket &+= 1
    player?.stop()
    player = nil
    cloud.cancel()
    clips.removeAll()
    queue.removeAll()
    hideBubble()
    update(idleStatus)
  }

  var pending: Int { queue.count }
  let voices = [("auto", "Automatic · English / Español"), ("af_heart", "Heart · English"), ("am_michael", "Michael · English"),
                ("ef_dora", "Dora · Español"), ("em_alex", "Alex · Español")]
  let voiceMenu = NSMenu()
  var voiceID = "auto"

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
      option.isEnabled = pending == 0 && cloudKey == nil
      option.state = option.representedObject as? String == voiceID ? .on : .off
    }
  }

  @objc func selectVoice(_ option: NSMenuItem) {
    guard pending == 0, let id = option.representedObject as? String,
          voices.contains(where: { $0.0 == id }), id != voiceID || !ready else { return }
    voiceID = id
    UserDefaults.standard.set(id, forKey: "voice")
    refreshVoices()
    if engine?.isRunning != true {
      restarts = 0
      launch()
    }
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
    item?.button?.image = NSImage(
      systemSymbolName: "bubble.left", accessibilityDescription: "Voice bubble")
    let menu = NSMenu()
    status.isEnabled = false
    menu.addItem(status)
    controls(menu)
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
          id.signature == 0x4B4F_4B4F && (1...6).contains(id.id)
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
          case 5: app.stopNow()
          case 6: app.toggleMute()
          default: break
          }
        }
        return noErr
      }, 1, &event, nil, nil)
    let modifiers = UInt32(cmdKey | controlKey | optionKey | shiftKey)
    let shortcuts = [(kVK_ANSI_K, "K"), (kVK_ANSI_J, "J"), (kVK_ANSI_B, "B"), (kVK_ANSI_N, "N"),
                     (kVK_ANSI_X, "X"), (kVK_ANSI_M, "M")]
    for (index, shortcut) in shortcuts.enumerated() {
      var key: EventHotKeyRef?
      let result = RegisterEventHotKey(
        UInt32(shortcut.0), modifiers,
        EventHotKeyID(signature: 0x4B4F_4B4F, id: UInt32(index + 1)), GetApplicationEventTarget(),
        UInt32(kEventHotKeyExclusive), &key)
      guard result == noErr, installed == noErr, let key = key else {
        if index >= 4 { continue } // Stop and mute remain available in the menu.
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
    field.usesSingleLineMode = false
    field.cell?.isScrollable = false
    field.cell?.wraps = true
    field.lineBreakMode = .byWordWrapping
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
    surface.cross.action = #selector(stopNow)
    surface.addSubview(surface.cross)
    editorPanel.delegate = self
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

  func controlTextDidChange(_ notification: Notification) {
    guard editing, notification.object as? NSTextField === field else { return }
    arrange()
  }

  func arrange(on destination: NSScreen? = nil, at pointer: CGPoint? = nil) {
    let visible = !last.stringValue.isEmpty
    let draft = editing ? (field.currentEditor()?.string ?? field.stringValue) : ""
    let font = last.font!
    let natural = max((last.stringValue as NSString).size(withAttributes: [.font: font]).width,
                      (draft as NSString).size(withAttributes: [.font: font]).width)
    let area = (destination ?? panel.screen ?? NSScreen.main)?.visibleFrame
    let maxInner = min(400, (area?.width ?? 430) - 30)
    let inner = min(maxInner, max(editing ? 120 : 20, ceil(natural) + 11))
    let width = inner + 30
    let bounds = NSRect(x: 0, y: 0, width: inner, height: 2000)
    var draftHeight: CGFloat = 25
    if editing, !draft.isEmpty, let editor = field.currentEditor() as? NSTextView,
       let layout = editor.layoutManager, let container = editor.textContainer {
      // The cell can still contain the old text until Return. Measure the active editor.
      field.setFrameSize(NSSize(width: inner, height: field.frame.height))
      layout.ensureLayout(for: container)
      let used = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
      draftHeight = min(2000, max(25, ceil(used) + 2))
    }
    last.preferredMaxLayoutWidth = inner
    let measured = ceil(
      last.cell?.cellSize(forBounds: bounds).height ?? 24)
    let available = (area?.height ?? 2030) - 30
    let gap: CGFloat = editing && visible ? 17 : 0
    draftHeight = min(draftHeight, available - gap - (visible ? 24 : 0))
    let editorHeight: CGFloat = editing && visible ? draftHeight + gap : 0
    let height = visible ? min(max(24, measured), available - editorHeight) : draftHeight
    let size = CGSize(width: width, height: height + editorHeight + 30)
    var origin = CGPoint(x: panel.frame.midX - width / 2, y: panel.frame.minY)
    if let screen = destination, let point = pointer {
      origin = BubblePosition.open(at: point, in: screen.visibleFrame, size: size)
    } else if let screen = panel.screen {
      // Grow right and down from the current position, including after a drag.
      if editing { origin = CGPoint(x: panel.frame.minX, y: panel.frame.maxY - size.height) }
      origin = BubblePosition.clamp(origin, to: screen.visibleFrame, size: size)
    }
    let frame = CGRect(origin: origin, size: size)
    if panel.frame != frame { panel.setFrame(frame, display: false, animate: false) }
    field.frame = NSRect(x: 0, y: 0, width: inner, height: draftHeight)
    if editing { alignEditor() }
    field.isHidden = !editing
    last.frame = NSRect(x: 15, y: 15 + editorHeight, width: inner, height: height)
    last.isHidden = !visible
    divider.isHidden = !visible || !editing
    divider.frame = NSRect(x: 15, y: draftHeight + 22, width: inner, height: 1)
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
    let child = NSRect(x: frame.minX + 15, y: frame.minY + 15, width: frame.width - 30, height: field.frame.height)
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
  func windowDidResignKey(_ notification: Notification) {
    if editing && !editorPanel.isKeyWindow { dismiss() }
  }

  @objc func showField() {
    guard !muted, !configuring, !editing, ready || cloudKey != nil else { return }
    hiddenByUser = false
    closeWhenDone = false
    // Check the pointer again even when the editor is already open.
    let pointer = NSEvent.mouseLocation
    let screens = NSScreen.screens
    let destination =
      BubblePosition.screen(at: pointer, frames: screens.map { $0.frame }).map { screens[$0] }
      ?? NSScreen.main
    editing = true
    palette()
    arrange(on: destination, at: pointer)
    panel.orderFrontRegardless()
    alignEditor()
    if editorPanel.parent == nil { panel.addChildWindow(editorPanel, ordered: .above) }
    editorPanel.makeKeyAndOrderFront(nil)
    (panel.contentView as? Bubble)?.resetHover()
    editorPanel.makeFirstResponder(field)
    DispatchQueue.main.async { [weak self] in
      guard let self, self.editing else { return }
      if !self.editorPanel.isKeyWindow || self.field.currentEditor() == nil { self.dismiss() }
    }
    field.selectText(nil)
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
    guard editing, editorPanel.isKeyWindow, let editor = field.currentEditor(),
          editorPanel.firstResponder === editor else { return }
    let raw = editor.string
    let accepted = enqueue(raw)
    if accepted, queue.count == 1, let first = queue.first { last.stringValue = first }
    dismiss()

  }

  @discardableResult
  func enqueue(_ raw: String) -> Bool {
    guard !muted, !configuring, let text = mode.sentence(raw) else { return false }
    guard text.unicodeScalars.count <= 350 else { update("Split the sentence"); return false }
    guard ready || cloudKey != nil else { update("Local voice not ready"); return false }
    guard queue.count < 8 else { update("Wait for the queue to clear"); return false }
    queue.append(text)
    // The cloud always receives the whole sentence in one request.
    let parts = cloudKey == nil ? speechParts(text) : [text]
    let voice = cloudKey == nil ? localVoice(voiceID, text: text) : ""
    for (index, part) in parts.enumerated() {
      clips.append(Clip(text: part, voice: voice, last: index == parts.count - 1))
    }
    pump()
    return !queue.isEmpty
  }

  /// Plays the first clip once it has audio and requests the next missing one. Safe to call at any time.
  func pump() {
    guard let head = clips.first else {
      if closeWhenDone && !editing { hideBubble() }
      update(idleStatus)
      return
    }
    if player == nil {
      if head.failed { failSpeech(); return }
      if let audio = head.audio {
        guard play(audio) else { return }
      } else {
        update("Preparing…")
      }
    }
    let current = ticket
    if let key = cloudKey {
      // Never request ahead: Stop must not spend credits or send text that was not due yet.
      guard player == nil, cloudTicket != current else { return }
      cloudTicket = current
      cloud.request(head.text, key: key) { [weak self] audio in
        guard let self, self.ticket == current else { return }
        self.cloudTicket = nil
        self.deliver(audio)
      }
    } else {
      // A canceled local render may still be finishing. Drain it before the next request.
      guard localTicket == nil else { return }
      guard let engine, let input else { failSpeech(); return }
      // Loading, or its exit is about to be handled. Both call pump again or clear the queue.
      guard ready, engine.isRunning else { return }
      // Render one clip ahead of playback to avoid gaps.
      guard let next = clips.prefix(2).first(where: { $0.waiting }) else { return }
      localTicket = current
      requests &+= 1
      let sent = requests
      do {
        var data = try JSONSerialization.data(withJSONObject: ["voice": next.voice, "text": next.text])
        data.append(10)
        try input.write(contentsOf: data)
      } catch {
        killEngine(engine)
        return
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + renderLimit) { [weak self] in
        guard let self, self.engine === engine, self.localTicket != nil, self.requests == sent else { return }
        self.killEngine(engine)
      }
    }
  }

  /// Requests run one at a time and in order, so a reply always belongs to the first waiting clip.
  func deliver(_ data: Data?) {
    guard let index = clips.firstIndex(where: { $0.waiting }) else { return }
    if let data, let audio = try? AVAudioPlayer(data: data) {
      audio.delegate = self
      if index > 0 { audio.prepareToPlay() }
      clips[index].audio = audio
    } else {
      // Reported when playback reaches it, without cutting off the current sentence.
      clips[index].failed = true
    }
    pump()
  }

  func play(_ audio: AVAudioPlayer) -> Bool {
    player = audio
    guard begin(audio) else { failSpeech(); return false }
    if !hiddenByUser && panel.isVisible, let text = queue.first {
      last.stringValue = text
      arrange()
    }
    update("Speaking…")
    return true
  }

  func failSpeech() {
    stopNow()
    update(cloudKey == nil ? "Speech failed. Check voice and audio output." : "ElevenLabs failed. Check access and credits.")
  }

  func audioPlayerDidFinishPlaying(_ audio: AVAudioPlayer, successfully ok: Bool) {
    guard player === audio else { return }
    guard ok else { failSpeech(); return }
    player = nil
    if clips.removeFirst().last { queue.removeFirst() }
    pump()
  }

  func audioPlayerDecodeErrorDidOccur(_ audio: AVAudioPlayer, error: Error?) {
    if player === audio { failSpeech() }
  }

  func update(_ value: String) {
    refreshVoices()
    item?.button?.title = cloudKey == nil ? "" : " ElevenLabs"
    status.title = muted ? "Muted" : value
    item?.button?.toolTip = status.title
    item?.button?.image = NSImage(
      systemSymbolName: muted ? "speaker.slash" : (pending > 0 ? "bubble.left.fill" : "bubble.left"),
      accessibilityDescription: "Voice bubble")
  }

  /// Works on a hung worker too. The termination handler decides what happens next.
  func killEngine(_ process: Process) {
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
  }

  func engineFailed(_ message: String) {
    ready = false
    localTicket = nil
    guard cloudKey == nil else { return }
    stopNow()
    update(message)
  }

  func engineStopped() {
    // Restart once and render the interrupted clip again. Successful audio renews the attempt,
    // so a sentence that always crashes the worker cannot loop.
    guard ready, restarts == 0 else {
      engineFailed("Speech engine stopped. Select a voice to retry.")
      return
    }
    ready = false
    localTicket = nil
    restarts += 1
    launch()
  }

  func launch() {
    // A manual retry can beat the previous worker's termination callback.
    ready = false
    localTicket = nil
    guard let command else {
      engineFailed("Speech engine missing")
      return
    }
    generation += 1
    let session = generation
    let p = Process()
    let stdin = Pipe()
    let stdout = Pipe()
    p.executableURL = command.url
    p.arguments = command.arguments
    p.qualityOfService = .userInitiated
    p.standardInput = stdin
    p.standardOutput = stdout
    p.standardError = FileHandle.nullDevice
    p.environment = [
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin",
      "LANG": "en_US.UTF-8", "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1",
      "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
    ]
    engine = p
    input = stdin.fileHandleForWriting
    p.terminationHandler = { _ in
      DispatchQueue.main.async { [weak self] in
        guard self?.generation == session else { return }
        self?.engineStopped()
      }
    }
    do { try p.run() } catch {
      engineFailed("Could not start the speech engine")
      return
    }
    if cloudKey == nil && player == nil { update("Loading voice…") }
    DispatchQueue.main.asyncAfter(deadline: .now() + loadLimit) { [weak self] in
      guard let self, self.generation == session, !self.ready else { return }
      self.killEngine(p)
    }
    DispatchQueue.global(qos: .userInitiated).async {
      var buffer = LineBuffer()
      let pipe = stdout.fileHandleForReading
      while true {
        let block = pipe.availableData
        if block.isEmpty { break }
        guard let lines = buffer.append(block) else {
          DispatchQueue.main.async { [weak self] in self?.killEngine(p) }
          return
        }
        for line in lines {
          let reply = Reply(line) // Decode audio away from the main thread.
          DispatchQueue.main.async { [weak self] in
            guard self?.generation == session else { return }
            self?.receive(reply)
          }
        }
      }
    }
  }
  func receive(_ reply: Reply) {
    if case .ready = reply {
      // Process exit and the final pipe read can reach the main queue in either order.
      guard engine?.isRunning == true else { return }
      ready = true
      guard cloudKey == nil else { return }
      if clips.isEmpty { update(idleStatus) } else { pump() }
      return
    }
    guard let sent = localTicket else { return }
    localTicket = nil
    var data: Data?
    if case .audio(let audio) = reply {
      data = audio
      restarts = 0
    }
    guard cloudKey == nil else { return }
    if sent == ticket {
      deliver(data)
    } else if !clips.isEmpty {
      pump()
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showField()
    return false
  }
  func applicationWillTerminate(_ notification: Notification) {
    for key in keys { UnregisterEventHotKey(key) }
    background.stop()
    stopNow()
    cloudKey = nil
    // An idle worker exits when its input closes. A busy or hung one must not outlive the app.
    if let engine, localTicket != nil || !ready { killEngine(engine) }
    try? input?.close()
  }
  @objc func quit() { NSApp.terminate(nil) }
}

#if !TESTING
@main enum TalkToMeApp {
  static func main() {
    let app = NSApplication.shared
    let reader = Reader()
    app.setActivationPolicy(.accessory)
    app.delegate = reader
    withExtendedLifetime(reader) { app.run() }
  }
}
#endif
