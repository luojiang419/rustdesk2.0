import 'dart:async';

import 'package:flutter/material.dart';

import '../../common.dart' show translate;

class RemoteCodeField extends StatefulWidget {
  const RemoteCodeField({
    super.key,
    required this.code,
    required this.onSave,
    this.editable = true,
  });

  final String code;
  final Future<String> Function(String) onSave;
  final bool editable;

  @override
  State<RemoteCodeField> createState() => _RemoteCodeFieldState();
}

class _RemoteCodeFieldState extends State<RemoteCodeField> {
  late final TextEditingController _controller;
  late String _confirmed;
  final _focus = FocusNode();
  Timer? _debounce;
  bool _saving = false;
  bool _saveFailed = false;

  String get _displayCode =>
      _confirmed.isEmpty && widget.editable ? '1234' : _confirmed;

  @override
  void initState() {
    super.initState();
    _confirmed = widget.code;
    _controller = TextEditingController(text: _displayCode);
    _focus.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(RemoteCodeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_saving) return;
    if (widget.code == oldWidget.code &&
        widget.editable == oldWidget.editable) {
      return;
    }
    final oldDisplay =
        _confirmed.isEmpty && oldWidget.editable ? '1234' : _confirmed;
    final followsSavedCode = _controller.text == oldDisplay;
    _confirmed = widget.code;
    if (followsSavedCode) _showCode(_displayCode);
  }

  void _showCode(String code) {
    _controller.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );
  }

  void _onFocusChange() {
    if (_focus.hasFocus) return;
    if (_controller.text.isEmpty) {
      _showCode(_displayCode);
    } else if (_confirmed.isNotEmpty) {
      unawaited(_save());
    }
  }

  void _scheduleSave(String value) {
    _debounce?.cancel();
    if (_saveFailed) setState(() => _saveFailed = false);
    if (_confirmed.isEmpty || value.isEmpty || value == _confirmed) return;
    _debounce = Timer(const Duration(milliseconds: 350), _save);
  }

  Future<void> _save() async {
    _debounce?.cancel();
    if (_saving || !widget.editable) return;
    final draft = _controller.text;
    if (draft.isEmpty || draft == _confirmed) return;

    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      final saved = await widget.onSave(draft);
      if (!mounted) return;
      _confirmed = saved;
      if (_controller.text == draft) _showCode(saved);
    } catch (error) {
      if (mounted) _saveFailed = true;
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        if (_controller.text != draft) _scheduleSave(_controller.text);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      readOnly: !widget.editable,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.done,
      onChanged: _scheduleSave,
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(
        labelText: translate('Remote Code'),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        errorText: _saveFailed ? translate('Failed to save remote code') : null,
        suffixIcon: widget.editable && _confirmed.isEmpty
            ? IconButton(
                tooltip: translate('Save'),
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.check, size: 20),
              )
            : null,
      ),
    );
  }
}
