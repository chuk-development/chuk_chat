import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/settings/services/device_crawl_setting.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

class DeviceCrawlSwitch extends StatefulWidget {
  const DeviceCrawlSwitch({super.key});
  @override
  State<DeviceCrawlSwitch> createState() => _DeviceCrawlSwitchState();
}

class _DeviceCrawlSwitchState extends State<DeviceCrawlSwitch> {
  bool _enabled = false;
  bool _busy = true;
  bool get _de => Localizations.localeOf(context).languageCode == 'de';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final enabled = await DeviceCrawlSetting.read();
    if (mounted) {
      setState(() {
        _enabled = enabled;
        _busy = false;
      });
    }
  }

  Future<void> _save(bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    if (value) {
      final granted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_de ? 'Seiten direkt abrufen?' : 'Read pages directly?'),
          content: SingleChildScrollView(
            child: Text(
              _de
                  ? 'Bei deinen Chats ruft die App Seiten und Suchtreffer direkt ab. Websites sehen deine IP-Adresse. Das Modell erhält den Text. Für JavaScript und Dokumente kann der Server einspringen.'
                  : 'For your chats, the app fetches pages and search results directly. Sites see your IP address. The model receives the text. JavaScript pages and documents may use the server.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_de ? 'Einschalten' : 'Turn on'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (granted != true) {
        setState(() => _busy = false);
        return;
      }
    }
    final saved = await DeviceCrawlSetting.setEnabled(value);
    if (!mounted) return;
    if (!saved) {
      AppNotifications.show(
        context,
        _de
            ? 'Einstellung konnte nicht gespeichert werden.'
            : 'Could not save setting.',
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) => ExpressiveSwitchRow(
    icon: Icons.language,
    title: _de ? 'Auf diesem Gerät lesen' : 'Read on this device',
    subtitle: _de
        ? 'Websites sehen deine IP-Adresse.'
        : 'Websites see your IP address.',
    value: _enabled,
    onChanged: _busy ? null : (value) => unawaited(_save(value)),
  );
}
