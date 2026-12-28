/// "Siri ve Kestirmeler": neler söylenebildiğini anlatır. Araca komut
/// GÖNDERMEZ. Cümleler `ios/Runner/SiriIntents.swift` ile aynı tutulur.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../ui/ui_utils.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';

/// Ekranda gösterilen örnekler: (eylem adı, söylenecek cümle).
const List<(String, String)> siriExamples = [
  ('Klimayı aç', 'openTO66 ile aracı ısıt'),
  ('Klimayı kapat', 'openTO66 ile klimayı kapat'),
  ('Batarya durumu', 'openTO66 şarjı kaç'),
  ('Şarj ne zaman biter', 'openTO66 şarjı ne zaman biter'),
  ('Aracı kilitle', 'openTO66 ile aracı kilitle'),
  ('Kilidi aç', 'openTO66 ile kilidi aç'),
  ('Bagajı aç', 'openTO66 ile bagajı aç'),
  ('Bagajı kapat', 'openTO66 ile bagajı kapat'),
  ('Aracı çalıştır', 'openTO66 ile aracı çalıştır'),
  ('Araç durumu', 'openTO66 ile araç durumu'),
];

class SiriScreen extends StatelessWidget {
  const SiriScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ScreenScaffold(
      title: 'Siri ve Kestirmeler',
      children: [
        SectionLabel('Söyleyebilecekleriniz'),
        _Examples(),
        SectionLabel('Kendi cümleniz'),
        NoteCard(
          icon: CupertinoIcons.mic_fill,
          text:
              'Kestirmeler uygulamasında + düğmesine dokunun, openTO66 '
              'eylemlerinden birini ekleyin ve kestirmeye söylemek istediğiniz '
              'adı verin. Örneğin adı "Elektrikli aracımı ısıt" olan bir '
              'kestirme için yalnızca bunu söylemeniz yeter. Sıcaklığı '
              'kestirmenin içinden seçebilirsiniz.',
        ),
        SectionLabel('Bilinmesi gerekenler'),
        NoteCard(
          icon: CupertinoIcons.info_circle_fill,
          text:
              'iOS 16 veya üzeri gerekir. Kilit, bagaj ve çalıştırma için '
              'telefon aracın yakınında olmalı ve araca daha önce uygulamadan '
              'bağlanılmış olmalıdır. Kilit açma, bagaj açma ve çalıştırma için '
              'telefonun kilidini açmanız istenir. Uyuyan araç klimaya hemen '
              'yanıt vermeyebilir; bir iki dakika sonra yeniden söyleyin.',
        ),
      ],
    );
  }
}

class _Examples extends StatelessWidget {
  const _Examples();

  @override
  Widget build(BuildContext context) {
    return GroupedList(
      children: [
        for (final (title, phrase) in siriExamples)
          ListRow(title: title, subtitle: '"$phrase"', subtitleMaxLines: 3),
      ],
    );
  }
}
