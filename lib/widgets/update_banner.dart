import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/player_provider.dart';
import '../providers/update_provider.dart';

class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final update = context.watch<UpdateProvider>();
    if (!update.shouldShowBanner) {
      return const SizedBox.shrink();
    }

    final themeKey = context.select<PlayerProvider, String>((p) => p.ipodTheme);
    final theme = ipodThemes[themeKey] ?? ipodThemes['classic']!;
    final version = update.availableUpdate?.version ?? '';
    final status = update.status;

    final (IconData icon, String label, String? actionLabel, bool canTap) =
        switch (status) {
      UpdateStatus.available => (
          Icons.system_update_alt,
          'Atualização $version disponível',
          'ATUALIZAR',
          true,
        ),
      UpdateStatus.downloading => (
          Icons.downloading,
          'Baixando $version... ${(update.downloadProgress * 100).round()}%',
          null,
          false,
        ),
      UpdateStatus.installing => (
          Icons.install_mobile,
          'Abrindo instalador...',
          null,
          false,
        ),
      UpdateStatus.permissionRequired => (
          Icons.security,
          'Permita instalar apps e toque aqui',
          'INSTALAR',
          true,
        ),
      UpdateStatus.error => (
          Icons.error_outline,
          update.errorMessage ?? 'Erro ao atualizar',
          'TENTAR',
          true,
        ),
      _ => (Icons.system_update_alt, '', null, false),
    };

    return Container(
      key: const Key('persistent_update_banner'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.screenBg,
        border: Border(
          bottom: BorderSide(color: theme.primary, width: 1.5),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: canTap ? update.startUpdate : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, color: theme.accent, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  if (actionLabel != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: theme.primary,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        actionLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (status == UpdateStatus.downloading)
            LinearProgressIndicator(
              value: update.downloadProgress > 0 ? update.downloadProgress : null,
              minHeight: 3,
              backgroundColor: theme.darkAccent,
              valueColor: AlwaysStoppedAnimation<Color>(theme.accent),
            ),
        ],
      ),
    );
  }
}
