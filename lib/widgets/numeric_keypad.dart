import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme/app_theme.dart';

class NumericKeypad extends StatelessWidget {
  final ValueChanged<String> onKeyPressed;
  final VoidCallback onDelete;
  final VoidCallback? onClear;
  final VoidCallback? onSubmit;
  final String submitLabel;
  final bool enabled;
  final FocusNode? keyboardFocusNode;

  const NumericKeypad({
    super.key,
    required this.onKeyPressed,
    required this.onDelete,
    this.onClear,
    this.onSubmit,
    this.submitLabel = 'Enter',
    this.enabled = true,
    this.keyboardFocusNode,
  });

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!enabled) return KeyEventResult.ignored;
    final key = event.logicalKey;
    const digits = [
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
      LogicalKeyboardKey.numpad0,
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8,
      LogicalKeyboardKey.numpad9,
    ];
    final index = digits.indexOf(key);
    final VoidCallback? action;
    if (index >= 0) {
      action = () => onKeyPressed('${index % 10}');
    } else if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      action = onDelete;
    } else if (key == LogicalKeyboardKey.escape) {
      action = onClear;
    } else if (key == LogicalKeyboardKey.enter) {
      // Enter still activates a specific key when Tab has focused it.
      action = node.hasPrimaryFocus ? onSubmit : null;
    } else if (key == LogicalKeyboardKey.numpadEnter) {
      action = onSubmit;
    } else {
      action = null;
    }
    if (action == null) return KeyEventResult.ignored;
    // Holding down a key must not repeat digits or send another attempt.
    if (event is KeyDownEvent) action();
    return KeyEventResult.handled;
  }

  Widget _buildKey(
    String label, {
    VoidCallback? action,
    bool secondary = false,
    Widget? symbol,
  }) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(4.0),
        child: Material(
          color: secondary ? AppColors.creamSubtle : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: AppColors.borderLight, width: 1.2),
          ),
          child: Semantics(
            label: label,
            button: true,
            enabled: enabled,
            child: InkWell(
              onTap: enabled ? (action ?? () => onKeyPressed(label)) : null,
              borderRadius: BorderRadius.circular(14),
              child: ExcludeSemantics(
                child: Container(
                  height: 58,
                  alignment: Alignment.center,
                  child:
                      symbol ??
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: secondary ? 16 : 22,
                          fontWeight: FontWeight.w700,
                          color: enabled
                              ? AppColors.textDark
                              : AppColors.textMuted,
                        ),
                      ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final keys = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [_buildKey('1'), _buildKey('2'), _buildKey('3')]),
        Row(children: [_buildKey('4'), _buildKey('5'), _buildKey('6')]),
        Row(children: [_buildKey('7'), _buildKey('8'), _buildKey('9')]),
        Row(
          children: [
            _buildKey(
              onClear == null ? 'Delete last digit' : 'Clear PIN',
              action: onClear ?? onDelete,
              secondary: true,
              symbol: Text(
                onClear == null ? 'Delete' : 'Clear',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            _buildKey('0'),
            _buildKey(
              'Delete last digit',
              action: onDelete,
              secondary: true,
              symbol: const Icon(
                Icons.backspace_outlined,
                color: AppColors.textDark,
                size: 20,
              ),
            ),
          ],
        ),
        if (onSubmit != null) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton(
              onPressed: enabled ? onSubmit : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                submitLabel,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ],
    );
    if (keyboardFocusNode == null) return keys;
    return Focus(
      focusNode: keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: keys,
    );
  }
}
