import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

/// Shows an edge-to-edge keyboard-docked bottom input sheet for renaming files
/// or folders.
///
/// The [TextEditingController] is owned by the sheet [State] so it is disposed
/// only after the modal route's exit transition completely unmounts.
Future<String?> showRenameDocumentDialog(
  BuildContext context, {
  required String initialValue,
  String? title,
  String? hintText,
  String? helperText,
  String? cancelLabel,
  String? saveLabel,
  int maxLength = 100,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final inkMode = MoyueMotion.isInkModeOf(context);
  final zh = Localizations.localeOf(context).languageCode == 'zh';

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: inkMode ? colors.surface : colors.surfaceContainerLow,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(inkMode ? 6 : 22),
      ),
      side: inkMode
          ? BorderSide(color: colors.onSurface, width: 1.2)
          : BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.35),
              width: 0.6,
            ),
    ),
    builder: (_) => _RenameInputSheet(
      title: title ?? (zh ? '重命名文件' : 'Rename file'),
      hintText: hintText ?? (zh ? '输入新名称' : 'Enter new name'),
      cancelLabel: cancelLabel ?? (zh ? '取消' : 'Cancel'),
      saveLabel: saveLabel ?? (zh ? '保存' : 'Save'),
      initialValue: initialValue,
      maxLength: maxLength,
    ),
  );
}

class _RenameInputSheet extends StatefulWidget {
  const _RenameInputSheet({
    required this.title,
    required this.hintText,
    required this.cancelLabel,
    required this.saveLabel,
    required this.initialValue,
    required this.maxLength,
  });

  final String title;
  final String hintText;
  final String cancelLabel;
  final String saveLabel;
  final String initialValue;
  final int maxLength;

  @override
  State<_RenameInputSheet> createState() => _RenameInputSheetState();
}

class _RenameInputSheetState extends State<_RenameInputSheet> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
    _controller.addListener(_onTextChanged);
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isNotEmpty) Navigator.pop(context, trimmed);
  }

  void _clear() {
    _controller.clear();
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final bottomPadding = keyboardBottom > 0
        ? keyboardBottom + 14
        : safeBottom + 18;
    final canSave = _controller.text.trim().isNotEmpty;
    final hasText = _controller.text.isNotEmpty;
    final inputRadius = BorderRadius.circular(inkMode ? 4 : 14);
    final buttonRadius = BorderRadius.circular(inkMode ? 4 : 13);

    return Padding(
      key: const ValueKey('moyue-rename-input-sheet'),
      padding: EdgeInsets.fromLTRB(20, 18, 20, bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${_controller.text.length} / ${widget.maxLength}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant.withValues(alpha: 0.72),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: inkMode
                  ? colors.surface
                  : colors.onSurface.withValues(alpha: isDark ? 0.08 : 0.055),
              borderRadius: inputRadius,
              border: Border.all(
                color: inkMode
                    ? colors.onSurface
                    : _focusNode.hasFocus
                    ? colors.onSurface.withValues(alpha: isDark ? 0.24 : 0.16)
                    : colors.onSurface.withValues(alpha: isDark ? 0.10 : 0.07),
                width: inkMode ? 1.1 : 0.9,
              ),
            ),
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    autofocus: true,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: widget.maxLength,
                    textInputAction: TextInputAction.done,
                    buildCounter:
                        (
                          _, {
                          required currentLength,
                          required isFocused,
                          required maxLength,
                        }) => null,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15.5,
                      height: 1.45,
                      fontWeight: FontWeight.w500,
                      color: colors.onSurface,
                    ),
                    // Use collapsed decoration so global InputDecorationTheme
                    // borders and fill never render a nested outline inside
                    // our custom single-layer field container.
                    decoration: InputDecoration.collapsed(
                      hintText: widget.hintText,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 15.5,
                        height: 1.45,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.58),
                      ),
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                ),
                if (hasText) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    key: const ValueKey('moyue-rename-clear-button'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _clear,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: inkMode
                            ? Colors.transparent
                            : colors.onSurface.withValues(
                                alpha: isDark ? 0.14 : 0.08,
                              ),
                        shape: BoxShape.circle,
                        border: inkMode
                            ? Border.all(color: colors.onSurface, width: 0.9)
                            : null,
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 45,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(
                      backgroundColor: inkMode
                          ? colors.surface
                          : colors.onSurface.withValues(
                              alpha: isDark ? 0.09 : 0.065,
                            ),
                      foregroundColor: colors.onSurface,
                      shape: RoundedRectangleBorder(
                        borderRadius: buttonRadius,
                        side: inkMode
                            ? BorderSide(color: colors.onSurface, width: 1.0)
                            : BorderSide.none,
                      ),
                    ),
                    child: Text(
                      widget.cancelLabel,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 45,
                  child: FilledButton(
                    onPressed: canSave ? _submit : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.onSurface,
                      foregroundColor: colors.surface,
                      disabledBackgroundColor: colors.onSurface.withValues(
                        alpha: isDark ? 0.16 : 0.14,
                      ),
                      disabledForegroundColor: colors.surface.withValues(
                        alpha: 0.72,
                      ),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: buttonRadius),
                    ),
                    child: Text(
                      widget.saveLabel,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: canSave
                            ? colors.surface
                            : colors.onSurface.withValues(alpha: 0.38),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
