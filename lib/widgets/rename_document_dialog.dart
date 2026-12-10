import 'package:flutter/material.dart';

/// Shows a modal rename dialog whose [TextEditingController] lifecycle is owned
/// by the dialog [State] so it is disposed only after the route exit animation
/// completely unmounts.
Future<String?> showRenameDocumentDialog(
  BuildContext context, {
  required String initialValue,
  String? title,
  String? hintText,
  String? cancelLabel,
  String? saveLabel,
  int maxLength = 100,
}) {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  return showDialog<String>(
    context: context,
    builder: (_) => _RenameDocumentDialog(
      title: title ?? (zh ? '重命名文件' : 'Rename file'),
      hintText: hintText ?? (zh ? '输入新名称' : 'Enter new name'),
      cancelLabel: cancelLabel ?? (zh ? '取消' : 'Cancel'),
      saveLabel: saveLabel ?? (zh ? '保存' : 'Save'),
      initialValue: initialValue,
      maxLength: maxLength,
    ),
  );
}

class _RenameDocumentDialog extends StatefulWidget {
  const _RenameDocumentDialog({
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
  State<_RenameDocumentDialog> createState() => _RenameDocumentDialogState();
}

class _RenameDocumentDialogState extends State<_RenameDocumentDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isNotEmpty) Navigator.pop(context, trimmed);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: widget.maxLength,
      decoration: InputDecoration(hintText: widget.hintText),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.cancelLabel),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.saveLabel)),
    ],
  );
}
