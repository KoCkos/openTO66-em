/// İklim ekranındaki "Klima süresi" bölümü: süre seçimi, süren oturum,
/// izin notları ve zamanlama girişi.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../climate/climate_model.dart';
import '../climate/climate_providers.dart';
import '../climate/climate_sessions.dart';
import '../cloud/models.dart';
import '../notifications/notification_providers.dart';
import '../notifications/notifier.dart';
import '../router/app_router.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import 'climate_control.dart';
import 'ui_providers.dart';

/// Seçim hapı; birden çok satıra sığar.
class ClimatePill extends StatelessWidget {
  const ClimatePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? t.blue : t.fill,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            label,
            style: t.chipText.copyWith(color: selected ? Colors.white : null),
          ),
        ),
      ),
    );
  }
}

/// Süre seçim hapları.
class ClimateDurationPills extends StatelessWidget {
  const ClimateDurationPills({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  final ClimateDuration selected;
  final ValueChanged<ClimateDuration> onSelect;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final d in ClimateDuration.values)
        ClimatePill(
          key: Key('climate_duration_${d.name}'),
          label: d.label,
          selected: d == selected,
          onTap: () => onSelect(d),
        ),
    ],
  );
}

/// Alarm izni yoksa gösterilen not.
class ClimateAlarmNote extends StatelessWidget {
  const ClimateAlarmNote({super.key, required this.sessions});

  final ClimateSessions sessions;

  @override
  Widget build(BuildContext context) => NoteCard(
    key: const Key('climate_alarm_note'),
    icon: CupertinoIcons.exclamationmark_triangle_fill,
    iconColor: context.tokens.orange,
    text:
        'Alarm kurulamıyor (alarm izni kapalı olabilir): klima 15 dakikadan '
        'uzun sürdürülemez ve planlar çalışmaz.',
    actionLabel: 'İzin ver',
    onAction: () async {
      await sessions.platform.requestScheduling();
      await sessions.refresh();
    },
  );
}

/// Süren oturumun açıklaması.
String sessionLine(ClimateSession s) {
  if (!s.duration.extended) return 'Zamanlanmış klima açılıyor.';
  final until = s.duration == ClimateDuration.untilOff
      ? 'Siz kapatana kadar (güvenlik sınırı: en geç '
            '${clockText(s.deadline)}) açık tutulacak.'
      : '${clockTo(s.deadline)} kadar açık tutulacak.';
  return '$until Araç klimayı 15 dakikada bir kapatır, uygulama yeniden açar; '
      'arada 1-3 dakika kapalı kalabilir.';
}

class ClimateDurationSection extends ConsumerStatefulWidget {
  const ClimateDurationSection({super.key});

  @override
  ConsumerState<ClimateDurationSection> createState() =>
      _ClimateDurationSectionState();
}

class _ClimateDurationSectionState
    extends ConsumerState<ClimateDurationSection> {
  @override
  void initState() {
    super.initState();
    final sessions = ref.read(climateSessionsProvider);
    if (sessions != null) Future<void>.microtask(sessions.refresh);
  }

  @override
  Widget build(BuildContext context) {
    final sessions = ref.watch(climateSessionsProvider);
    if (sessions == null) return const SizedBox.shrink();
    final t = context.tokens;
    final duration = sessions.duration;
    final session = sessions.data.session;
    final ios = sessions.foregroundOnly;
    final active = session != null || duration.extended;
    final noNotify =
        active &&
        ref.watch(notificationPermissionProvider).valueOrNull ==
            NotifyPermission.denied;
    final next = [for (final p in sessions.data.armed) p.nextAt!]..sort();

    Widget gap(Widget child) =>
        Padding(padding: const EdgeInsets.only(top: 12), child: child);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gap(
          GlassCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Klima süresi', style: t.rowTitle),
                const SizedBox(height: 10),
                ClimateDurationPills(
                  selected: duration,
                  onSelect: (d) {
                    final vin = ref.read(selectedVehicleProvider)?.vin;
                    final climate = ref.read(climateControlProvider);
                    unawaited(
                      sessions.chooseDuration(
                        d,
                        vehicleKey: vin == null ? null : vehicleKeyFor(vin),
                        target: climate.target,
                        climateOn: climate.on && !climate.sending,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  duration == ClimateDuration.untilOff
                      ? 'En fazla 6 saat sürer, sonra kapatılır. Klima '
                            'açıkken seçerseniz süre şu andan başlar.'
                      : 'Klima açıkken seçerseniz süre şu andan başlar.',
                  style: t.rowSub,
                ),
                if (session != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    sessionLine(session),
                    key: const Key('climate_session_line'),
                    style: t.rowTitle,
                  ),
                  TextButton(
                    key: const Key('climate_session_cancel'),
                    onPressed: () =>
                        unawaited(sessions.cancel('ekrandan bırakıldı')),
                    child: const Text('Sürdürmeyi bırak'),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (ios && active)
          gap(
            const NoteCard(
              key: Key('climate_ios_note'),
              text:
                  'iPhone arka planda komut göndermeye izin vermez: klima '
                  'yalnızca bu uygulama açıkken yeniden açılır. Arkadayken '
                  'hatırlatma gelir; dokunup klimayı yeniden açarsınız.',
            ),
          ),
        if (!sessions.allowed && active)
          gap(ClimateAlarmNote(sessions: sessions)),
        if (noNotify)
          gap(
            NoteCard(
              key: const Key('climate_notify_note'),
              text: ios
                  ? 'Bildirim izni kapalı: hatırlatma gelmez.'
                  : 'Bildirim izni kapalı: klima yine çalışır ama durum ve '
                        'hata bildirimi gösterilmez.',
              actionLabel: 'Bildirim ayarları',
              onAction: () => context.push(AppRoutes.notifications),
            ),
          ),
        gap(
          GroupedList(
            children: [
              ListRow(
                key: const Key('climate_plans_row'),
                icon: CupertinoIcons.clock_fill,
                iconColor: RowIconColors.climate,
                title: 'Zamanlama',
                subtitle: next.isEmpty
                    ? 'Etkin plan yok'
                    : sessions.allowed
                    ? 'Sıradaki: ${nextRunText(next.first, sessions.clock())}'
                    : 'Planlar çalışmıyor: alarm izni yok',
                chevron: true,
                onTap: () => context.push(AppRoutes.climatePlans),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
