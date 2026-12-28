/// Oturumun aracına bulut erişimi: durum, özet ve klima komutu.
library;

import '../cloud/api_client.dart';
import '../cloud/climate_grpc.dart';
import '../cloud/climate_service.dart';
import '../cloud/models.dart';
import '../cloud/vehicle_service.dart';
import '../cloud/vin_service.dart';
import '../core/api_profile.dart';
import '../core/feature_flags.dart';
import 'climate_engine.dart';
import 'climate_runner.dart';

/// [token] geçerli erişim token'ını verir; oturum yoksa [ClimateGone] atar.
/// Araç yalnızca anahtarıyla bulunur; bulunamazsa başka araca geçilmez.
ClimateOpener cloudClimateOpener({
  required Future<String> Function() token,
  FeatureFlags Function() flags = _flags,
}) => (vehicleKey) async {
  if (ApiProfile.active == null) {
    throw const ClimateGone(ClimateEnd.noSession);
  }
  ApiClient? api;
  try {
    await token();
    api = ApiClient(tokenProvider: token);
    final lists = await VinService(api).fetchVinLists();
    final entry = lists.byKey(vehicleKey);
    if (entry == null) throw const ClimateGone(ClimateEnd.noVehicle);
    return _CloudVehicle(
      api,
      entry,
      ClimateService(ClimateGrpcClient(tokenProvider: token, readFlags: flags)),
    );
  } on ClimateGone {
    api?.close();
    rethrow;
  } on Object {
    api?.close();
    return null;
  }
};

FeatureFlags _flags() => const FeatureFlags();

class _CloudVehicle implements ClimateVehicle {
  _CloudVehicle(this._api, this._entry, this._climate);

  final ApiClient _api;
  final VinEntry _entry;
  final ClimateService _climate;

  @override
  Future<ClimateStatus> status() => _climate.fetchStatus(_entry.vin);

  @override
  Future<VehicleCheck> check() async {
    final s = await VehicleService(_api).fetchSummary(_entry);
    return VehicleCheck(
      battery: s.batteryPercent,
      charging: s.isCharging,
      status: s.vehicleStatus,
      syncedAt: DateTime.tryParse(s.lastSyncAt ?? ''),
    );
  }

  @override
  Future<ClimateCommandOutcome> send(bool activate, double target) =>
      _climate.sendCommand(_entry.vin, activate, target);

  @override
  Future<void> close() async => _api.close();
}
