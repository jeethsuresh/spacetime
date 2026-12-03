import 'package:flutter/material.dart';
import 'app_colours.dart';
import 'colour_value.dart';

const calendarColorNames = [
  'Green',
  'Blue',
  'Purple',
  'Orange',
  'Gold',
  'Teal',
  'Pink',
  'Grey',
];
const calendarPalette = [
  '#376B51',
  '#426EB4',
  '#9163B3',
  '#BE6946',
  '#B88A2C',
  '#368D94',
  '#B45578',
  '#6B7585',
];

class ColourPicker extends StatelessWidget {
  final String value;
  final String label;
  final ValueChanged<String>? onChanged;
  const ColourPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = 'calendar',
  });
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 7,
    runSpacing: 7,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (var i = 0; i < calendarPalette.length; i++)
        Semantics(
          label: '${calendarColorNames[i]} $label colour',
          button: true,
          selected: value.toUpperCase() == calendarPalette[i],
          child: Tooltip(
            message: calendarColorNames[i],
            child: InkWell(
              onTap:
                  onChanged == null
                      ? null
                      : () => onChanged!(calendarPalette[i]),
              borderRadius: BorderRadius.circular(24),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colourFromHex(calendarPalette[i]),
                  shape: BoxShape.circle,
                ),
                child:
                    value.toUpperCase() == calendarPalette[i]
                        ? const Icon(Icons.check, color: Colors.white, size: 20)
                        : null,
              ),
            ),
          ),
        ),
      OutlinedButton.icon(
        key: ValueKey('$label-custom-colour'),
        icon: Icon(Icons.colorize, color: colourFromHex(value)),
        label: Text('Custom colour · $value'),
        onPressed:
            onChanged == null
                ? null
                : () async {
                  final chosen = await showDialog<String>(
                    context: context,
                    builder: (_) => ColourPickerDialog(value: value),
                  );
                  if (chosen != null && context.mounted) onChanged!(chosen);
                },
      ),
    ],
  );
}

class ColourPickerDialog extends StatefulWidget {
  final String value;
  const ColourPickerDialog({super.key, required this.value});
  @override
  State<ColourPickerDialog> createState() => _ColourPickerDialogState();
}

class _ColourPickerDialogState extends State<ColourPickerDialog> {
  late HSVColor hsv = HSVColor.fromColor(colourFromHex(widget.value));
  late final hex = TextEditingController(text: widget.value);
  String? error;
  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  void change(HSVColor value) => setState(() {
    hsv = value;
    hex.text = colourToHex(value.toColor());
    error = null;
  });
  void save() {
    final value = normalizedColour(hex.text);
    if (value == null) {
      setState(() => error = 'Enter six hex digits, for example #7C3AED.');
      return;
    }
    Navigator.pop(context, value);
  }

  Widget slider(
    String label,
    double value,
    double max,
    ValueChanged<double> changed,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      Slider(
        label: '$label ${value.round()}',
        value: value,
        max: max,
        onChanged: changed,
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Choose a colour'),
    content: SizedBox(
      width: 340,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 64,
              decoration: BoxDecoration(
                color: hsv.toColor(),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('custom-colour-hex'),
              controller: hex,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 7,
              decoration: InputDecoration(
                labelText: 'Hex colour',
                hintText: '#7C3AED',
                errorText: error,
              ),
              onChanged: (text) {
                final value = normalizedColour(text);
                setState(() {
                  error = null;
                  if (value != null) {
                    hsv = HSVColor.fromColor(colourFromHex(value));
                  }
                });
              },
              onSubmitted: (_) => save(),
            ),
            Container(
              height: 10,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                gradient: const LinearGradient(
                  colors: [
                    Colors.red,
                    Colors.yellow,
                    Colors.green,
                    Colors.cyan,
                    Colors.blue,
                    Colors.purple,
                    Colors.red,
                  ],
                ),
              ),
            ),
            slider('Hue', hsv.hue, 360, (v) => change(hsv.withHue(v))),
            slider(
              'Saturation',
              hsv.saturation * 100,
              100,
              (v) => change(hsv.withSaturation(v / 100)),
            ),
            slider(
              'Brightness',
              hsv.value * 100,
              100,
              (v) => change(hsv.withValue(v / 100)),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('apply-custom-colour'),
        onPressed: save,
        child: const Text('Use colour'),
      ),
    ],
  );
}
