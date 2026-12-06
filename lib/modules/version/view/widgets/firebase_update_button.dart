import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:thingsboard_app/generated/l10n.dart';

class FirebaseUpdateButton extends StatelessWidget {
  const FirebaseUpdateButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!const bool.fromEnvironment('firebaseTesterBuild') ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return const SizedBox.shrink();
    }
    return const _CheckForUpdatesButton();
  }
}

class _CheckForUpdatesButton extends HookWidget {
  const _CheckForUpdatesButton();

  static const _channel = MethodChannel('monohub_app_updates');

  @override
  Widget build(BuildContext context) {
    final checking = useState(false);
    final strings = S.of(context);
    return OutlinedButton.icon(
      icon: const Icon(Icons.system_update),
      label: Text(strings.checkForAppUpdates),
      onPressed:
          checking.value
              ? null
              : () async {
                checking.value = true;
                String? message;
                try {
                  final outcome = await _channel.invokeMethod<String>(
                    'checkForUpdates',
                  );
                  if (outcome == 'upToDate') message = strings.noAppUpdate;
                } on PlatformException {
                  message = strings.appUpdateFailed;
                } finally {
                  if (context.mounted) {
                    checking.value = false;
                    if (message != null) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(message)));
                    }
                  }
                }
              },
    );
  }
}
