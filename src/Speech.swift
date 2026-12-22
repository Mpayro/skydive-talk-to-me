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

/// Sentences to render one by one, so the first is heard before the rest is ready.
/// Very short ones stay attached to a neighbor because the model reads them poorly alone.
func speechParts(_ text: String) -> [String] {
  let tokenizer = NLTokenizer(unit: .sentence)
  tokenizer.string = text
  var parts = [String]()
  for range in tokenizer.tokens(for: text.startIndex..<text.endIndex) {
    let sentence = text[range].trimmingCharacters(in: .whitespaces)
    if sentence.isEmpty { continue }
    if let previous = parts.last, previous.count < 24 || sentence.count < 24 {
      parts[parts.count - 1] = previous + " " + sentence
    } else {
      parts.append(sentence)
    }
  }
  // Never lose words to the tokenizer.
  let complete = parts.joined().filter { !$0.isWhitespace } == text.filter { !$0.isWhitespace }
  return complete && !parts.isEmpty ? parts : [text]
}

/// Splits worker output into lines, scanning each block only once.
struct LineBuffer {
  private(set) var pending = Data()

  mutating func append(_ block: Data, limit: Int = 32 * 1024 * 1024) -> [Data]? {
    var lines = [Data]()
    var start = block.startIndex
    while let end = block[start...].firstIndex(of: 10) {
      guard end - start <= limit - pending.count else { return nil }
      pending.append(block[start..<end])
      lines.append(pending)
      pending = Data()
      start = block.index(after: end)
    }
    guard block.endIndex - start <= limit - pending.count else { return nil }
    pending.append(block[start...])
    return lines
  }
}

enum Reply {
  case ready, audio(Data), failed

  init(_ line: Data) {
    if line == Data("READY".utf8) {
      self = .ready
    } else if line.starts(with: Data("AUDIO ".utf8)), let audio = Data(base64Encoded: line.dropFirst(6)) {
      self = .audio(audio)
    } else {
      self = .failed
    }
  }
}

func localVoice(_ choice: String, text: String) -> String {
  guard choice == "auto" else { return choice }
  let detector = NLLanguageRecognizer()
  detector.languageConstraints = [.english, .spanish]
  detector.processString(text)
  return detector.dominantLanguage == .spanish ? "ef_dora" : "af_heart"
}
