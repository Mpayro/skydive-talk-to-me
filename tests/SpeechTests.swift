import Foundation

@main enum SpeechTests {
  static func main() {
    for mode in Mode.allCases {
      precondition(mode.sentence("Hello") == (mode == .always ? "Hello" : nil))
      precondition(mode.sentence(" [update]  Done ") == (mode == .attention ? nil : "Done"))
      precondition(mode.sentence("[ask] Approve?") == "Approve?")
      precondition(mode.sentence("   ") == nil)
    }
    precondition(Mode.attention.sentence("[ask]no") == nil)
    precondition(localVoice("auto", text: "Your report is ready for review.") == "af_heart")
    precondition(localVoice("auto", text: "El informe está listo para que lo revises.") == "ef_dora")
    precondition(localVoice("em_alex", text: "Your report is ready.") == "em_alex")
    let pair = ["Your report is ready for review.", "Please check the second page today."]
    precondition(speechParts(pair.joined(separator: " ")) == pair)
    let spanish = ["¿Quieres que envíe el informe ahora?", "También puedo esperar hasta mañana."]
    precondition(speechParts(spanish.joined(separator: " ")) == spanish)
    for whole in ["Hello", "Done. Thanks.", "Dr. Smith approved it.", "Your report is ready for review. 🎉",
                  String(repeating: "W", count: 350)] {
      precondition(speechParts(whole) == [whole])
    }

    var buffer = LineBuffer()
    precondition(buffer.append(Data("REA".utf8)) == [])
    precondition(buffer.append(Data("DY\nAUDIO UklG\n\nERR".utf8)) == ["READY", "AUDIO UklG", ""].map { Data($0.utf8) })
    precondition(buffer.append(Data("OR\n".utf8)) == [Data("ERROR".utf8)] && buffer.pending.isEmpty)
    precondition(buffer.append(Data("1234".utf8), limit: 4) == [])
    precondition(buffer.append(Data("5\n".utf8), limit: 4) == nil)
    precondition(buffer.append(Data("5".utf8), limit: 4) == nil)
    precondition(buffer.append(Data("\nabc\n".utf8), limit: 4) == [Data("1234".utf8), Data("abc".utf8)])
    guard case .ready = Reply(Data("READY".utf8)) else { preconditionFailure("READY") }
    guard case .audio(let audio) = Reply(Data("AUDIO UklG".utf8)), audio == Data("RIF".utf8) else {
      preconditionFailure("AUDIO")
    }
    for bad in ["AUDIO *", "ERROR", "", "READY "] {
      guard case .failed = Reply(Data(bad.utf8)) else { preconditionFailure("Accepted " + bad) }
    }
    print("Modes, tags, voices, sentence parts and worker replies OK")
  }
}
