import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

enum BadgeTone { primary, navy, success, warning, danger, neutral }

class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.label,
    this.tone = BadgeTone.neutral,
    this.icon,
  });

  final String label;
  final BadgeTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, Color border) = switch (tone) {
      BadgeTone.primary => (AppColors.primarySoft, AppColors.primaryHover, AppColors.primaryBorder),
      BadgeTone.navy => (AppColors.primarySoft, AppColors.darkNavy, AppColors.primaryBorder),
      BadgeTone.success => (AppColors.successSoft, AppColors.success, const Color(0xFFBBF7D0)),
      BadgeTone.warning => (AppColors.warningSoft, const Color(0xFFB45309), const Color(0xFFFDE68A)),
      BadgeTone.danger => (AppColors.dangerSoft, AppColors.danger, const Color(0xFFFECACA)),
      BadgeTone.neutral => (AppColors.surfaceSubtle, AppColors.textSecondary, AppColors.border),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
