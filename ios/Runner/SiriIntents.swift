import AppIntents

/// Siri ve Kestirmeler eylemleri (docs/SIRI.md). İşin tamamı Dart tarafındadır
/// (lib/src/siri/siri_actions.dart); buradaki adlar onunla aynı olmalıdır.
///
/// Cümle eklenince ya da değişince tr.lproj/AppShortcuts.strings da güncellenir.
/// Apple uygulama başına en çok 10 kısayola ve tek sağlayıcıya izin verir.

@available(iOS 16.0, *)
enum KlimaSicakligi: Int, AppEnum {
  case d16 = 16
  case d17, d18, d19, d20, d21, d22, d23, d24, d25, d26, d27, d28, d29, d30

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Sıcaklık"

  static var caseDisplayRepresentations: [KlimaSicakligi: DisplayRepresentation] = [
    .d16: "16 derece",
    .d17: "17 derece",
    .d18: "18 derece",
    .d19: "19 derece",
    .d20: "20 derece",
    .d21: "21 derece",
    .d22: "22 derece",
    .d23: "23 derece",
    .d24: "24 derece",
    .d25: "25 derece",
    .d26: "26 derece",
    .d27: "27 derece",
    .d28: "28 derece",
    .d29: "29 derece",
    .d30: "30 derece",
  ]
}

@available(iOS 16.0, *)
struct KlimaAcIntent: AppIntent {
  static var title: LocalizedStringResource = "Klimayı aç"
  static var description = IntentDescription("Klimayı seçilen sıcaklıkta ya da uygulamadaki hedefte açar.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  @Parameter(title: "Sıcaklık")
  var temperature: KlimaSicakligi?

  static var parameterSummary: some ParameterSummary {
    Summary("Klimayı aç: \(\.$temperature)")
  }

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("klimaAc", temperature: temperature?.rawValue)
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct KlimaKapatIntent: AppIntent {
  static var title: LocalizedStringResource = "Klimayı kapat"
  static var description = IntentDescription("Klimayı kapatır.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("klimaKapat")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct BataryaDurumuIntent: AppIntent {
  static var title: LocalizedStringResource = "Batarya durumu"
  static var description = IntentDescription("Batarya yüzdesini ve menzili söyler.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("bataryaDurumu")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct SarjBitisiIntent: AppIntent {
  static var title: LocalizedStringResource = "Şarj ne zaman biter"
  static var description = IntentDescription("Şarj hedefine tahmini varış saatini söyler.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("sarjBitisi")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct KilitleIntent: AppIntent {
  static var title: LocalizedStringResource = "Aracı kilitle"
  static var description = IntentDescription("Yakındaki aracı Bluetooth ile kilitler.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("kilitle")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct KilitAcIntent: AppIntent {
  static var title: LocalizedStringResource = "Kilidi aç"
  static var description = IntentDescription("Yakındaki aracın kilidini Bluetooth ile açar.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("kilitAc")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct BagajAcIntent: AppIntent {
  static var title: LocalizedStringResource = "Bagajı aç"
  static var description = IntentDescription("Yakındaki aracın bagajını Bluetooth ile açar.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("bagajAc")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct BagajKapatIntent: AppIntent {
  static var title: LocalizedStringResource = "Bagajı kapat"
  static var description = IntentDescription("Yakındaki aracın bagajını Bluetooth ile kapatır.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("bagajKapat")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct AracCalistirIntent: AppIntent {
  static var title: LocalizedStringResource = "Aracı çalıştır"
  static var description = IntentDescription("Onayınızı alıp yakındaki aracı Bluetooth ile çalıştırır.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    // Vazgeçilirse burada çıkılır; araca bir şey gönderilmez.
    try await requestConfirmation(result: .result(dialog: "Araç çalıştırılsın mı?"))
    let speech = await SiriBridge.shared.run("aracCalistir")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct AracDurumuIntent: AppIntent {
  static var title: LocalizedStringResource = "Araç durumu"
  static var description = IntentDescription("Bilinen kilit durumunu ve sıcaklıkları söyler.")
  static var openAppWhenRun: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let speech = await SiriBridge.shared.run("aracDurumu")
    return .result(dialog: "\(speech)")
  }
}

@available(iOS 16.0, *)
struct AracKisayollari: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: KlimaAcIntent(),
      phrases: [
        "\(.applicationName) ile klimayı aç",
        "\(.applicationName) ile aracı ısıt",
        "\(.applicationName) ile aracı soğut",
        "\(.applicationName) klimasını aç",
        "\(.applicationName) ısıt",
        "\(.applicationName) klimasını \(\.$temperature) yap",
        "\(.applicationName) ile klimayı \(\.$temperature) yap",
      ],
      shortTitle: "Klimayı aç",
      systemImageName: "thermometer.sun"
    )
    AppShortcut(
      intent: KlimaKapatIntent(),
      phrases: [
        "\(.applicationName) ile klimayı kapat",
        "\(.applicationName) klimasını kapat",
        "\(.applicationName) ile ısıtmayı kapat",
      ],
      shortTitle: "Klimayı kapat",
      systemImageName: "power"
    )
    AppShortcut(
      intent: BataryaDurumuIntent(),
      phrases: [
        "\(.applicationName) şarjı kaç",
        "\(.applicationName) ile batarya durumu",
        "\(.applicationName) menzili kaç",
        "\(.applicationName) bataryası yüzde kaç",
      ],
      shortTitle: "Batarya durumu",
      systemImageName: "battery.75"
    )
    AppShortcut(
      intent: SarjBitisiIntent(),
      phrases: [
        "\(.applicationName) şarjı ne zaman biter",
        "\(.applicationName) ile şarj ne zaman biter",
        "\(.applicationName) şarj bitiş saati",
      ],
      shortTitle: "Şarj ne zaman biter",
      systemImageName: "bolt.fill"
    )
    AppShortcut(
      intent: KilitleIntent(),
      phrases: [
        "\(.applicationName) ile aracı kilitle",
        "\(.applicationName) kilitle",
        "\(.applicationName) kapılarını kilitle",
      ],
      shortTitle: "Aracı kilitle",
      systemImageName: "lock.fill"
    )
    AppShortcut(
      intent: KilitAcIntent(),
      phrases: [
        "\(.applicationName) ile kilidi aç",
        "\(.applicationName) kilidini aç",
        "\(.applicationName) ile aracın kilidini aç",
      ],
      shortTitle: "Kilidi aç",
      systemImageName: "lock.open.fill"
    )
    AppShortcut(
      intent: BagajAcIntent(),
      phrases: [
        "\(.applicationName) ile bagajı aç",
        "\(.applicationName) bagajını aç",
      ],
      shortTitle: "Bagajı aç",
      systemImageName: "car.fill"
    )
    AppShortcut(
      intent: BagajKapatIntent(),
      phrases: [
        "\(.applicationName) ile bagajı kapat",
        "\(.applicationName) bagajını kapat",
      ],
      shortTitle: "Bagajı kapat",
      systemImageName: "car"
    )
    AppShortcut(
      intent: AracCalistirIntent(),
      phrases: [
        "\(.applicationName) ile aracı çalıştır",
        "\(.applicationName) çalıştır",
      ],
      shortTitle: "Aracı çalıştır",
      systemImageName: "key.fill"
    )
    AppShortcut(
      intent: AracDurumuIntent(),
      phrases: [
        "\(.applicationName) durumu",
        "\(.applicationName) ile araç durumu",
        "\(.applicationName) içi kaç derece",
      ],
      shortTitle: "Araç durumu",
      systemImageName: "info.circle"
    )
  }
}
