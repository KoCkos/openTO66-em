/// `ios/Runner/SiriBridge.swift` ile köprü (`dev.opento66/siri`).
///
/// iOS → Dart: `run {action, temperature, deadline}` → `{ok, speech}`.
/// Dart → iOS: `ready` (dinliyorum).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'siri_actions.dart';

const MethodChannel siriChannel = MethodChannel('dev.opento66/siri');

/// Dinlemeye başlar ve iOS'a haber verir.
Future<void> attachSiriBridge(SiriActions actions) async {
  siriChannel.setMethodCallHandler((call) async {
    if (call.method != 'run') throw MissingPluginException();
    final args = call.arguments;
    final action = args is Map ? args['action'] : null;
    final deadline = args is Map ? args['deadline'] : null;
    final temperature = args is Map ? args['temperature'] : null;
    if (action is! String || deadline is! int) {
      return const SiriReply.fail('İstek anlaşılamadı.').toMap();
    }
    final reply = await actions.run(
      action,
      temperature: temperature is int ? temperature : null,
      deadline: DateTime.fromMillisecondsSinceEpoch(deadline),
    );
    return reply.toMap();
  });
  try {
    await siriChannel.invokeMethod<void>('ready');
  } on MissingPluginException {
    // Siri köprüsü olmayan ortam (Android, test).
  } on PlatformException {
    // Köprü yanıtlamadı; Siri isteği süre dolunca bildirir.
  }
}

/// Uygulama ekrandayken (ya da arka planda dururken) istekleri bu motor alır.
class SiriHost extends ConsumerStatefulWidget {
  const SiriHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SiriHost> createState() => _SiriHostState();
}

class _SiriHostState extends ConsumerState<SiriHost> {
  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(attachSiriBridge(ref.read(siriActionsProvider)));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
