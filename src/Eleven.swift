import AppKit
import Foundation

/// One in-memory request at a time. Call from the main thread.
final class Eleven: NSObject, URLSessionDataDelegate {
  private static let limit = 8 * 1024 * 1024
  private var session: URLSession?
  private var task: URLSessionDataTask?
  private var completion: ((Data?) -> Void)?
  private var audio = Data()
  private var expectedLength: Int64 = -1

  func request(_ text: String, key: String, completion: @escaping (Data?) -> Void) {
    precondition(Thread.isMainThread)
    cancel()
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          text.unicodeScalars.count <= 350,
          text.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0)
              && !CharacterSet.illegalCharacters.contains($0)
              && !CharacterSet.newlines.contains($0)
          }),
          !key.isEmpty,
          key.utf8.allSatisfy({ (33...126).contains($0) }),
          let url = URL(string:
            "https://api.elevenlabs.io/v1/text-to-speech/JBFqnCBsd6RMkjVDRZzb?output_format=mp3_44100_128"),
          let body = try? JSONSerialization.data(withJSONObject: [
            "text": text, "model_id": "eleven_multilingual_v2",
          ]) else {
      completion(nil)
      return
    }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 45
    configuration.waitsForConnectivity = false
    configuration.httpMaximumConnectionsPerHost = 1

    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: 30)
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue(key, forHTTPHeaderField: "xi-api-key")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
    request.httpShouldHandleCookies = false

    self.completion = completion
    let session = URLSession(configuration: configuration, delegate: self,
                             delegateQueue: OperationQueue.main)
    self.session = session
    let task = session.dataTask(with: request)
    self.task = task
    task.resume()
  }

  /// Cancellation intentionally drops the old callback. The caller owns queue state.
  func cancel() {
    precondition(Thread.isMainThread)
    completion = nil
    task?.cancel()
    task = nil
    session?.invalidateAndCancel()
    session = nil
    audio = Data()
    expectedLength = -1
  }

  private func finish(_ result: Data?) {
    let callback = completion
    completion = nil
    task = nil
    let previous = session
    session = nil
    audio = Data()
    expectedLength = -1
    previous?.invalidateAndCancel()
    callback?(result)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                  didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    guard session === self.session, dataTask === task else {
      completionHandler(.cancel)
      return
    }
    guard let response = response as? HTTPURLResponse,
          response.statusCode == 200,
          response.mimeType?.lowercased() == "audio/mpeg",
          response.expectedContentLength <= Int64(Self.limit) else {
      completionHandler(.cancel)
      finish(nil)
      return
    }
    expectedLength = response.expectedContentLength
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                  didReceive data: Data) {
    guard session === self.session, dataTask === task else { return }
    guard data.count <= Self.limit - audio.count else {
      finish(nil)
      return
    }
    audio.append(data)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask,
                  didCompleteWithError error: Error?) {
    guard session === self.session, task === self.task else { return }
    let mp3 = audio.count >= 4 && (
      audio.starts(with: [0x49, 0x44, 0x33])
        || (audio[audio.startIndex] == 0xFF && audio[audio.startIndex + 1] & 0xE0 == 0xE0))
    guard error == nil, mp3,
          expectedLength < 0 || expectedLength == Int64(audio.count) else {
      finish(nil)
      return
    }
    finish(audio)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest,
                  completionHandler: @escaping (URLRequest?) -> Void) {
    // Never forward the API key or speech to a redirected destination.
    completionHandler(nil)
  }

  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
      completionHandler(.performDefaultHandling, nil)
    } else {
      completionHandler(.cancelAuthenticationChallenge, nil)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                  willCacheResponse proposedResponse: CachedURLResponse,
                  completionHandler: @escaping (CachedURLResponse?) -> Void) {
    completionHandler(nil)
  }

  static func askForKey() -> String? {
    precondition(Thread.isMainThread)
    let alert = NSAlert()
    alert.messageText = "Enable ElevenLabs?"
    alert.informativeText = "All speech you submit will be sent to ElevenLabs until you disable it or quit this app. Requests may use credits. The API key is kept only in memory for this session."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Enable ElevenLabs")
    alert.buttons[0].keyEquivalent = "\r"
    alert.buttons[1].keyEquivalent = ""
    let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
    field.placeholderString = "ElevenLabs API key"
    field.setAccessibilityLabel("ElevenLabs API key")
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    defer { field.stringValue = "" }
    guard alert.runModal() == .alertSecondButtonReturn else { return nil }
    let key = field.stringValue
    guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
    return key
  }
}
