/// Klima oturumu sağlayıcıları. Varsayılan boştur; uygulama açılışta doldurur
/// (bkz. `climate_entry.dart`).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'climate_sessions.dart';
import 'climate_store.dart';

final climateSessionsProvider = ChangeNotifierProvider<ClimateSessions?>(
  (ref) => null,
);

/// Düğme ile otomatik tarafın aynı anda komut göndermesini önler.
final climateSendLockProvider = Provider<ClimateLock?>((ref) => null);
