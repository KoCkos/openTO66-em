/// Ayarlar > Teşhis / Hata günlüğü: son olaylar, paylaşma, dosyaya kaydetme,
/// temizleme.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_controller.dart';
import '../core/feature_flags.dart';
import '../diag/diag_log.dart';
import '../diag/diag_platform.dart';
import '../notifications/notification_prefs.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import 'ui_utils.dart';

class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  /// Ekranda gösterilen en çok satır; dosyaya hepsi yazılır.
  static const _shown = 100;

  bool _sharing = false;
  bool _saving = false;
  String? _result;

  /// Oturum, bayraklar ve arka plan izleme; okunamayan satır atlanır.
  Future<List<String>> _appState() async {
    final out = <String>[];
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      if (container.exists(authControllerProvider)) {
        out.add(
          'Oturum: ${container.read(authControllerProvider).status.name}',
        );
      }
      final f = container.read(featureFlagsProvider);
      final on = [
        if (f.climateCommand) 'climateCommand',
        if (f.routeSharePost) 'routeSharePost',
        if (f.bleVehicleCommands) 'bleVehicleCommands',
        if (f.digitalKeyProvisioning) 'digitalKeyProvisioning',
        if (f.sharedKeyExperimental) 'sharedKeyExperimental',
      ];
      out.add('Açık bayraklar: ${on.isEmpty ? 'yok' : on.join(', ')}');
    } on Object {
      // Uygulama durumu yoksa (test) atlanır.
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final monitor = prefs.getBool(NotifyKeys.enabled) ?? false;
      out.add('Arka plan izleme: ${monitor ? 'açık' : 'kapalı'}');
    } on Object {
      // Ayar okunamazsa atlanır.
    }
    return out;
  }

  Future<String> _export() async {
    final state = await _appState();
    await DiagLog.instance.flush();
    return DiagLog.instance.export(
      environment: [...await diagEnvironment(), ...state],
      background: await DiagLog.instance.readBackground(),
    );
  }

  Future<void> _share(BuildContext button) async {
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _sharing = true);
    String? result;
    try {
      final outcome = await shareDiagFile(
        diagFileName(DateTime.now()),
        await _export(),
        origin,
      );
      result = switch (outcome) {
        DiagShareResult.shared => null,
        DiagShareResult.dismissed => 'Paylaşım iptal edildi.',
        DiagShareResult.unavailable =>
          'Paylaşımın sonucu alınamadı. Gitmediyse dosya olarak kaydedin.',
      };
    } on Object catch (e) {
      DiagLog.instance.add('UYGULAMA', 'paylaşım hatası: ${e.runtimeType}');
      result = 'Paylaşılamadı. "Dosya olarak kaydet" düğmesini kullanın.';
    }
    if (!mounted) return;
    setState(() {
      _sharing = false;
      _result = result;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    String result;
    try {
      final where = await saveDiagFile(
        diagFileName(DateTime.now()),
        await _export(),
      );
      result = 'Kaydedildi: $where';
    } on Object {
      result = 'Günlük dosyaya yazılamadı. Lütfen yeniden deneyin.';
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _result = result;
    });
  }

  Future<void> _clear() async {
    await DiagLog.instance.clear();
    if (mounted) setState(() => _result = 'Günlük temizlendi.');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final lines = DiagLog.instance.lines.reversed.take(_shown).toList();
    return ScreenScaffold(
      onRefresh: () async => setState(() {}),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
          child: Text('Teşhis / Hata günlüğü', style: t.largeTitle),
        ),
        const NoteCard(
          icon: CupertinoIcons.lock_fill,
          text:
              'Bir sorun yaşadığınızda bu günlüğü geliştiriciye ya da topluluğa '
              'gönderebilirsiniz. Şifre, oturum bilgisi, sunucu adresi ve yolu, '
              'şasi numarası, plaka, konum ve e-posta yazılmaz; API dosyanızdaki '
              'alanların yalnızca adları yazılır. Yine de göndermeden önce bir '
              'göz atın. Siz paylaşmadıkça hiçbir yere gönderilmez.',
        ),
        const SizedBox(height: 12),
        Builder(
          builder: (button) => PrimaryButton(
            key: const Key('diag_share'),
            label: 'Günlüğü paylaş',
            icon: CupertinoIcons.share,
            loading: _sharing,
            onPressed: () => _share(button),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('diag_save'),
          onPressed: _saving ? null : _save,
          icon: const Icon(CupertinoIcons.square_arrow_down, size: 18),
          label: const Text('Dosya olarak kaydet'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('diag_clear'),
          onPressed: _clear,
          child: Text('Günlüğü temizle', style: TextStyle(color: t.red)),
        ),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: SelectableText(_result!, key: const Key('diag_result')),
          ),
        const SectionLabel('Son olaylar (en yeni üstte)'),
        GlassCard(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              lines.isEmpty ? 'Henüz olay yok.' : lines.join('\n'),
              key: const Key('diag_lines'),
              style: const TextStyle(fontSize: 11, height: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
