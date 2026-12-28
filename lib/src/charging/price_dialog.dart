/// Elektrik fiyatı (₺/kWh) diyaloğu; şarj ekranı ve sürüş günlüğü ortak
/// kullanır.
library;

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import '../widgets/glass_dialog.dart';
import 'charge_format.dart';
import 'charging_prefs.dart';
import 'charging_providers.dart';

/// Fiyat diyaloğunu açar ve seçimi kaydeder ("Vazgeç" hiçbir şeyi değiştirmez).
Future<void> editElectricityPrice(BuildContext context, WidgetRef ref) async {
  // Diyalog açıkken çağıran ekran kapanabilir; notifier önceden alınır.
  final notifier = ref.read(chargingPrefsProvider.notifier);
  final current = ref.read(chargingPrefsProvider).pricePerKwh;
  final result = await showGlassDialog<_PriceChoice>(
    context,
    builder: (_) => _PriceDialog(initial: current),
  );
  if (result == null) return;
  await notifier.setPrice(result.value);
}

class _PriceChoice {
  const _PriceChoice(this.value);

  /// null → fiyatı temizle.
  final double? value;
}

class _PriceDialog extends StatefulWidget {
  const _PriceDialog({this.initial});

  final double? initial;

  @override
  State<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<_PriceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial == null ? '' : fmtDecimal(widget.initial!, digits: 2),
  );
  bool _invalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final v = parsePrice(_controller.text);
    if (v == null) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(_PriceChoice(v));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlassDialog(
      title: 'Elektrik fiyatı',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Maliyet tahmini için 1 kWh fiyatını gir (₺/kWh).',
            textAlign: TextAlign.center,
            style: t.dialogMessage,
          ),
          const SizedBox(height: 12),
          CupertinoTextField(
            key: const Key('charge_price_field'),
            controller: _controller,
            autofocus: true,
            placeholder: '₺/kWh',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.center,
            style: t.body,
            decoration: BoxDecoration(
              color: t.fill,
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            onSubmitted: (_) => _save(),
          ),
          if (_invalid)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Geçerli bir sayı gir (ör. 4,50).',
                style: t.note.copyWith(color: t.red),
              ),
            ),
        ],
      ),
      actions: [
        GlassDialogButton(
          label: 'Vazgeç',
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (widget.initial != null)
          GlassDialogButton(
            label: 'Temizle',
            destructive: true,
            onPressed: () =>
                Navigator.of(context).pop(const _PriceChoice(null)),
          ),
        GlassDialogButton(
          key: const Key('charge_price_save'),
          label: 'Kaydet',
          primary: true,
          onPressed: _save,
        ),
      ],
    );
  }
}
