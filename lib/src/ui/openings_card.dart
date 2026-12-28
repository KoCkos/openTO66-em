/// Ana ekrandaki "Açık bırakılanlar" kartı ve onu besleyen "son görülen" özeti.
///
/// Araçta yalnızca ön sağ camın ve bagajın baytı gözlendi; diğer cam ve kapı
/// eşlemeleri VARSAYIM (bkz. ble/car_status.dart).
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/car_status.dart';
import '../charging/charge_format.dart';
import '../diag/diag_log.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import 'drive_format.dart';
import 'ui_providers.dart';

/// Son doğrulanmış açık cam/kapı özeti. Araçtan hiç durum gelmediyse null.
final lastOpeningsProvider =
    NotifierProvider.autoDispose<LastOpenings, CarOpenings?>(LastOpenings.new);

class LastOpenings extends AutoDisposeNotifier<CarOpenings?> {
  @override
  CarOpenings? build() {
    // Araç değişince ya da çıkışta eski aracın bilgisi taşınmaz.
    ref.watch(selectedVehicleProvider.select((v) => v?.vin));
    // Bağlantı kopunca denetleyici durumu siler; "son görülen" uygulama açık
    // kaldığı sürece burada durur.
    ref.keepAlive();
    ref.listen(verifiedCarStatusProvider, (_, next) {
      final v = next.valueOrNull;
      if (v != null) {
        state = CarOpenings.fromStatus(v.status, v.receivedAt);
        _log(v.status);
      }
    });
    return null;
  }

  String? _logged;

  /// Eşleme araçta tam doğrulanmadı: hangi baytın değiştiği günlükten görülsün.
  void _log(CarStatus c) {
    final line =
        'kapı ${c.ajarDriver} ${c.ajarCoDriver} ${c.ajarRearLeft} '
        '${c.ajarRearRight}, bagaj ${c.ajarTrunkLid}, cam ${c.windowFrontLeft} '
        '${c.windowFrontRight} ${c.windowRearLeft} ${c.windowRearRight}';
    if (line == _logged) return;
    _logged = line;
    DiagLog.instance.add('ARAÇ BLUETOOTH', line);
  }
}

/// Açık cam/kapı özeti. Yalnızca [CarOpenings.anyOpen] iken gösterilir.
/// [live] bağlıyken "Canlı", değilse "Son görülen HH:MM" (bugün değilse günü de).
class OpeningsCard extends StatelessWidget {
  const OpeningsCard({
    super.key,
    required this.openings,
    required this.live,
    required this.now,
  });

  final CarOpenings openings;
  final bool live;
  final DateTime now;

  String get _freshness {
    if (live) return 'Canlı';
    final at = openings.at.toLocal();
    final today = DateUtils.isSameDay(at, now.toLocal());
    return 'Son görülen '
        '${today ? fmtClockHm(at) : fmtDayTime(at, now: now)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlassCard(
      key: const Key('openings_card'),
      color: Color.alphaBlend(t.orange.withValues(alpha: .07), t.card),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: t.orange.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  CupertinoIcons.exclamationmark_triangle_fill,
                  size: 16,
                  color: t.orange,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Açık bırakılanlar', style: t.rowTitle),
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: live ? t.green : t.label3,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            _freshness,
                            key: const Key('openings_freshness'),
                            style: t.rowSub.copyWith(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          for (final w in openings.windows)
            _OpeningLine(
              label: '${w.label} cam',
              value: '%${w.percent} açık',
              fraction: w.percent / 100,
            ),
          for (final d in openings.doors) _OpeningLine(label: d, value: 'açık'),
        ],
      ),
    );
  }
}

/// Tek satır: ad, (camlarda) ne kadar açık olduğunu gösteren çubuk ve değer.
class _OpeningLine extends StatelessWidget {
  const _OpeningLine({required this.label, required this.value, this.fraction});

  final String label;
  final String value;

  /// 0–1; kapılarda null (yüzde bilgisi yok).
  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          children: [
            Expanded(child: Text(label, style: t.body.copyWith(fontSize: 14))),
            if (fraction case final f?) ...[
              const SizedBox(width: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: SizedBox(
                  width: 76,
                  height: 6,
                  child: ColoredBox(
                    color: t.orange.withValues(alpha: .18),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: f.clamp(0.0, 1.0),
                      child: ColoredBox(color: t.orange),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 66),
              child: Text(value, textAlign: TextAlign.end, style: t.rowSub),
            ),
          ],
        ),
      ),
    );
  }
}
