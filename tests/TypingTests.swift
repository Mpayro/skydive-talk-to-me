import AppKit

// Run in a Mac desktop session. Only the test panel receives synthetic text.
@main enum TypingTests {
  static func main() {
    _ = NSApplication.shared
    let r = Reader()
    r.setupPanel()
    r.ready = true
    r.mode = .always
    r.localTicket = r.ticket // Hold queued text without generating speech.
    for dark in [false, true] {
      r.black = dark
      r.showField()
      let editor = r.field.currentEditor() as! NSTextView
      let initial = r.panel.frame.size
      let screen = r.panel.screen!.visibleFrame
      r.panel.setFrameOrigin(CGPoint(x: screen.maxX - initial.width, y: screen.minY))
      r.alignEditor()
      let phrase = "Hola, aquí estoy. This sentence should wrap as I type, before I press Return."
      func checkDraft() {
        let layout = editor.layoutManager!
        let container = editor.textContainer!
        layout.ensureLayout(for: container)
        precondition(r.editing && r.editorPanel.firstResponder === editor)
        precondition(screen.contains(r.panel.frame) && r.panel.frame.contains(r.editorPanel.frame))
        precondition(editor.visibleRect.minY == 0 && editor.visibleRect.minX == 0)
        precondition(layout.usedRect(for: container).maxY <= editor.visibleRect.height)
        precondition(r.editorPanel.frame.height == r.field.frame.height)
      }
      for c in phrase {
        editor.insertText(String(c), replacementRange: editor.selectedRange())
        checkDraft()
      }
      precondition(r.panel.frame.width > initial.width && r.panel.frame.height > initial.height)
      precondition(r.queue.isEmpty)
      editor.selectAll(nil)
      editor.deleteBackward(nil)
      precondition(r.panel.frame.size == initial)
      editor.insertText(phrase, replacementRange: editor.selectedRange())
      checkDraft()
      editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
      precondition(!r.editing && r.queue == [phrase] && r.last.stringValue == phrase)
      r.showField()
      let next = r.field.currentEditor() as! NSTextView
      next.insertText(String(repeating: "W", count: 350), replacementRange: next.selectedRange())
      precondition(r.last.stringValue == phrase && r.last.frame.minY > r.divider.frame.maxY)
      precondition(r.divider.frame.minY > r.field.frame.height + 15)
      precondition(screen.contains(r.panel.frame) && next.visibleRect.minY == 0)
      r.hideBubble()
      r.stopNow()
      r.localTicket = r.ticket
    }
    print("Live typing, wrapping, deletion, Return, previous sentence and screen edges OK")
  }
}
