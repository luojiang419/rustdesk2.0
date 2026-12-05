import 'package:flutter/material.dart';

import '../../common.dart';

class DeviceInputDialog extends StatefulWidget {
  final String title;
  final String detail;
  final String initialValue;

  const DeviceInputDialog({
    super.key,
    required this.title,
    required this.detail,
    this.initialValue = '',
  });

  @override
  State<DeviceInputDialog> createState() => _DeviceInputDialogState();
}

class _DeviceInputDialogState extends State<DeviceInputDialog> {
  late String value = widget.initialValue;

  void submit() {
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.detail),
            const SizedBox(height: 16),
            TextFormField(
              autofocus: true,
              initialValue: widget.initialValue,
              maxLength: 64,
              decoration: InputDecoration(
                labelText: translate('Device name'),
                border: const OutlineInputBorder(),
              ),
              onChanged: (text) => setState(() => value = text),
              onFieldSubmitted: (_) => submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(translate('Cancel'))),
        ElevatedButton(
          onPressed: submit,
          child: Text(translate('OK')),
        ),
      ],
    );
  }
}
