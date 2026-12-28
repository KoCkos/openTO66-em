import CoreBluetooth
import Flutter
import UIKit

/// `dev.opento66/bluetooth`: iOS Bluetooth iznini ister, radyo durumunu bildirir
/// ve telefona zaten bağlı olan cihazları listeler.
///
/// `request` yanıtları: `granted`, `denied`, `off`, `unsupported`. İzin daha önce
/// sorulmadıysa sistem penceresi açılır ve kullanıcı seçene kadar beklenir.
///
/// `deviceLocked`: telefon kilitliyse `true`.
///
/// `connected` (argüman: servis UUID'si): o servisi sunan, telefona bağlı
/// cihazlar; `{id, name}` listesi. Bağlı cihaz reklam yapmadığı için taramada
/// görünmez.
final class BluetoothAccessPlugin: NSObject, CBCentralManagerDelegate {
  private static let shared = BluetoothAccessPlugin()

  private var central: CBCentralManager?
  private var pending: [FlutterResult] = []
  private var activeObserver: NSObjectProtocol?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "dev.opento66/bluetooth", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "deviceLocked":
        // Korumalı veri yalnız telefonun kilidi açıkken erişilebilir.
        result(!UIApplication.shared.isProtectedDataAvailable)
      case "request":
        shared.request(result)
      case "connected":
        // CBUUID geçersiz metinde uygulamayı düşürür; önce denetlenir.
        guard let text = call.arguments as? String, isServiceUUID(text) else {
          result([[String: String]]())
          return
        }
        ConnectedLookup(service: CBUUID(string: text), result: result).start()
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func isServiceUUID(_ text: String) -> Bool {
    if UUID(uuidString: text) != nil { return true }
    return (text.count == 4 || text.count == 8) && text.allSatisfy { $0.isHexDigit }
  }

  private func request(_ result: @escaping FlutterResult) {
    pending.append(result)
    guard central == nil else { return }
    // Yöneticiyi oluşturmak, izin henüz sorulmadıysa sistem penceresini açar.
    central = CBCentralManager(
      delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    // Reddetme durumunda yeni bir durum bildirimi gelmeyebilir; pencere
    // kapanınca uygulama yeniden etkinleşir ve karar o anda okunur.
    activeObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.resolve() }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) { resolve() }

  private func resolve() {
    guard let central else { return }
    switch CBManager.authorization {
    case .notDetermined:
      return
    case .denied, .restricted:
      finish("denied")
    case .allowedAlways:
      switch central.state {
      case .poweredOn: finish("granted")
      case .poweredOff: finish("off")
      case .unsupported: finish("unsupported")
      case .unknown, .resetting, .unauthorized: return
      @unknown default: return
      }
    @unknown default:
      finish("denied")
    }
  }

  private func finish(_ answer: String) {
    central?.delegate = nil
    central = nil
    if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    activeObserver = nil
    let waiting = pending
    pending = []
    waiting.forEach { $0(answer) }
  }
}

/// Tek bir `connected` sorgusu. Yanıt ana kuyrukta, tam bir kez verilir.
private final class ConnectedLookup: NSObject, CBCentralManagerDelegate {
  private let service: CBUUID
  private var result: FlutterResult?
  private var central: CBCentralManager?
  /// Yanıt verilene kadar nesneyi ayakta tutar.
  private var retained: ConnectedLookup?

  init(service: CBUUID, result: @escaping FlutterResult) {
    self.service = service
    self.result = result
    super.init()
  }

  func start() {
    retained = self
    central = CBCentralManager(
      delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    // Yönetici hazır olmazsa boş liste döner; tarama bekletilmez.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.finish() }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    if central.state != .unknown && central.state != .resetting { finish() }
  }

  private func finish() {
    guard let answer = result else { return }
    result = nil
    var found: [[String: String]] = []
    if let central, central.state == .poweredOn {
      found = central.retrieveConnectedPeripherals(withServices: [service]).map {
        ["id": $0.identifier.uuidString, "name": $0.name ?? ""]
      }
    }
    central?.delegate = nil
    central = nil
    answer(found)
    retained = nil
  }
}
