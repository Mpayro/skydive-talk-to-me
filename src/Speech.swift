import Foundation
import NaturalLanguage

enum Mode: Int, CaseIterable {
  case always, updates, attention
  var title: String { ["Talk to me", "Keep me posted", "Only when needed"][rawValue] }

  func sentence(_ raw: String) -> String? {
    var text = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    let level: Int
    if text.hasPrefix("[ask] ") { level = 2; text.removeFirst(6) }
    else if text.hasPrefix("[update] ") { level = 1; text.removeFirst(9) }
    else { level = 0 }
    return level >= rawValue && !text.isEmpty ? text : nil
  }
}

func localVoice(_ choice: String, text: String) -> String {
  guard choice == "auto" else { return choice }
  let detector = NLLanguageRecognizer()
  detector.languageConstraints = [.english, .spanish]
  detector.processString(text)
  return detector.dominantLanguage == .spanish ? "ef_dora" : "af_heart"
}
