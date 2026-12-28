/// Ayarlar > "Otomatik kilit" satırı ve ekranı: anahtarlar, mesafe, canlı
/// durum ve açıklamalar.
library;

import 'package:flutter/cupertino.dart'
    show
        CupertinoButton,
        CupertinoIcons,
        CupertinoPageRoute,
        CupertinoSlidingSegmentedControl,
        CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../notifications/notification_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_dialog.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import 'auto_connect_host.dart';
import 'auto_lock_calibration.dart';
import 'ui_utils.dart';
import 'walk_away.dart';

/// Sınırlar; hem onay penceresinde hem ekranın altında gösterilir.
const String kWalkAwayLimitsText =
    'Yalnız uygulama açıkken ya da arka plandayken çalışır. '
    'Uygulama son uygulamalardan kaydırılıp kapatılırsa çalışmaz. İlk '
    'kullanımlarda aracın kilitlendiğini kontrol edin. Anahtar ya da biri '
    'içerideyken buna güvenmeyin.';

/// "Yaklaşınca aç" açılırken gösterilen riskler.
const String kApproachRiskText =
    'Riskler: hırsızlar özel cihazlarla sinyali uzaktan taşıyabilir. '
    'Telefonunuzu tutan kişi aracı açabilir. Araç eve yakın park edilmişse '
    'istemeden açılabilir. Pil tüketimi artar.';

/// Sonuç bildirimle söylenir; izin yoksa burada istenir.
Future<void> _askNotifications(WidgetRef ref) async {
  try {
    final notifier = ref.read(notifierProvider);
    await notifier.initialize(
      onTap: ref.read(notificationNavigatorProvider).handlePayload,
    );
    await notifier.requestPermission();
    ref.invalidate(notificationPermissionProvider);
  } on Exception {
    // Bildirim eklentisi yoksa özellik yine çalışır.
  }
}

Future<void> _setEnabled(BuildContext context, WidgetRef ref, bool on) async {
  final setting = ref.read(walkAwayProvider.notifier);
  if (!on) {
    setting.setEnabled(false);
    return;
  }
  final ok = await showGlassDialog<bool>(
    context,
    builder: (ctx) => GlassDialog(
      title: 'Uzaklaşınca kilitlensin mi?',
      content: Text(
        'Telefon uzaklaşınca araca bir kez kilitleme komutu gönderilir. '
        'Bu anahtar yalnız kilitler. $kWalkAwayLimitsText',
        textAlign: TextAlign.center,
        style: ctx.tokens.dialogMessage,
      ),
      actions: [
        GlassDialogButton(
          autofocus: true,
          label: 'Vazgeç',
          onPressed: () => Navigator.of(ctx).pop(false),
        ),
        GlassDialogButton(
          primary: true,
          label: 'Aç',
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
      ],
    ),
  );
  if (ok != true) return;
  setting.setEnabled(true);
  await _askNotifications(ref);
}

Future<void> _setApproach(BuildContext context, WidgetRef ref, bool on) async {
  final setting = ref.read(walkAwayProvider.notifier);
  if (!on) {
    setting.setApproach(false);
    return;
  }
  // true: cebimdeyken de; false: yalnız kilit açıkken; null: vazgeç.
  final whenLocked = await showGlassDialog<bool>(
    context,
    builder: (ctx) => GlassDialog(
      title: 'Yaklaşınca açılsın mı?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Araçtan uzaklaştığınız görüldükten sonra yaklaşınca kilit açma '
            'komutu bir kez gönderilir. Cebinizdeki telefon kilitlidir: '
            'kilitliyken de açılsın mı?\n\n$kApproachRiskText',
            textAlign: TextAlign.center,
            style: ctx.tokens.dialogMessage,
          ),
          const SizedBox(height: 14),
          _Choice(
            label: 'Yalnızca telefonun kilidi açıkken',
            primary: true,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          const SizedBox(height: 8),
          _Choice(
            label: 'Cebimdeyken de aç',
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
      actions: [
        GlassDialogButton(
          autofocus: true,
          label: 'Vazgeç',
          onPressed: () => Navigator.of(ctx).pop(),
        ),
      ],
    ),
  );
  if (whenLocked == null) return;
  setting.setApproach(true, whenLocked: whenLocked);
  await _askNotifications(ref);
}

/// Uzun yazısı satır kıran seçim düğmesi.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      color: primary ? t.blue : t.fill,
      borderRadius: BorderRadius.circular(14),
      onPressed: onPressed,
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: t.rowTitle.copyWith(
          fontSize: 16,
          color: primary ? Colors.white : t.blue,
        ),
      ),
    );
  }
}

/// Ayarlar'daki tek satır; ekranı açar.
class WalkAwayRow extends ConsumerWidget {
  const WalkAwayRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(walkAwayProvider.select((s) => s.any));
    return ListRow(
      key: const Key('walk_away_row'),
      icon: CupertinoIcons.lock_fill,
      iconColor: RowIconColors.key,
      title: 'Otomatik kilit',
      subtitle: 'Uzaklaşınca kilitle, yaklaşınca aç',
      value: on ? 'Açık' : 'Kapalı',
      chevron: true,
      onTap: () => Navigator.of(
        context,
      ).push(CupertinoPageRoute<void>(builder: (_) => const AutoLockScreen())),
    );
  }
}

class AutoLockScreen extends ConsumerWidget {
  const AutoLockScreen({super.key});

  ListRow _switch(
    BuildContext context, {
    required String id,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => ListRow(
    key: Key(id),
    title: title,
    subtitle: subtitle,
    trailing: CupertinoSwitch(
      key: Key('${id}_switch'),
      value: value,
      activeTrackColor: context.tokens.green,
      onChanged: onChanged,
    ),
    onTap: () => onChanged(!value),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(walkAwayProvider);
    final setting = ref.read(walkAwayProvider.notifier);
    final autoConnect = ref.watch(autoConnectProvider);
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final restricted =
        s.any && ref.watch(batteryOptimizationProvider).valueOrNull == false;

    return ScreenScaffold(
      title: 'Otomatik kilit',
      children: [
        GroupedList(
          inset: 16,
          children: [
            _switch(
              context,
              id: 'auto_walk_row',
              title: 'Uzaklaşınca kilitle',
              subtitle: 'Telefon uzaklaşınca aracı kilitler',
              value: s.enabled,
              onChanged: (v) => _setEnabled(context, ref, v),
            ),
            _switch(
              context,
              id: 'auto_approach_row',
              title: 'Yaklaşınca aç',
              subtitle: 'Uzaklaşıp dönünce kilidi açar',
              value: s.approach,
              onChanged: (v) => _setApproach(context, ref, v),
            ),
            if (s.approach)
              _switch(
                context,
                id: 'auto_locked_row',
                title: 'Telefon kilitliyken de aç',
                subtitle: 'Kapalıysa önce telefonun kilidini açın',
                value: s.approachWhenLocked,
                onChanged: setting.setApproachWhenLocked,
              ),
            if (s.approach)
              _switch(
                context,
                id: 'auto_relock_row',
                title: 'Kapı açılmazsa yeniden kilitle',
                subtitle: 'Otomatik açmadan 60 saniye sonra',
                value: s.relock,
                onChanged: setting.setRelock,
              ),
          ],
        ),
        if (s.any) ...[
          const SizedBox(height: 10),
          const _LiveStatus(),
          const SectionLabel('Mesafe'),
          if (!s.calibrated) ...[
            CupertinoSlidingSegmentedControl<WalkAwaySensitivity>(
              key: const Key('walk_away_sensitivity'),
              groupValue: s.sensitivity,
              children: {
                for (final v in WalkAwaySensitivity.values) v: Text(v.label),
              },
              onValueChanged: (v) {
                if (v != null) setting.setSensitivity(v);
              },
            ),
            const SizedBox(height: 10),
          ],
          GroupedList(
            inset: 16,
            children: [
              ListRow(
                key: const Key('auto_calibrate_row'),
                title: 'Mesafeyi ayarla',
                subtitle: s.calibrated
                    ? 'Ölçümünüz: yakın ${s.near}, uzak ${s.far}'
                    : 'Kendi telefonunuz ve aracınızla ölçün',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  CupertinoPageRoute<void>(
                    builder: (_) => const AutoLockCalibrationScreen(),
                  ),
                ),
              ),
              if (s.calibrated)
                ListRow(
                  key: const Key('auto_default_row'),
                  title: 'Varsayılana dön',
                  subtitle: 'Ölçümü siler',
                  onTap: setting.clearCalibration,
                ),
            ],
          ),
          if (!s.calibrated) ...[
            const SizedBox(height: 10),
            const NoteCard(
              text:
                  '"Yakın" daha erken kilitler ve daha yakında açar; "Uzak" '
                  'daha geç kilitler ve daha uzakta açar.',
            ),
          ],
          if (android && restricted) ...[
            const SizedBox(height: 10),
            const NoteCard(
              key: Key('auto_battery_hint'),
              text:
                  'Telefon pil tasarrufu için bu özelliği durdurabilir. Pil '
                  'kullanımını "Kısıtlanmamış" yapabilirsiniz.',
              actionLabel: 'Ayarları aç',
              onAction: openAppSettings,
            ),
          ],
        ],
        const SizedBox(height: 10),
        NoteCard(
          text:
              '$kWalkAwayLimitsText'
              '${s.approach ? ' $kApproachRiskText Arka planda bağlantı bırakıldıysa açılması birkaç dakika gecikebilir.' : ''}'
              '${!autoConnect && !s.approach && s.enabled ? ' "Yakınken bağlan" kapalı: araca kendiliğinden bağlanılmaz, bu özellik yalnız siz bağlandığınızda çalışır.' : ''}',
        ),
      ],
    );
  }
}

/// Denemede yardımcı: anlık durum ve son otomatik olaylar.
class _LiveStatus extends ConsumerWidget {
  const _LiveStatus();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(walkAwayRuntimeProvider);
    return ValueListenableBuilder<AutoLockStatus>(
      valueListenable: runtime.status,
      builder: (context, status, _) => NoteCard(
        key: const Key('auto_status'),
        icon: CupertinoIcons.waveform_path,
        title: status.line,
        text: status.events.isEmpty
            ? 'Henüz otomatik bir olay yok.'
            : status.events.join('\n'),
      ),
    );
  }
}
