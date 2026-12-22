import AppKit
import AVFoundation

/// Uses short shell scripts as speech workers. Nothing is synthesized or played.
@main enum PlaybackTests {
  static let silence: String = {
    var wav = Data("RIFF".utf8)
    func number(_ value: UInt32, _ size: Int) {
      for byte in 0..<size { wav.append(UInt8(truncatingIfNeeded: value >> (8 * UInt32(byte)))) }
    }
    number(36 + 4800, 4)
    wav.append(Data("WAVEfmt ".utf8))
    number(16, 4)
    number(1, 2)
    number(1, 2)
    number(24000, 4)
    number(48000, 4)
    number(2, 2)
    number(16, 2)
    wav.append(Data("data".utf8))
    number(4800, 4)
    wav.append(Data(count: 4800))
    return wav.base64EncodedString()
  }()

  @MainActor static func reader() -> Reader {
    let r = Reader()
    r.setupPanel()
    r.mode = .always
    r.begin = { _ in true }
    return r
  }

  /// $1 is valid audio and $2 a path that does not exist yet.
  @MainActor static func reader(worker script: String) -> Reader {
    let r = reader()
    let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    r.command = (URL(fileURLWithPath: "/bin/sh"), ["-c", script, "worker", silence, marker])
    r.launch()
    return r
  }

  @MainActor static func wait(_ what: String, _ done: () -> Bool) {
    let end = Date(timeIntervalSinceNow: 10)
    while !done() && Date() < end { spin(0.01) }
    precondition(done(), what)
  }

  @MainActor static func spin(_ seconds: Double) {
    _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: seconds))
  }

  @MainActor static func close(_ r: Reader) {
    r.generation += 1 // Its exit is expected.
    r.stopNow()
    if let engine = r.engine { r.killEngine(engine) }
  }

  @MainActor static func main() {
    signal(SIGPIPE, SIG_IGN)
    _ = NSApplication.shared
    states()
    lookahead()
    failures()
    recovery()
    print("Stop, stale audio, mute, labels, focus loss, empty key, lookahead, errors, crash and hang OK")
  }

  @MainActor static func states() {
    let r = reader()
    r.ready = true
    r.localTicket = r.ticket
    precondition(r.enqueue("One") && r.enqueue("Two"))
    r.stopNow()
    precondition(r.queue.isEmpty && r.clips.isEmpty && r.player == nil && r.ready)
    r.receive(Reply(Data("AUDIO invalid".utf8)))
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

    // With the cloud voice, a sentence queued later must not repeat or anticipate a paid request.
    r.mode = .always
    r.localTicket = nil
    r.cloudKey = "unused"
    r.cloudTicket = r.ticket // A request is already in progress.
    let long = "Your report is ready for review. Please check the second page today."
    precondition(r.enqueue(long) && r.enqueue("Later"))
    precondition(r.clips.map { $0.text } == [long, "Later"])
    r.deliver(Data(base64Encoded: silence))
    precondition(r.player != nil && r.clips[1].waiting && r.cloudTicket == r.ticket)
    r.stopNow()
    r.cloudKey = nil
  }

  @MainActor static func lookahead() {
    let r = reader(worker: "echo READY; while read -r line; do echo \"AUDIO $1\"; done")
    var played = 0
    r.begin = { _ in played += 1; return true }
    wait("Worker did not start") { r.ready }

    // The first part plays while the second is prepared. Only then is the third requested.
    let long = "Your report is ready for review. Please check the second page today."
    precondition(r.enqueue(long) && r.enqueue("Third"))
    wait("No lookahead") { r.player != nil && r.clips[1].audio != nil && r.localTicket == nil }
    precondition(r.clips.count == 3 && r.clips[2].waiting && r.queue == [long, "Third"] && played == 1)
    let first = r.player!
    r.audioPlayerDidFinishPlaying(first, successfully: true)
    precondition(r.player != nil && r.player !== first && played == 2) // No wait between parts.
    precondition(r.queue == [long, "Third"])
    r.audioPlayerDidFinishPlaying(first, successfully: true) // A late callback changes nothing.
    precondition(r.clips.count == 2)
    r.audioPlayerDidFinishPlaying(r.player!, successfully: true)
    precondition(r.queue == ["Third"])

    // Rapid stop and new text: canceled audio must never start.
    r.stopNow()
    played = 0
    for old in ["Old one", "Old two", "Old three"] {
      precondition(r.enqueue(old))
      r.stopNow()
    }
    precondition(r.enqueue("New"))
    wait("New text did not play") { r.player != nil }
    precondition(r.queue == ["New"] && r.clips.count == 1 && played == 1)
    r.audioPlayerDidFinishPlaying(r.player!, successfully: true)
    spin(0.2)
    precondition(r.queue.isEmpty && r.clips.isEmpty && r.player == nil && played == 1)
    close(r)
  }

  @MainActor static func failures() {
    // An error in the next sentence is reported on its turn, not over the current one.
    let r = reader(worker: "echo READY; read -r a; echo \"AUDIO $1\"; read -r b; echo ERROR; cat >/dev/null")
    wait("Worker did not start") { r.ready }
    precondition(r.enqueue("One") && r.enqueue("Two"))
    wait("Error was not received") { r.clips.count == 2 && r.clips[1].failed }
    precondition(r.player != nil && r.queue == ["One", "Two"])
    r.audioPlayerDidFinishPlaying(r.player!, successfully: true)
    precondition(r.queue.isEmpty && r.player == nil && r.status.title.hasPrefix("Speech failed"))
    close(r)
  }

  @MainActor static func recovery() {
    for (name, fault) in [("crash", "exit 1"), ("hang", "exec sleep 60")] {
      let r = reader(worker: """
        echo READY
        while read -r line; do
          if mkdir "$2" 2>/dev/null; then \(fault); fi
          echo "AUDIO $1"
        done
        """)
      r.renderLimit = 1
      wait("Worker did not start") { r.ready }
      precondition(r.enqueue("Keep me"))
      wait("No recovery after \(name)") { r.player != nil }
      precondition(r.generation == 2 && r.queue == ["Keep me"] && r.restarts == 0)
      close(r)
      if let marker = r.command?.arguments.last { try? FileManager.default.removeItem(atPath: marker) }
    }

    // A sentence that always crashes the worker is dropped after one retry.
    let poison = reader(worker: "echo READY; read -r line; exit 1")
    wait("Worker did not start") { poison.ready }
    precondition(poison.enqueue("Poison"))
    wait("Crash loop") { poison.queue.isEmpty }
    precondition(poison.generation == 2 && !poison.ready && poison.status.title.hasPrefix("Speech engine stopped"))
    close(poison)

    // A worker that fails or hangs while loading is reported and not restarted.
    let broken = reader(worker: "exit 1")
    wait("Load failure was not reported") { broken.status.title.hasPrefix("Speech engine stopped") }
    precondition(broken.generation == 1)
    broken.receive(.ready)
    precondition(!broken.ready && !broken.enqueue("Do not queue on a dead engine"))
    close(broken)
    let stuck = reader()
    stuck.ready = true
    stuck.localTicket = stuck.ticket
    stuck.loadLimit = 0.2
    stuck.command = (URL(fileURLWithPath: "/bin/sleep"), ["60"])
    stuck.launch()
    precondition(!stuck.ready && stuck.localTicket == nil)
    wait("Load hang was not reported") { stuck.status.title.hasPrefix("Speech engine stopped") }
    precondition(stuck.generation == 1)
    close(stuck)
  }
}
