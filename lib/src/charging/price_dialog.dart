/// Elektrik fiyatları (₺/kWh) diyaloğu; şarj ekranı ve sürüş günlüğü ortak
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
  final current = ref.read(chargingPrefsProvider);
  final result = await showGlassDialog<_PriceChoice>(
    context,
    builder: (_) => _PriceDialog(
      initial: current.pricePerKwh,
      initialDc: current.dcPricePerKwh,
    ),
  );
  if (result == null) return;
  await notifier.setPrices(result.value, result.dc);
}

class _PriceChoice {
  const _PriceChoice(this.value, this.dc);

  /// null → fiyatı temizle.
  final double? value;
  final double? dc;
}

class _PriceDialog extends StatefulWidget {
  const _PriceDialog({this.initial, this.initialDc});

  final double? initial;
  final double? initialDc;

  @override
  State<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<_PriceDialog> {
  late final _controller = _controllerFor(widget.initial);
  late final _dcController = _controllerFor(widget.initialDc);
  bool _invalid = false;

  static TextEditingController _controllerFor(double? price) =>
      TextEditingController(
        text: price == null ? '' : fmtDecimal(price, digits: 2),
      );

  @override
  void dispose() {
    _controller.dispose();
    _dcController.dispose();
    super.dispose();
  }

  void _save() {
    final v = parsePrice(_controller.text);
    final dc = parsePrice(_dcController.text);
    final typo =
        (v == null && _controller.text.trim().isNotEmpty) ||
        (dc == null && _dcController.text.trim().isNotEmpty);
    if (typo || (v == null && dc == null)) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(_PriceChoice(v, dc));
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
            'Maliyet tahmini için 1 kWh fiyatını gir. Hızlı şarjı boş '
            'bırakırsan ilk fiyat her şarjda kullanılır.',
            textAlign: TextAlign.center,
            style: t.dialogMessage,
          ),
          const SizedBox(height: 12),
          _field(
            context,
            key: const Key('charge_price_field'),
            label: 'Ev / AC',
            controller: _controller,
            autofocus: true,
          ),
          const SizedBox(height: 10),
          _field(
            context,
            key: const Key('charge_dc_price_field'),
            label: 'Hızlı şarj (DC)',
            controller: _dcController,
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
        if (widget.initial != null || widget.initialDc != null)
          GlassDialogButton(
            label: 'Temizle',
            destructive: true,
            onPressed: () =>
                Navigator.of(context).pop(const _PriceChoice(null, null)),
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

  Widget _field(
    BuildContext context, {
    required Key key,
    required String label,
    required TextEditingController controller,
    bool autofocus = false,
  }) {
    final t = context.tokens;
    return Row(
      children: [
        Expanded(child: Text(label, style: t.body)),
        const SizedBox(width: 10),
        SizedBox(
          width: 110,
          child: Semantics(
            label: '$label fiyatı',
            child: CupertinoTextField(
              key: key,
              controller: controller,
              autofocus: autofocus,
              placeholder: '₺/kWh',
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textAlign: TextAlign.center,
              style: t.body,
              decoration: BoxDecoration(
                color: t.fill,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              onSubmitted: (_) => _save(),
            ),
          ),
        ),
      ],
    );
  }
}
