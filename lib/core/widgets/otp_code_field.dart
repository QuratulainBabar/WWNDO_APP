import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/keyboard_utils.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

class OtpCodeField extends StatefulWidget {
  const OtpCodeField({
    super.key,
    required this.controller,
    required this.focusNode,
    this.onChanged,
    this.length = 6,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String>? onChanged;
  final int length;

  @override
  State<OtpCodeField> createState() => _OtpCodeFieldState();
}

class _OtpCodeFieldState extends State<OtpCodeField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    widget.focusNode.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      requestSoftKeyboard(widget.focusNode);
    });
  }

  @override
  void didUpdateWidget(covariant OtpCodeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onChanged);
      widget.focusNode.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    widget.focusNode.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() => setState(() {});

  /// Next empty slot while typing/deleting; last slot when filled.
  int get _activeIndex {
    if (!widget.focusNode.hasFocus) return -1;
    final len = widget.controller.text.length;
    if (len >= widget.length) return widget.length - 1;
    return len;
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final controller = widget.controller;
    final activeIndex = _activeIndex;

    return Stack(
      children: [
        // Visual boxes only — taps must reach the TextField above.
        IgnorePointer(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < widget.length; i++)
                _OtpBox(
                  digit: i < controller.text.length
                      ? controller.text[i]
                      : '',
                  active: i == activeIndex,
                  showCursor: i == activeIndex && i >= controller.text.length,
                  typo: typo,
                ),
            ],
          ),
        ),
        // Transparent input covering the boxes so the first tap focuses
        // and opens the keyboard (requestFocus alone is a no-op when already focused).
        Positioned.fill(
          child: TextField(
            controller: controller,
            focusNode: widget.focusNode,
            onTap: ensureSoftKeyboardVisible,
            onTapOutside: dismissKeyboardOnTapOutside,
            keyboardType: TextInputType.number,
            maxLength: widget.length,
            autofocus: true,
            showCursor: false,
            enableInteractiveSelection: false,
            style: const TextStyle(color: Colors.transparent),
            cursorColor: Colors.transparent,
            decoration: const InputDecoration(
              // Override app OutlineInputBorder theme so no blue overlay shows.
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              focusedErrorBorder: InputBorder.none,
              filled: false,
              counterText: '',
              contentPadding: EdgeInsets.zero,
              isCollapsed: true,
            ),
            onChanged: widget.onChanged,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
        ),
      ],
    );
  }
}

class _OtpBox extends StatelessWidget {
  const _OtpBox({
    required this.digit,
    required this.active,
    required this.showCursor,
    required this.typo,
  });

  final String digit;
  final bool active;
  final bool showCursor;
  final AppTypography typo;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: 46,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: active ? AppColors.primary : AppColors.border,
          width: active ? 2.5 : 1.5,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.28),
                  blurRadius: 6,
                  spreadRadius: 0.5,
                ),
              ]
            : null,
      ),
      child: showCursor
          ? const _BlinkingCursor()
          : Text(
              digit,
              style: typo.h2.copyWith(fontWeight: FontWeight.w700),
            ),
    );
  }
}

class _BlinkingCursor extends StatefulWidget {
  const _BlinkingCursor();

  @override
  State<_BlinkingCursor> createState() => _BlinkingCursorState();
}

class _BlinkingCursorState extends State<_BlinkingCursor>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 530),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.15, end: 1).animate(_controller),
      child: Container(
        width: 2,
        height: 24,
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }
}
