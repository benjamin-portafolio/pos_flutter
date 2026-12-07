import 'package:flutter/material.dart';

import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/sync/models/sync_availability_snapshot.dart';
import '../../../application/sync/sync_status_controller.dart';
import '../../../core/di/injection.dart';
import 'sync_status_screen.dart';

/// Refleja la sincronización observada; abrir la pantalla no inicia red.
class ServerConnectionIndicator extends StatefulWidget {
  const ServerConnectionIndicator({
    super.key,
    this.compact = false,
    this.onOpen,
    this.onClose,
    this.openRoute,
  });

  final bool compact;
  final Future<bool> Function()? onOpen;
  final VoidCallback? onClose;

  /// Permite que el menú conserve su dueño de navegación y la barrera de Caja.
  final Future<void> Function(WidgetBuilder)? openRoute;

  @override
  State<ServerConnectionIndicator> createState() =>
      _ServerConnectionIndicatorState();
}

class _ServerConnectionIndicatorState extends State<ServerConnectionIndicator> {
  bool _opening = false;

  @override
  Widget build(BuildContext context) {
    final config = getIt<AppConfigController>();
    return StreamBuilder<AppConfig>(
      initialData: config.config,
      stream: config.changes,
      builder: (context, snapshot) {
        if (snapshot.data!.isStandalone) {
          return _buildStatus(
            context,
            Icons.computer,
            Colors.grey,
            'Modo local',
          );
        }
        final controller = getIt<SyncStatusController>();
        return AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final hasProblems =
                controller.error != null ||
                (controller.local?.problems.isNotEmpty ?? false);
            final offline =
                controller.availability.status ==
                SyncAvailabilityStatus.unavailable;
            return _buildStatus(
              context,
              hasProblems
                  ? Icons.warning_amber_rounded
                  : offline
                  ? Icons.cloud_off_outlined
                  : controller.isCurrent
                  ? Icons.cloud_done_outlined
                  : Icons.sync,
              hasProblems
                  ? Colors.red
                  : controller.isCurrent
                  ? Colors.green
                  : offline
                  ? Colors.grey
                  : Colors.orange,
              controller.label,
              onTap: () async {
                if (_opening) return;
                _opening = true;
                var opened = false;
                try {
                  Widget screen(BuildContext _) =>
                      SyncStatusScreen(controller: controller);
                  if (widget.openRoute case final open?) {
                    await open(screen);
                    return;
                  }
                  if (widget.onOpen != null && !await widget.onOpen!()) return;
                  opened = true;
                  if (!context.mounted) return;
                  await Navigator.of(
                    context,
                  ).push<void>(MaterialPageRoute(builder: screen));
                } finally {
                  _opening = false;
                  if (opened) widget.onClose?.call();
                }
              },
            );
          },
        );
      },
    );
  }

  Widget _buildStatus(
    BuildContext context,
    IconData icon,
    Color color,
    String label, {
    VoidCallback? onTap,
  }) {
    final content = Row(
      mainAxisSize: widget.compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            label,
            maxLines: widget.compact ? 2 : null,
            overflow: widget.compact ? TextOverflow.ellipsis : null,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
    return Tooltip(
      message: label,
      child: Material(
        color: color.withValues(alpha: 0.1),
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: widget.compact
                ? BoxConstraints(
                    maxWidth: (MediaQuery.sizeOf(context).width * 0.4)
                        .clamp(0, 190)
                        .toDouble(),
                  )
                : null,
            width: widget.compact ? null : double.infinity,
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 8 : 16,
              vertical: 12,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}
