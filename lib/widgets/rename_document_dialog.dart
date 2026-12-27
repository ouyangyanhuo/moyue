import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';

typedef RenameDocument = Future<ReadingDocument> Function(
  ReadingDocument document,
  String title,
);

/// 书库和阅读页共用改名流程，调用方只更新自己的标题或选区。
Future<ReadingDocument?> renameReadingDocument(
  BuildContext context,
  ReadingDocument document, {
  bool fromLibrary = false,
  RenameDocument? rename,
}) async {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  final name = await showRenameDocumentDialog(
    context,
    initialValue: document.title,
    hintText: fromLibrary ? (zh ? '文件名称' : 'File name') : null,
    saveLabel: fromLibrary ? context.l10n.save : null,
    cancelLabel: fromLibrary ? context.l10n.cancel : null,
  );
  if (!context.mounted || name == null || name == document.title) return null;
  try {
    final save = rename ?? MoyueStorageService.instance.renameDocument;
    return await save(document, name);
  } catch (error, stack) {
    logMoyueFailure('Rename document', error, stack);
    if (context.mounted) {
      showMoyueSnackBar(
        context,
        documentFailureMessage(context, error),
        title: fromLibrary ? (zh ? '重命名文件' : 'Rename file') : null,
      );
    }
    return null;
  }
}

/// Shows an edge-to-edge keyboard-docked Action Sheet for renaming files or
/// folders (Style 1: drag handle, top Cancel/Title/Save bar, divider, and a
/// fixed-height flat-bottom filled input box with a bottom indicator line).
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
          : BorderSide.none,
    ),
    builder: (_) => _RenameInputSheet(
      title: title ?? (zh ? '重命名文件' : 'Rename file'),
      hintText: hintText ?? (zh ? '输入新名称' : 'Enter new name'),
      helperText: helperText ?? '',
      cancelLabel: cancelLabel ?? (zh ? '取消' : 'Cancel'),
      saveLabel: saveLabel ?? (zh ? '保存' : 'Save'),
      initialValue: initialValue,
      maxLength: maxLength,
    ),
  );
}

List<Widget> inputSheetHeader(
  BuildContext context, {
  required Key handleKey,
  required String title,
  required String cancelLabel,
  required String saveLabel,
  required VoidCallback? onSave,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final inkMode = MoyueMotion.isInkModeOf(context);
  final saveColor = inkMode ? colors.onSurface : colors.primary;

  Widget button(String label, VoidCallback? onPressed, {bool save = false}) {
    final color = save ? saveColor : colors.onSurfaceVariant;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(48, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        label,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontSize: 15,
          fontWeight: save ? FontWeight.w600 : null,
          color: onPressed == null
              ? colors.onSurfaceVariant.withValues(alpha: 0.38)
              : color,
        ),
      ),
    );
  }

  return [
    Center(
      child: Container(
        key: handleKey,
        width: 34,
        height: 4,
        decoration: BoxDecoration(
          color: colors.onSurface.withValues(alpha: inkMode ? 0.55 : 0.18),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    ),
    const SizedBox(height: 10),
    Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            button(cancelLabel, () => Navigator.pop(context)),
            Expanded(
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
            ),
            button(saveLabel, onSave, save: true),
          ],
        ),
      ),
    ),
    Divider(
      height: 1,
      thickness: inkMode ? 0.9 : 0.7,
      color: inkMode
          ? colors.onSurface.withValues(alpha: 0.32)
          : colors.outlineVariant.withValues(alpha: 0.55),
    ),
  ];
}

class _RenameInputSheet extends StatefulWidget {
  const _RenameInputSheet({
    required this.title,
    required this.hintText,
    required this.helperText,
    required this.cancelLabel,
    required this.saveLabel,
    required this.initialValue,
    required this.maxLength,
  });

  final String title;
  final String hintText;
  final String helperText;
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
        : safeBottom + 16;
    final canSave = _controller.text.trim().isNotEmpty;
    final hasText = _controller.text.isNotEmpty;
    final underlineColor = inkMode
        ? colors.onSurface
        : _focusNode.hasFocus
        ? colors.primary
        : colors.outlineVariant;
    final underlineWidth = inkMode
        ? 1.8
        : _focusNode.hasFocus
        ? 1.6
        : 1.0;

    return Padding(
      key: const ValueKey('moyue-rename-input-sheet'),
      padding: EdgeInsets.only(top: 10, bottom: bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...inputSheetHeader(
            context,
            handleKey: const ValueKey('moyue-rename-sheet-handle'),
            title: widget.title,
            cancelLabel: widget.cancelLabel,
            saveLabel: widget.saveLabel,
            onSave: canSave ? _submit : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Style 1: fixed-height soft filled box with subtle top corners,
                // flat square bottom, and a crisp bottom indicator line.
                Container(
                  key: const ValueKey('moyue-rename-input-box'),
                  height: 48,
                  decoration: BoxDecoration(
                    color: inkMode
                        ? colors.onSurface.withValues(alpha: 0.035)
                        : colors.onSurface.withValues(
                            alpha: isDark ? 0.065 : 0.048,
                          ),
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(inkMode ? 4 : 8),
                    ),
                    border: Border(
                      bottom: BorderSide(
                        color: underlineColor,
                        width: underlineWidth,
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(12, 0, 10, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Theme(
                          data: theme.copyWith(
                            inputDecorationTheme: const InputDecorationTheme(
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              errorBorder: InputBorder.none,
                              focusedErrorBorder: InputBorder.none,
                            ),
                          ),
                          child: TextField(
                            controller: _controller,
                            focusNode: _focusNode,
                            autofocus: true,
                            maxLines: 1,
                            maxLength: widget.maxLength,
                            textInputAction: TextInputAction.done,
                            buildCounter: (
                              _, {
                              required currentLength,
                              required isFocused,
                              required maxLength,
                            }) => null,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontSize: 16,
                              height: 1.3,
                              color: colors.onSurface,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              isCollapsed: true,
                              filled: false,
                              fillColor: Colors.transparent,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              errorBorder: InputBorder.none,
                              focusedErrorBorder: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                              hintText: widget.hintText,
                              hintStyle: theme.textTheme.bodyLarge?.copyWith(
                                fontSize: 16,
                                color: colors.onSurfaceVariant.withValues(
                                  alpha: 0.58,
                                ),
                              ),
                            ),
                            onSubmitted: (_) => _submit(),
                          ),
                        ),
                      ),
                      if (hasText) ...[
                        const SizedBox(width: 8),
                        GestureDetector(
                          key: const ValueKey('moyue-rename-clear-button'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _clear,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: inkMode
                                  ? Colors.transparent
                                  : colors.onSurface.withValues(
                                      alpha: isDark ? 0.14 : 0.075,
                                    ),
                              shape: BoxShape.circle,
                              border: inkMode
                                  ? Border.all(
                                      color: colors.onSurface,
                                      width: 0.9,
                                    )
                                  : null,
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.close_rounded,
                              size: 13.5,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: widget.helperText.isEmpty
                          ? const SizedBox.shrink()
                          : Text(
                              widget.helperText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant.withValues(
                                  alpha: 0.78,
                                ),
                              ),
                            ),
                    ),
                    Text(
                      '${_controller.text.length} / ${widget.maxLength}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant.withValues(alpha: 0.78),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
