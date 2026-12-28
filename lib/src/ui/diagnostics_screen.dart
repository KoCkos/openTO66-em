/// Ayarlar > Teşhis / Hata günlüğü: son olaylar, dosyaya kaydetme, temizleme.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../diag/diag_log.dart';
import '../diag/diag_platform.dart';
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

  bool _saving = false;
  String? _result;

  Future<void> _save() async {
    setState(() => _saving = true);
    String result;
    try {
      final content = DiagLog.instance.export(
        environment: await diagEnvironment(),
      );
      final where = await saveDiagFile(diagFileName(DateTime.now()), content);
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
              'Bir sorun yaşadığınızda bu dosyayı geliştiriciye ya da topluluğa '
              'gönderebilirsiniz. Şifre, oturum bilgisi, sunucu adresi, şasi '
              'numarası ve e-posta yazılmaz; yine de göndermeden önce dosyaya '
              'bir göz atın. Dosya kendiliğinden hiçbir yere gönderilmez.',
        ),
        const SizedBox(height: 12),
        PrimaryButton(
          key: const Key('diag_save'),
          label: 'Günlüğü dosya olarak kaydet',
          icon: CupertinoIcons.square_arrow_down,
          loading: _saving,
          onPressed: _save,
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
