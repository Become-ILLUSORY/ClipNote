import 'package:material_ui/material_ui.dart';

import 'excerpt_logic.dart';

/// Floating excerpt tool capsule: five tools, current color, and the
/// continuous / auto-extend switches. Always rendered above every
/// gesture overlay so it can never be blocked by a selection layer.
class ExcerptToolbar extends StatelessWidget {
  const ExcerptToolbar({
    super.key,
    required this.tool,
    required this.onTool,
    required this.color,
    required this.colors,
    required this.onColor,
    required this.continuous,
    required this.onContinuous,
    required this.autoExtend,
    required this.onAutoExtend,
  });

  final ExcerptTool tool;
  final ValueChanged<ExcerptTool> onTool;
  final int color;
  final List<int> colors;
  final ValueChanged<int> onColor;
  final bool continuous;
  final ValueChanged<bool> onContinuous;
  final bool autoExtend;
  final ValueChanged<bool> onAutoExtend;

  Widget _toolChip(ExcerptTool value, IconData icon, String label) {
    final selected = tool == value;
    return Material(
      color: selected ? const Color(0xFF0B6FE0) : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        key: ValueKey('excerpt-tool-${value.name}'),
        borderRadius: BorderRadius.circular(999),
        onTap: () => onTool(value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 16,
                  color: selected ? Colors.white : const Color(0xFF5A6B7A)),
              const SizedBox(width: 4),
              Text(label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : const Color(0xFF5A6B7A),
                  )),
            ],
          ),
        ),
      ),
    );
  }

  Widget _switchChip(String label, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: FilterChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: value,
        showCheckmark: true,
        onSelected: onChanged,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final excerpting = tool != ExcerptTool.read;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(color: Color(0x220B3A66), blurRadius: 16, offset: Offset(0, 5)),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _toolChip(ExcerptTool.read, Icons.pan_tool_alt_outlined, '阅读'),
            _toolChip(ExcerptTool.text, Icons.border_color_outlined, '文字'),
            _toolChip(ExcerptTool.rect, Icons.crop_square_outlined, '框选'),
            _toolChip(ExcerptTool.lasso, Icons.gesture_outlined, '套索'),
            if (excerpting) ...[
              Container(
                width: 1,
                height: 22,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                color: const Color(0xFFD9E4F0),
              ),
              for (final c in colors)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: InkWell(
                    key: ValueKey('excerpt-color-$c'),
                    onTap: () => onColor(c),
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color == c ? Colors.black54 : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              _switchChip('连续摘录', continuous, onContinuous),
              _switchChip('扩到整句', autoExtend, onAutoExtend),
            ],
          ],
        ),
      ),
    );
  }
}
