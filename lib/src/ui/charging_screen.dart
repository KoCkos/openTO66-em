/// Şarj ekranı (`/vehicle/charging`): halka, durum, istatistikler, oturum
/// grafiği, tahmin hedefi, elektrik fiyatı, son şarjdan beri ve geçmiş.
///
/// SALT OKUNUR: şarj başlatma/durdurma, şarj limiti yazma gibi HİÇBİR komut
/// yoktur. Hedef % seçici yalnızca bu uygulamadaki tahmin içindir. Tüm değerler
/// aracın gönderdiği batarya verilerinden hesaplanır ve tahminidir.
library;

import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoSlider, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../charging/charge_estimator.dart';
import '../charging/charge_format.dart';
import '../charging/charge_models.dart';
import '../charging/charging_prefs.dart';
import '../charging/charging_providers.dart';
import '../charging/price_dialog.dart';
import '../cloud/models.dart';
import '../theme/app_theme.dart';
import '../widgets/car_stage.dart';
import '../widgets/charge_chart.dart';
import '../widgets/charge_ring.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_circle_button.dart';
import '../widgets/glass_dialog.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/status_chip.dart';
import 'appearance/appearance_providers.dart';
import 'charge_interruptions_screen.dart';
import 'charging_refresh_host.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

class ChargingScreen extends ConsumerWidget {
  const ChargingScreen({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(vehicleSummaryProvider);
    try {
      await ref.read(vehicleSummaryProvider.future);
    } catch (_) {
      // Hata gövdede gösterilir; otomatik tekrar yok.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final summaryAsync = ref.watch(vehicleSummaryProvider);
    final s = summaryAsync.valueOrNull;
    final snap = ref.watch(chargeSnapshotProvider);
    final store = ref.watch(chargeSessionStoreProvider);
    final prefs = ref.watch(chargingPrefsProvider);
    final now = ref.watch(clockProvider)();

    return ChargingRefreshHost(
      child: ScreenScaffold(
        tabTitle: 'Şarj',
        onRefresh: () => _refresh(ref),
        children: [
          if (summaryAsync.hasError && s == null)
            NoteCard(
              icon: CupertinoIcons.exclamationmark_triangle_fill,
              iconColor: t.red,
              text: friendlyError(summaryAsync.error!),
              actionLabel: 'Yenile',
              onAction: () => ref.invalidate(vehicleSummaryProvider),
            )
          else ...[
            // --- Araç: şarjdayken yandan, kapak açık ve fiş takılı ---
            if (snap?.isActive ?? false)
              CarStage(
                model: ref.watch(carModelProvider),
                color: ref.watch(carColorProvider),
                charging: true,
              ),
            // --- Halka + durum ---
            Center(
              child: ChargeRing(
                key: const Key('charge_ring'),
                percent: s?.batteryPercent,
                targetPercent: prefs.targetPercent,
                subtitle: s?.range == null ? null : fmtUnit(s!.range),
              ),
            ),
            const SizedBox(height: 10),
            Center(child: _StatusChips(snap: snap)),
            const SizedBox(height: 6),
            Center(
              child: Text(
                snap?.dataAt == null
                    ? (summaryAsync.isLoading ? 'Güncelleniyor…' : '—')
                    : 'Araç verisi ${fmtAgoAt(snap!.dataAt!, now: now)}',
                key: const Key('charge_data_age'),
                style: t.statLabel.copyWith(color: t.label3),
              ),
            ),
            const SizedBox(height: 14),

            // --- Batarya sıcaklığı: şarj sürmese de görünür ---
            if (s?.batteryTemperature case final temperature?) ...[
              GroupedList(
                inset: 14,
                children: [
                  ListRow(
                    key: const Key('charge_battery_temp'),
                    icon: CupertinoIcons.thermometer,
                    iconColor: RowIconColors.climate,
                    title: 'Batarya sıcaklığı',
                    value: fmtUnit(temperature, digits: 1),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],

            // --- Oturum: yalnızca şarj sürerken / fiş takılıyken ---
            if ((snap?.phase ?? ChargePhase.none) != ChargePhase.none) ...[
              _StatsGrid(snap: snap),
              const SectionLabel('Oturum'),
              _SessionChart(snap: snap, target: prefs.targetPercent),
            ],

            // --- Hedef seçici (YALNIZCA tahmin) ---
            const SectionLabel('Hedef şarj (tahmin)'),
            _TargetPicker(
              value: prefs.targetPercent,
              onChanged: (v) =>
                  ref.read(chargingPrefsProvider.notifier).setTarget(v),
            ),

            // --- Elektrik fiyatı ---
            const SizedBox(height: 12),
            GroupedList(
              inset: 14,
              children: [
                ListRow(
                  key: const Key('charge_price_row'),
                  icon: CupertinoIcons.tag_fill,
                  iconColor: RowIconColors.route,
                  title: 'Elektrik fiyatı',
                  value: _priceLabel(prefs),
                  chevron: true,
                  onTap: () => editElectricityPrice(context, ref),
                ),
              ],
            ),

            // --- Son şarjdan beri ---
            if (s?.lastChargeTrip != null) ...[
              const SectionLabel('Son şarjdan beri'),
              _LastChargeTrip(trip: s!.lastChargeTrip!),
            ],

            // --- Geçmiş oturumlar ---
            const SectionLabel('Geçmiş oturumlar'),
            _History(sessions: store.sessions, prefs: prefs, now: now),
          ],
          const SizedBox(height: 12),
          const NoteCard(
            key: Key('charge_info_note'),
            text:
                'Araç servisleri şarj gücü vermez; değerler aracın gönderdiği '
                'batarya verilerinden hesaplanır ve tahminidir.',
          ),
        ],
      ),
    );
  }
}

/// "4,86 ₺/kWh", iki fiyat varsa "AC 4,86 · DC 12,90 ₺".
String _priceLabel(ChargingPrefs p) {
  final ac = p.pricePerKwh;
  final dc = p.dcPricePerKwh;
  if (dc == null) {
    return ac == null ? 'Ekle' : '${fmtDecimal(ac, digits: 2)} ₺/kWh';
  }
  return [
    if (ac != null) 'AC ${fmtDecimal(ac, digits: 2)}',
    'DC ${fmtDecimal(dc, digits: 2)} ₺',
  ].join(' · ');
}

// ---------------------------------------------------------------------------
// Durum hapları
// ---------------------------------------------------------------------------

class _StatusChips extends StatelessWidget {
  const _StatusChips({required this.snap});

  final ChargeSnapshot? snap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = snap;
    if (s == null) return const SizedBox(height: 26);
    final status = switch (s.phase) {
      ChargePhase.charging when s.paused => const StatusChip(
        key: Key('charge_status_chip'),
        label: 'Şarj durakladı',
        icon: CupertinoIcons.pause_fill,
      ),
      ChargePhase.charging => StatusChip(
        key: const Key('charge_status_chip'),
        label: s.isPrecharge ? 'Şarj başlıyor' : 'Şarj oluyor',
        icon: CupertinoIcons.bolt_fill,
        color: t.green,
      ),
      ChargePhase.ready => const StatusChip(
        key: Key('charge_status_chip'),
        label: 'Şarja hazır',
        icon: CupertinoIcons.bolt_fill,
      ),
      ChargePhase.error => StatusChip(
        key: const Key('charge_status_chip'),
        label: 'Şarj hatası',
        icon: CupertinoIcons.exclamationmark_triangle_fill,
        color: t.red,
      ),
      ChargePhase.none => const StatusChip(
        key: Key('charge_status_chip'),
        label: 'Şarj etmiyor',
        icon: CupertinoIcons.bolt_slash_fill,
      ),
    };
    final typeLabel = !s.isCharging
        ? null
        : switch (s.type) {
            ChargeType.ac => 'AC · yavaş',
            ChargeType.dc => 'DC · hızlı',
            ChargeType.unknown => s.paused ? null : 'Ölçülüyor',
          };
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      children: [
        status,
        if (typeLabel != null)
          StatusChip(key: const Key('charge_type_chip'), label: typeLabel),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// İstatistik ızgarası (2 sütun)
// ---------------------------------------------------------------------------

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.snap});

  final ChargeSnapshot? snap;

  @override
  Widget build(BuildContext context) {
    final s = snap;
    final charging = s?.isActive ?? false;
    const (String?, String?) dash = (null, null);
    (String?, String?) cell(String? value, [String? unit]) => (value, unit);

    final power = s?.powerKw;
    final rate = s?.rangeRateKmPerHour;
    final eta = s?.eta;
    final tot = s?.totals ?? SessionTotals.empty;

    final cells = <_Cell>[
      _Cell(
        key: 'power',
        label: 'Güç',
        value: power != null
            ? cell(fmtDecimal(power), 'kW')
            : (charging ? cell('Ölçülüyor…') : dash),
      ),
      _Cell(
        key: 'rate',
        label: 'Menzil hızı',
        value: rate != null ? cell('+${rate.round()}', 'km/sa') : dash,
      ),
      _Cell(
        key: 'remaining',
        label: s == null ? 'Kalan süre' : 'Kalan süre (%${s.targetPercent})',
        value: eta != null ? cell(fmtDuration(eta.remaining)) : dash,
      ),
      _Cell(
        key: 'finish',
        label: 'Bitiş saati',
        value: eta != null ? cell('~${fmtClock(eta.finishAt)}') : dash,
      ),
      _Cell(
        key: 'energy',
        label: 'Eklenen enerji',
        value: tot.addedKwh != null
            ? cell('+${fmtDecimal(tot.addedKwh!)}', 'kWh')
            : dash,
      ),
      _Cell(
        key: 'range',
        label: 'Eklenen menzil',
        value: tot.addedKm != null
            ? cell('+${tot.addedKm!.round()}', 'km')
            : dash,
      ),
      if (s?.pricePerKwh != null) ...[
        _Cell(
          key: 'cost',
          label: 'Maliyet (tahmini)',
          value: tot.cost != null
              ? cell('≈ ${fmtDecimal(tot.cost!)}', '₺')
              : dash,
        ),
        _Cell(
          key: 'elapsed',
          label: 'Geçen süre',
          value: tot.elapsed != null && tot.elapsed! > Duration.zero
              ? cell(fmtDuration(tot.elapsed))
              : dash,
        ),
      ],
    ];

    final t = context.tokens;
    final rows = <Widget>[];
    for (var i = 0; i < cells.length; i += 2) {
      if (i > 0) {
        rows.add(Container(height: 0.5, color: t.separator));
      }
      rows.add(
        IntrinsicHeight(
          child: Row(
            children: [
              Expanded(child: cells[i].build(context, first: true)),
              Expanded(
                child: i + 1 < cells.length
                    ? cells[i + 1].build(context, first: false)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return GlassCard(
      key: const Key('charge_stats'),
      child: Column(children: rows),
    );
  }
}

class _Cell {
  const _Cell({required this.key, required this.label, required this.value});

  final String key;
  final String label;
  final (String?, String?) value;

  Widget build(BuildContext context, {required bool first}) {
    final t = context.tokens;
    final (v, unit) = value;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: first
            ? null
            : Border(left: BorderSide(color: t.separator, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.statLabel),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: v ?? '—', style: t.statValue),
                if (v != null && unit != null)
                  TextSpan(text: ' $unit', style: t.statUnit),
              ],
            ),
            key: Key('charge_stat_$key'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Oturum grafiği
// ---------------------------------------------------------------------------

class _SessionChart extends StatelessWidget {
  const _SessionChart({required this.snap, required this.target});

  final ChargeSnapshot? snap;
  final int target;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = snap;
    final samples = s?.run.samples ?? const <ChargeSample>[];
    final hasData = chargeChartHasData(samples);
    final inter = s?.interruptions ?? const <ChargeInterruption>[];
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _chartBody(context, s, samples, hasData),
          // Oturum varsa kesinti özeti; dokununca ayrıntı sayfası.
          if (s != null && s.isCharging)
            GestureDetector(
              key: const Key('charge_interruptions_row'),
              behavior: HitTestBehavior.opaque,
              onTap: () => openChargeInterruptions(
                context,
                interruptions: inter,
                subtitle: 'Güncel şarj oturumu',
              ),
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    Icon(
                      inter.isEmpty
                          ? CupertinoIcons.checkmark_circle_fill
                          : CupertinoIcons.pause_circle_fill,
                      size: 15,
                      color: inter.isEmpty ? t.green : t.label2,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        interruptionSummary(inter),
                        key: const Key('charge_interruptions_text'),
                        style: t.rowSub.copyWith(fontSize: 13),
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 14,
                      color: t.label3,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _chartBody(
    BuildContext context,
    ChargeSnapshot? s,
    List<ChargeSample> samples,
    bool hasData,
  ) {
    final t = context.tokens;
    return hasData
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ChargeChart(
                key: const Key('charge_chart'),
                samples: samples,
                targetPercent: target,
                startKnown: s!.run.startKnown,
              ),
              if (!s.run.startKnown)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Oturumun başlangıcı bilinmiyor; ilk görülen örnekten '
                    'itibaren hesaplanır.',
                    style: t.statLabel.copyWith(color: t.label3),
                  ),
                ),
            ],
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              (s?.isCharging ?? false)
                  ? 'Grafik için araçtan birkaç örnek gelmesi gerekir.'
                  : 'Şu an şarj oturumu yok.',
              key: const Key('charge_chart_empty'),
              textAlign: TextAlign.center,
              style: t.bodySecondary.copyWith(fontSize: 13),
            ),
          );
  }
}

// ---------------------------------------------------------------------------
// Hedef seçici (yalnızca tahmin)
// ---------------------------------------------------------------------------

class _TargetPicker extends StatelessWidget {
  const _TargetPicker({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CupertinoSlidingSegmentedControl<int>(
            key: const Key('charge_target_segment'),
            // Özel değerde (ör. %95) hiçbir hazır seçenek işaretli değildir.
            groupValue: kChargeTargets.contains(value) ? value : null,
            backgroundColor: t.fill,
            thumbColor: t.segmentThumb,
            children: {
              for (final p in kChargeTargets)
                p: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('%$p', style: t.segmentLabel),
                ),
            },
            onValueChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
          const SizedBox(height: 8),
          _CustomTargetButton(value: value, onChanged: onChanged),
          const SizedBox(height: 8),
          Text(
            'Yalnızca bu uygulamanın tahmini ve bildirimi içindir; araçtaki '
            'şarj limitini değiştirmez. Araçta ayarlı değerin aynısını seçin.',
            key: const Key('charge_target_note'),
            style: t.note,
          ),
        ],
      ),
    );
  }
}

/// Seçili hedefi gösterir; dokununca tam yüzde ayarı açılır.
class _CustomTargetButton extends StatelessWidget {
  const _CustomTargetButton({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final custom = !kChargeTargets.contains(value);
    return Semantics(
      button: true,
      selected: custom,
      label: 'Hedef yüzde $value, başka bir değer seç',
      excludeSemantics: true,
      onTap: () => _open(context),
      child: GestureDetector(
        key: const Key('charge_target_custom'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(context),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: custom ? t.segmentThumb : t.fill,
            borderRadius: BorderRadius.circular(10),
            border: custom ? Border.all(color: t.blue) : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Text(
              custom ? 'Özel hedef: %$value · Değiştir' : 'Başka bir değer seç',
              textAlign: TextAlign.center,
              style: t.segmentLabel,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    final result = await showGlassDialog<int>(
      context,
      builder: (_) => _TargetDialog(initial: value),
    );
    if (result != null) onChanged(result);
  }
}

class _TargetDialog extends StatefulWidget {
  const _TargetDialog({required this.initial});

  final int initial;

  @override
  State<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends State<_TargetDialog> {
  late int _value = widget.initial;

  void _set(int v) =>
      setState(() => _value = v.clamp(kMinChargeTarget, kMaxChargeTarget));

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlassDialog(
      title: 'Hedef şarj',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GlassCircleButton(
                key: const Key('charge_target_minus'),
                icon: CupertinoIcons.minus,
                semanticLabel: 'Hedefi bir azalt',
                onPressed: () => _set(_value - 1),
              ),
              Text(
                '%$_value',
                key: const Key('charge_target_value'),
                style: t.navTitle,
              ),
              GlassCircleButton(
                key: const Key('charge_target_plus'),
                icon: CupertinoIcons.plus,
                semanticLabel: 'Hedefi bir artır',
                onPressed: () => _set(_value + 1),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: CupertinoSlider(
              key: const Key('charge_target_slider'),
              min: kMinChargeTarget.toDouble(),
              max: kMaxChargeTarget.toDouble(),
              divisions: kMaxChargeTarget - kMinChargeTarget,
              value: _value.toDouble(),
              onChanged: (v) => _set(v.round()),
            ),
          ),
        ],
      ),
      actions: [
        GlassDialogButton(
          label: 'Vazgeç',
          onPressed: () => Navigator.of(context).pop(),
        ),
        GlassDialogButton(
          key: const Key('charge_target_save'),
          label: 'Kaydet',
          primary: true,
          onPressed: () => Navigator.of(context).pop(_value),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Son şarjdan beri (lastChargeTrip)
// ---------------------------------------------------------------------------

class _LastChargeTrip extends StatelessWidget {
  const _LastChargeTrip({required this.trip});

  final TripInfo trip;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      ListRow(
        title: 'Mesafe',
        value: trip.distanceKm == null ? '—' : '${fmtNum(trip.distanceKm!)} km',
      ),
      ListRow(title: 'Süre', value: fmtDuration(trip.duration)),
      ListRow(
        title: 'Ortalama hız',
        value: trip.avgSpeedKmh == null
            ? '—'
            : '${fmtNum(trip.avgSpeedKmh!)} km/sa',
      ),
    ];
    return KeyedSubtree(
      key: const Key('charge_last_trip'),
      child: GroupedList(inset: 14, children: rows),
    );
  }
}

// ---------------------------------------------------------------------------
// Geçmiş oturumlar
// ---------------------------------------------------------------------------

class _History extends StatelessWidget {
  const _History({
    required this.sessions,
    required this.prefs,
    required this.now,
  });

  final List<ChargeSession> sessions;
  final ChargingPrefs prefs;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    // Bugünkü fiyatla tahmin; oturumla birlikte fiyat saklanmaz.
    String? cost(ChargeSession e) {
      final price = ChargeEstimator.priceFor(
        e.type,
        price: prefs.pricePerKwh,
        dcPrice: prefs.dcPricePerKwh,
      );
      final kwh = e.addedKwh;
      return price == null || kwh == null ? null : '≈ ${fmtLira(kwh * price)}';
    }

    if (sessions.isEmpty) {
      return const NoteCard(
        key: Key('charge_history_empty'),
        text: 'Henüz kayıtlı oturum yok. Şarj bittiğinde özet burada görünür.',
      );
    }
    return KeyedSubtree(
      key: const Key('charge_history'),
      child: GroupedList(
        inset: 14,
        children: [
          for (final e in sessions)
            ListRow(
              title:
                  '${e.startSoc == null ? '—' : '%${e.startSoc}'}'
                  ' → ${e.endSoc == null ? '—' : '%${e.endSoc}'}',
              subtitle: [
                fmtDayTime(e.startAt, now: now),
                if (e.addedKwh != null) fmtKwh(e.addedKwh!, signed: true),
                if (e.avgKw != null) fmtKw(e.avgKw!),
                cost(e),
                switch (e.type) {
                  ChargeType.ac => 'AC',
                  ChargeType.dc => 'DC',
                  ChargeType.unknown => null,
                },
                if (!e.startKnown) 'kısmi',
                e.interruptions.isEmpty
                    ? 'kesintisiz'
                    : '${e.interruptions.length} kesinti',
              ].whereType<String>().join(' · '),
              chevron: true,
              onTap: () => openChargeInterruptions(
                context,
                interruptions: e.interruptions,
                subtitle:
                    '${fmtDayTime(e.startAt, now: now)} oturumu · '
                    '${fmtDuration(e.duration)}',
              ),
            ),
        ],
      ),
    );
  }
}
