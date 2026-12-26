import 'package:material_ui/material_ui.dart';

Future<String?> showOndaTextInputDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String initialValue = '',
  String? hintText,
  String? helperText,
  int helperMaxLines = 2,
  TextInputType? keyboardType,
  TextCapitalization textCapitalization = TextCapitalization.none,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _OndaTextInputDialog(
      title: title,
      confirmLabel: confirmLabel,
      initialValue: initialValue,
      hintText: hintText,
      helperText: helperText,
      helperMaxLines: helperMaxLines,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
    ),
  );
}

class _OndaTextInputDialog extends StatefulWidget {
  const _OndaTextInputDialog({
    required this.title,
    required this.confirmLabel,
    required this.initialValue,
    this.hintText,
    this.helperText,
    this.helperMaxLines = 2,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
  });

  final String title;
  final String confirmLabel;
  final String initialValue;
  final String? hintText;
  final String? helperText;
  final int helperMaxLines;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;

  @override
  State<_OndaTextInputDialog> createState() => _OndaTextInputDialogState();
}

class _OndaTextInputDialogState extends State<_OndaTextInputDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: widget.keyboardType,
        textCapitalization: widget.textCapitalization,
        decoration: InputDecoration(
          hintText: widget.hintText,
          helperText: widget.helperText,
          helperMaxLines: widget.helperMaxLines,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
