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
    print("Modes, tags, automatic and fixed voices OK")
  }
}
