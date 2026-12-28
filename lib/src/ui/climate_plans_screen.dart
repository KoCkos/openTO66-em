/// Klima zamanlaması: plan listesi ve plan düzenleme.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoPageRoute, CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../climate/climate_model.dart';
import '../climate/climate_providers.dart';
import '../climate/climate_sessions.dart';
import '../core/app_config.dart';
import '../notifications/notification_providers.dart';
import '../notifications/notifier.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_circle_button.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import 'climate_duration_section.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

String daysText(Set<int> days) {
  if (days.isEmpty) return 'Bir kez';
  if (days.length == 7) return 'Her gün';
  if (days.length == 5 && days.every((d) => d <= 5)) return 'Hafta içi';
  if (days.length == 2 && days.every((d) => d >= 6)) return 'Hafta sonu';
  return (days.toList()..sort()).map((d) => kDayNames[d - 1]).join(', ');
}

String _time(ClimatePlan p) =>
    clockText(DateTime(2000, 1, 1, p.hour, p.minute));

class ClimatePlansScreen extends ConsumerStatefulWidget {
  const ClimatePlansScreen({super.key});

  @override
  ConsumerState<ClimatePlansScreen> createState() => _ClimatePlansScreenState();
}

class _ClimatePlansScreenState extends ConsumerState<ClimatePlansScreen> {
  @override
  void initState() {
    super.initState();
    final sessions = ref.read(climateSessionsProvider);
    if (sessions != null) Future<void>.microtask(sessions.refresh);
  }

  void _edit(ClimateSessions sessions, ClimatePlan? plan, String vehicleKey) {
    unawaited(
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => ClimatePlanEditor(
            sessions: sessions,
            plan: plan,
            vehicleKey: vehicleKey,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final sessions = ref.watch(climateSessionsProvider);
    final key = ref.watch(selectedVehicleProvider)?.vehicleKey;
    if (sessions == null || key == null) {
      return const ScreenScaffold(
        title: 'Zamanlama',
        children: [NoteCard(text: 'Zamanlama şu an kullanılamıyor.')],
      );
    }
    final plans = [
      for (final p in sessions.data.plans)
        if (p.vehicleKey == key) p,
    ]..sort((a, b) => (a.hour * 60 + a.minute) - (b.hour * 60 + b.minute));
    final others = sessions.data.plans.length - plans.length;
    final ios = sessions.foregroundOnly;
    final noNotify =
        ref.watch(notificationPermissionProvider).valueOrNull ==
        NotifyPermission.denied;
    final now = sessions.clock();

    String state(ClimatePlan p) {
      if (!p.enabled || p.nextAt == null) return 'Kapalı';
      if (!sessions.allowed) return 'Çalışmaz: alarm izni yok';
      return '${ios ? 'Hatırlatma' : 'Sıradaki'}: '
          '${nextRunText(p.nextAt!, now)}';
    }

    Widget gap(Widget child) =>
        Padding(padding: const EdgeInsets.only(top: 12), child: child);

    return ScreenScaffold(
      title: 'Zamanlama',
      bottom: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          8,
          18,
          12 + MediaQuery.paddingOf(context).bottom,
        ),
        child: PrimaryButton(
          key: const Key('climate_plan_add'),
          label: 'Plan ekle',
          icon: CupertinoIcons.plus,
          onPressed: sessions.data.plans.length < kMaxClimatePlans
              ? () => _edit(sessions, null, key)
              : null,
        ),
      ),
      children: [
        if (!sessions.allowed) gap(ClimateAlarmNote(sessions: sessions)),
        if (ios)
          gap(
            const NoteCard(
              key: Key('climate_ios_note'),
              text:
                  'iPhone arka planda komut göndermeye izin vermez: plan saati '
                  'gelince yalnızca hatırlatma gelir, klima kendiliğinden '
                  'açılmaz. Uygulama o sırada açıksa açılır.',
            ),
          ),
        if (noNotify)
          gap(
            NoteCard(
              key: const Key('climate_notify_note'),
              text: ios
                  ? 'Bildirim izni kapalı: hatırlatma gelmez.'
                  : 'Bildirim izni kapalı: plan atlanırsa haber verilemez.',
            ),
          ),
        if (plans.isEmpty)
          gap(const NoteCard(text: 'Henüz plan yok.'))
        else
          gap(
            GroupedList(
              inset: 14,
              children: [
                for (final p in plans)
                  ListRow(
                    key: Key('climate_plan_${p.slot}'),
                    title: p.label.isEmpty
                        ? _time(p)
                        : '${_time(p)} · ${p.label}',
                    subtitle:
                        '${daysText(p.days)} · ${p.target.round()}° · '
                        '${p.duration.label}\n${state(p)}',
                    trailing: CupertinoSwitch(
                      key: Key('climate_plan_switch_${p.slot}'),
                      value: p.enabled,
                      activeTrackColor: t.green,
                      onChanged: (v) =>
                          unawaited(sessions.setEnabled(p.slot, v)),
                    ),
                    onTap: () => _edit(sessions, p, key),
                  ),
              ],
            ),
          ),
        if (others > 0)
          gap(
            NoteCard(
              text:
                  'Başka aracın $others planı var; o araç seçiliyken çalışır.',
            ),
          ),
        gap(
          const NoteCard(
            text:
                'Batarya %20 altındaysa ve şarj olmuyorsa ya da araç '
                'kullanımdaysa klima açılmaz. Saati 10 dakikadan fazla geçen '
                'plan çalıştırılmaz.',
          ),
        ),
        if (!ios)
          gap(
            const NoteCard(
              key: Key('climate_battery_note'),
              text:
                  'Bazı telefonlar zamanlanmış işleri geciktirir; bu uygulama '
                  'için pil kısıtlamasını kaldırın.',
              actionLabel: 'Pil ayarları',
              onAction: openBatteryOptimizationSettings,
            ),
          ),
        gap(
          const NoteCard(
            text:
                'Aracın kendi ekranında da klima zamanlaması vardır; o, telefon '
                'olmadan çalışır.',
          ),
        ),
      ],
    );
  }
}

class ClimatePlanEditor extends StatefulWidget {
  const ClimatePlanEditor({
    super.key,
    required this.sessions,
    required this.vehicleKey,
    this.plan,
  });

  final ClimateSessions sessions;
  final String vehicleKey;
  final ClimatePlan? plan;

  @override
  State<ClimatePlanEditor> createState() => _ClimatePlanEditorState();
}

class _ClimatePlanEditorState extends State<ClimatePlanEditor> {
  late int _hour = widget.plan?.hour ?? 7;
  late int _minute = widget.plan?.minute ?? 30;
  late final Set<int> _days = {...?widget.plan?.days};
  late double _target = widget.plan?.target ?? 21;
  late ClimateDuration _duration = widget.plan?.duration ?? ClimateDuration.m15;
  late final TextEditingController _label = TextEditingController(
    text: widget.plan?.label ?? '',
  );

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour, minute: _minute),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _hour = picked.hour;
      _minute = picked.minute;
    });
  }

  Future<void> _save() async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final saved = await widget.sessions.savePlan(
      ClimatePlan(
        slot: widget.plan?.slot ?? -1,
        vehicleKey: widget.vehicleKey,
        hour: _hour,
        minute: _minute,
        days: _days,
        target: _target,
        duration: _duration,
        label: _label.text.trim(),
      ),
    );
    if (!saved) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Plan kaydedilemedi.')),
      );
      return;
    }
    navigator.pop();
  }

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Plan silinsin mi?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            key: const Key('climate_plan_delete_ok'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.sessions.deletePlan(widget.plan!.slot);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;

    Widget card(String title, Widget child) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GlassCard(
        padding: const EdgeInsets.all(14),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: t.rowTitle),
              const SizedBox(height: 10),
              child,
            ],
          ),
        ),
      ),
    );

    return ScreenScaffold(
      title: widget.plan == null ? 'Yeni plan' : 'Planı düzenle',
      bottom: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          8,
          18,
          12 + MediaQuery.paddingOf(context).bottom,
        ),
        child: PrimaryButton(
          key: const Key('climate_plan_save'),
          label: 'Kaydet',
          onPressed: _save,
        ),
      ),
      children: [
        card(
          'Saat',
          ClimatePill(
            key: const Key('climate_plan_time'),
            label: clockText(DateTime(2000, 1, 1, _hour, _minute)),
            selected: true,
            onTap: _pickTime,
          ),
        ),
        card(
          'Günler · ${daysText(_days)}',
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var d = 1; d <= 7; d++)
                ClimatePill(
                  key: Key('climate_plan_day_$d'),
                  label: kDayNames[d - 1],
                  selected: _days.contains(d),
                  onTap: () => setState(
                    () => _days.contains(d) ? _days.remove(d) : _days.add(d),
                  ),
                ),
            ],
          ),
        ),
        card(
          'Sıcaklık',
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GlassCircleButton(
                key: const Key('climate_plan_minus'),
                icon: CupertinoIcons.minus,
                size: 44,
                semanticLabel: 'Sıcaklığı azalt',
                onPressed: _target > RouteShareConfig.minTempC
                    ? () => setState(() => _target--)
                    : null,
              ),
              Text('${_target.round()}°', style: t.inOutValue),
              GlassCircleButton(
                key: const Key('climate_plan_plus'),
                icon: CupertinoIcons.plus,
                size: 44,
                semanticLabel: 'Sıcaklığı artır',
                onPressed: _target < RouteShareConfig.maxTempC
                    ? () => setState(() => _target++)
                    : null,
              ),
            ],
          ),
        ),
        card(
          'Süre',
          ClimateDurationPills(
            selected: _duration,
            onSelect: (d) => setState(() => _duration = d),
          ),
        ),
        card(
          'Ad (isteğe bağlı)',
          TextField(
            key: const Key('climate_plan_label'),
            controller: _label,
            maxLength: 30,
            decoration: const InputDecoration(hintText: 'Örn. İşe gidiş'),
          ),
        ),
        if (widget.plan != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: PrimaryButton(
              key: const Key('climate_plan_delete'),
              label: 'Planı sil',
              destructive: true,
              onPressed: _delete,
            ),
          ),
      ],
    );
  }
}
