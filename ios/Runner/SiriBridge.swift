import Flutter
import UIKit
import os

/// Siri ve Kestirmeler isteklerini Dart tarafına taşır (lib/src/siri).
///
/// Uygulamanın kendi motoru varsa istek ona verilir. Uygulama ekransız açıldıysa
/// tek bir küçük motor açılır; motoru `WatchInbox` tutar, böylece saat ile Siri
/// aynı motoru paylaşır ve iki ekransız motor Bluetooth'u ve oturumu aynı anda
/// kullanmaz. Siri isteği sürerken ekran açılırsa istek bitene kadar ekransız
/// motor kapatılmaz; yeni istekler uygulamanın motoruna gider.
///
/// İstek ve yanıt loglanmaz. Bütün durum ana iş parçacığında değişir.
final class SiriBridge {
  static let shared = SiriBridge()

  /// Dart'a tanınan süre; araç komutu bundan sonra gönderilmez.
  private static let dartTime: TimeInterval = 20
  /// Her durumda cevap verilen süre.
  private static let totalTime: TimeInterval = 24
  /// Ekranın ve motorunun kendiliğinden açılması için tanınan süre.
  private static let sceneGrace: TimeInterval = 1.5

  private static let timedOut =
    "Yanıt zamanında alınamadı. Sonucu uygulamadan ya da araçtan kontrol edin."
  private static let failed = "İşlem yapılamadı. Uygulamayı açıp deneyin."

  private final class Request {
    let action: String
    let temperature: Int?
    let deadline: Date
    var completion: ((String) -> Void)?
    var task = UIBackgroundTaskIdentifier.invalid
    var onOwnEngine = false

    init(action: String, temperature: Int?, deadline: Date, completion: @escaping (String) -> Void) {
      self.action = action
      self.temperature = temperature
      self.deadline = deadline
      self.completion = completion
    }
  }

  private let log = Logger(subsystem: "dev.opento66", category: "siri")
  private var waiting: [Request] = []
  private var running: [Request] = []
  private var appChannel: FlutterMethodChannel?
  private var appReady = false
  private var ownChannel: FlutterMethodChannel?
  private var ownReady = false

  /// Ekransız motor Siri için gerekli; `WatchInbox` onu bu sırada kapatmaz.
  var usesOwnEngine: Bool {
    return running.contains(where: { $0.onOwnEngine }) || (appChannel == nil && !waiting.isEmpty)
  }

  /// `didInitializeImplicitFlutterEngine` içinde çağrılır.
  func attachApp(to messenger: FlutterBinaryMessenger) {
    appReady = false
    appChannel = makeChannel(on: messenger) { [weak self] in
      self?.appReady = true
      self?.flush()
    }
  }

  /// `WatchInbox` ekransız motoru açınca çağırır.
  func attachOwn(to messenger: FlutterBinaryMessenger) {
    ownReady = false
    ownChannel = makeChannel(on: messenger) { [weak self] in
      self?.ownReady = true
      self?.flush()
    }
  }

  func detachOwn() {
    ownChannel?.setMethodCallHandler(nil)
    ownChannel = nil
    ownReady = false
  }

  /// İsteği uygular ve söylenecek cümleyi döndürür. Hata fırlatmaz.
  @MainActor
  func run(_ action: String, temperature: Int? = nil) async -> String {
    return await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
      self.start(action, temperature: temperature) { speech in
        continuation.resume(returning: speech)
      }
    }
  }

  private func start(_ action: String, temperature: Int?, completion: @escaping (String) -> Void) {
    let request = Request(
      action: action, temperature: temperature,
      deadline: Date().addingTimeInterval(Self.dartTime), completion: completion)
    request.task = UIApplication.shared.beginBackgroundTask(withName: "siri") { [weak self] in
      self?.finish(request, Self.timedOut)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.totalTime) { [weak self] in
      self?.finish(request, Self.timedOut)
    }
    waiting.append(request)
    flush()
    if !waiting.isEmpty && appChannel == nil {
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.sceneGrace) { [weak self] in
        self?.openOwnEngineIfNeeded()
      }
    }
  }

  /// Uygulamanın motoru varken ikinci bir motor açılmaz; hazır olması beklenir.
  private func openOwnEngineIfNeeded() {
    guard appChannel == nil, !waiting.isEmpty else { return }
    if ownChannel == nil, !WatchInbox.shared.openEngineForSiri() {
      log.error("Siri isteği için motor açılamadı.")
      for request in waiting { finish(request, Self.failed) }
      return
    }
    flush()
  }

  /// Bekleyen istekleri dinleyen motora verir.
  private func flush() {
    let channel: FlutterMethodChannel
    let own: Bool
    if appChannel != nil {
      guard appReady, let app = appChannel else { return }
      channel = app
      own = false
    } else {
      guard ownReady, let headless = ownChannel else { return }
      channel = headless
      own = true
    }
    let requests = waiting
    waiting.removeAll()
    for request in requests {
      request.onOwnEngine = own
      running.append(request)
      send(request, over: channel)
    }
  }

  private func send(_ request: Request, over channel: FlutterMethodChannel) {
    var arguments: [String: Any] = [
      "action": request.action,
      "deadline": Int(request.deadline.timeIntervalSince1970 * 1000),
    ]
    if let temperature = request.temperature { arguments["temperature"] = temperature }
    channel.invokeMethod("run", arguments: arguments) { [weak self] result in
      let speech = (result as? [String: Any])?["speech"] as? String
      self?.finish(request, speech ?? Self.failed)
    }
  }

  /// Her istek yalnızca bir kez yanıtlanır.
  private func finish(_ request: Request, _ speech: String) {
    guard let completion = request.completion else { return }
    request.completion = nil
    waiting.removeAll { $0 === request }
    running.removeAll { $0 === request }
    completion(speech)
    // Motor, kendi yanıtını işlerken kapatılmasın diye sonraki turda.
    DispatchQueue.main.async {
      WatchInbox.shared.siriDone()
      if request.task != .invalid {
        UIApplication.shared.endBackgroundTask(request.task)
        request.task = .invalid
      }
    }
  }

  private func makeChannel(
    on messenger: FlutterBinaryMessenger, ready: @escaping () -> Void
  ) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: "dev.opento66/siri", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "ready" else { return result(FlutterMethodNotImplemented) }
      result(nil)
      ready()
    }
    return channel
  }
}
