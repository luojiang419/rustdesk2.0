import 'package:flutter/material.dart';

import '../../common.dart';

class DeviceInputDialog extends StatefulWidget {
  final String title;
  final String detail;
  final String initialValue;
  final bool password;

  const DeviceInputDialog({
    super.key,
    required this.title,
    required this.detail,
    this.initialValue = '',
    this.password = false,
  });

  @override
  State<DeviceInputDialog> createState() => _DeviceInputDialogState();
}

class _DeviceInputDialogState extends State<DeviceInputDialog> {
  late String value = widget.initialValue;

  void submit() {
    if (!widget.password || value.isNotEmpty) Navigator.pop(context, value);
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
              obscureText: widget.password,
              enableSuggestions: !widget.password,
              autocorrect: !widget.password,
              maxLength: widget.password ? null : 64,
              decoration: InputDecoration(
                labelText:
                    translate(widget.password ? 'Password' : 'Device name'),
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
          onPressed: widget.password && value.isEmpty ? null : submit,
          child: Text(translate(widget.password ? 'Connect' : 'OK')),
        ),
      ],
    );
  }
}
