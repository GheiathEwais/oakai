import 'package:material_ui/material_ui.dart';

/// Image creation sheet with templates, styles, and aspect ratio selection.
class ImageCreateSheet extends StatefulWidget {
  const ImageCreateSheet({super.key, this.onSelect});
  final void Function(String prompt, String style, String aspect)? onSelect;

  @override
  State<ImageCreateSheet> createState() => _ImageCreateSheetState();
}

class _ImageCreateSheetState extends State<ImageCreateSheet> {
  String _style = 'auto';
  String _aspect = 'square';
  final _input = TextEditingController();

  static const _styles = [
    ('auto', 'Auto', Icons.auto_awesome),
    ('vivid', 'Vivid', Icons.palette),
    ('natural', 'Natural', Icons.nature),
  ];

  static const _aspects = [
    ('square', '1:1', Icons.crop_square),
    ('portrait', '2:3', Icons.crop_portrait),
    ('landscape', '3:2', Icons.crop_landscape),
  ];

  static const _templates = [
    (
      'Trending',
      [
        'A cozy coffee shop interior with warm lighting and plants',
        'Futuristic cityscape at sunset with flying cars',
        'A magical forest with glowing mushrooms at night',
        'Minimalist workspace with modern furniture',
      ]
    ),
    (
      'Art',
      [
        'Oil painting of a serene mountain lake',
        'Watercolor portrait of a jazz musician',
        'Abstract geometric pattern in bold colors',
        'Impressionist garden scene with flowers',
      ]
    ),
    (
      'Photos',
      [
        'Professional headshot with studio lighting',
        'Street photography in Tokyo at night',
        'Nature close-up of a butterfly on a flower',
        'Aerial view of a winding coastal road',
      ]
    ),
    (
      'Illustrations',
      [
        'Cartoon character mascot for a tech startup',
        'Children\'s book illustration of a friendly dragon',
        'Vintage travel poster for Paris',
        'Flat design icon set for a mobile app',
      ]
    ),
  ];

  void _select(String prompt) {
    widget.onSelect?.call(prompt, _style, _aspect);
    Navigator.pop(context);
  }

  void _submit() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _select(text);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scroll) => Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Create image',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _input,
                decoration: InputDecoration(
                  hintText: 'Describe what you want to create...',
                  filled: true,
                  fillColor: colors.surfaceContainerHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.send),
                    onPressed: _submit,
                  ),
                ),
                onSubmitted: (_) => _submit(),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Style',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SegmentedButton<String>(
                          segments: [
                            for (final (value, label, icon) in _styles)
                              ButtonSegment(
                                value: value,
                                label: Text(label),
                                icon: Icon(icon, size: 18),
                              ),
                          ],
                          selected: {_style},
                          onSelectionChanged: (s) =>
                              setState(() => _style = s.first),
                          showSelectedIcon: false,
                          style: ButtonStyle(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Aspect',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SegmentedButton<String>(
                        segments: [
                          for (final (value, label, icon) in _aspects)
                            ButtonSegment(
                              value: value,
                              tooltip: label,
                              icon: Icon(icon, size: 18),
                            ),
                        ],
                        selected: {_aspect},
                        onSelectionChanged: (s) =>
                            setState(() => _aspect = s.first),
                        showSelectedIcon: false,
                        style: ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _templates.length,
                itemBuilder: (context, i) {
                  final (category, prompts) = _templates[i];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 8),
                        child: Text(
                          category,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final prompt in prompts)
                            ActionChip(
                              label: Text(
                                prompt.length > 40
                                    ? '${prompt.substring(0, 40)}...'
                                    : prompt,
                              ),
                              onPressed: () => _select(prompt),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
