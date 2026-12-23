import 'package:flutter/material.dart';

/// How the components of an object are grouped and drawn, in the order of the
/// list one adds them from.
const partGroups = {
  'look': {
    'Sprite': Icons.image_outlined,
    'Animation': Icons.animation_rounded,
    'Tiles': Icons.grid_on_rounded,
    'Shape': Icons.category_outlined,
    'Text': Icons.title_rounded,
    'Particles': Icons.auto_awesome_outlined,
    'Model': Icons.view_in_ar_outlined,
    'Layer': Icons.layers_outlined,
  },
  'motion': {
    'Position2D': Icons.control_camera_rounded,
    'Position3D': Icons.control_camera_rounded,
    'Body': Icons.directions_run_rounded,
    'Path': Icons.route_outlined,
    'Spin': Icons.rotate_right_rounded,
    'Screen': Icons.push_pin_outlined,
  },
  'rules': {
    'Box': Icons.crop_free_rounded,
    'Box3D': Icons.crop_free_rounded,
    'Event': Icons.bolt_rounded,
    'Button': Icons.smart_button_outlined,
  },
  'code': {'Script': Icons.code_rounded},
  'stage': {
    'Camera': Icons.videocam_outlined,
    'Camera3D': Icons.videocam_outlined,
    'Light3D': Icons.wb_sunny_outlined,
    'Background': Icons.format_color_fill_rounded,
    'Fade': Icons.gradient_rounded,
  },
};

/// What an Event does, in the order of the list one adds an action from.
const actionIcons = {
  'spawn': Icons.add_box_outlined,
  'remove': Icons.delete_outline,
  'show': Icons.visibility_outlined,
  'hide': Icons.visibility_off_outlined,
  'add': Icons.exposure_plus_1_rounded,
  'set': Icons.pin_outlined,
  'play': Icons.music_note_outlined,
  'stop': Icons.music_off_outlined,
  'burst': Icons.auto_awesome_outlined,
  'camera': Icons.videocam_outlined,
  'call': Icons.code_rounded,
  'enable': Icons.toggle_on_outlined,
  'disable': Icons.toggle_off_outlined,
  'sleep': Icons.bedtime_outlined,
  'wake': Icons.wb_sunny_outlined,
};

IconData partIcon(String type) => partGroups.values
    .expand((g) => g.entries)
    .firstWhere(
      (e) => e.key == type,
      orElse: () => const MapEntry('', Icons.extension_outlined),
    )
    .value;

/// What an object is, told by the most telling of its components.
IconData objectIcon(Map<String, dynamic> object) {
  if (object['prefab'] != null) return Icons.widgets_outlined;
  final types = {
    for (final c in object['components'] as List) c['type'] as String,
  };
  const telling = [
    'Camera', 'Camera3D', 'Light3D', 'Button', 'Text', 'Tiles', //
    'Particles', 'Model', 'Animation', 'Sprite', 'Shape',
    'Background', 'Fade', 'Script', 'Event', 'Path', 'Box', 'Box3D',
  ];
  final type = telling.where(types.contains).firstOrNull;
  return type == null ? Icons.adjust_rounded : partIcon(type);
}
