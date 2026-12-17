import 'package:flutter/material.dart';

Future<int?> showTaskColorPicker(BuildContext context, {int? currentColor}) {
  return showDialog<int>(
    context: context,
    builder: (context) => _TaskColorDialog(currentColor: currentColor),
  );
}

class _TaskColorDialog extends StatefulWidget {
  const _TaskColorDialog({this.currentColor});

  final int? currentColor;

  @override
  State<_TaskColorDialog> createState() => _TaskColorDialogState();
}

class _TaskColorDialogState extends State<_TaskColorDialog> {
  late HSVColor _color;

  @override
  void initState() {
    super.initState();
    _color = widget.currentColor == null
        ? HSVColor.fromColor(const Color(0xFF74A9C8))
        : HSVColor.fromColor(Color(widget.currentColor!));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Warna task'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: double.infinity,
            height: 40,
            decoration: BoxDecoration(
              color: _color.toColor(),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 12),
          _slider('Hue', _color.hue, 360, (value) => _color.withHue(value)),
          _slider(
            'Saturasi',
            _color.saturation,
            1,
            (value) => _color.withSaturation(value),
          ),
          _slider(
            'Terang',
            _color.value,
            1,
            (value) => _color.withValue(value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _color.toColor().toARGB32()),
          child: const Text('Pakai'),
        ),
      ],
    );
  }

  Widget _slider(
    String label,
    double value,
    double max,
    HSVColor Function(double) update,
  ) {
    return Row(
      children: [
        SizedBox(width: 72, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.clamp(0, max),
            max: max,
            onChanged: (next) => setState(() => _color = update(next)),
          ),
        ),
      ],
    );
  }
}
