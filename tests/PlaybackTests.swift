import AppKit
import AVFoundation

@main enum PlaybackTests {
  static func main() {
    _ = NSApplication.shared
    let r = Reader()
    r.setupPanel()
    r.mode = .always
    r.ready = true
    r.localTicket = r.ticket
    precondition(r.enqueue("One") && r.enqueue("Two"))
    r.stopNow()
    precondition(r.queue.isEmpty && r.player == nil && r.ready)
    r.receive("AUDIO invalid")
    precondition(r.localTicket == nil && r.queue.isEmpty && r.ready)
    r.toggleMute()
    precondition(!r.enqueue("Muted") && r.queue.isEmpty)
    r.toggleMute()
    r.mode = .attention
    precondition(!r.enqueue("[update] Done"))
    r.localTicket = r.ticket
    precondition(r.enqueue("[ask] Approve?") && r.queue == ["Approve?"])
    r.toggleMute()
    precondition(r.queue.isEmpty && r.muted)
    r.toggleMute()
    r.editing = true
    r.field.stringValue = "Unsent draft"
    r.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    precondition(!r.editing && r.field.stringValue.isEmpty && r.queue.isEmpty)
    var rejected = false
    r.cloud.request("No request", key: "") { rejected = $0 == nil }
    precondition(rejected)
    print("Stop, stale audio, mute, labels, focus loss and empty key OK")
  }
}
