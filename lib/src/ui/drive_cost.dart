/// Sürüş enerjisinin tahmini maliyeti: hesap ve açıklama kartı.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../charging/charge_format.dart';
import '../charging/price_dialog.dart';
import '../widgets/note_card.dart';

/// Tahmini maliyet (₺). Fiyat ya da enerji bilinmiyorsa null. Negatif enerji
/// (inişte geri kazanım) için de null: eksi tutar gösterilmez.
double? energyCost(double? kwh, double? pricePerKwh) {
  if (kwh == null || pricePerKwh == null || kwh < 0) return null;
  return kwh * pricePerKwh;
}

/// Dönemin toplam enerjisi: mesafe × ortalama tüketim. Biri yoksa null.
double? periodEnergyKwh(double? totalKm, double? avgKwhPer100Km) {
  if (totalKm == null || avgKwhPer100Km == null) return null;
  return totalKm * avgKwhPer100Km / 100;
}

/// "≈ 14,50 ₺"; enerji bilinmiyorsa "—", negatifse "Geri kazanım".
String fmtCostOrDash(double? kwh, double pricePerKwh) {
  if (kwh != null && kwh < 0) return 'Geri kazanım';
  final cost = energyCost(kwh, pricePerKwh);
  return cost == null ? '—' : '≈ ${fmtLira(cost)}';
}

/// Fiyat varsa tahminin kapsamını açıklar; yoksa fiyat girmeye çağırır.
class DriveCostNote extends ConsumerWidget {
  const DriveCostNote({super.key, required this.price});

  final double? price;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final price = this.price;
    if (price != null) {
      return NoteCard(
        key: const Key('drive_cost_note'),
        text:
            'Maliyet tahminidir: ${fmtDecimal(price, digits: 2)} ₺/kWh fiyatı '
            'geçmiştekiler dahil tüm sürüşlere uygulanır; şarj kayıpları '
            'dahil değildir.',
      );
    }
    return Semantics(
      button: true,
      child: GestureDetector(
        key: const Key('drive_price_hint'),
        behavior: HitTestBehavior.opaque,
        onTap: () => editElectricityPrice(context, ref),
        child: const NoteCard(
          icon: CupertinoIcons.money_dollar_circle,
          text: 'Maliyeti görmek için elektrik fiyatı gir',
        ),
      ),
    );
  }
}
