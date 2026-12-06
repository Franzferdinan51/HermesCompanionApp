// Converts the companion command catalogue (commands.dart's
// `companionCommandSpecs`: name -> {description, required, optional,
// timeout_ms}) into the Hermes Gadget SDK hello `actions` list:
// name -> {name, description, params: <JSON Schema object>}.
//
// The gateway only invokes actions the device advertised in hello
// (`hub.py` `DeviceSession.invoke_action` refuses unlisted names), so
// this catalogue IS the phone's gadget capability surface. The Kotlin
// reference client advertised buddy.vibrate / buddy.notify /
// buddy.battery; those names are covered by the phone.* / device.*
// commands in the catalogue, and GadgetService additionally accepts the
// buddy.* spellings as aliases (see service.dart).

/// One catalogue entry -> one SDK action advertisement.
Map<String, Object?> hermesActionFromSpec(
  String name,
  Map<String, Object?> spec,
) {
  final properties = <String, Object?>{};
  final required = <String>[];
  void addParams(Object? group, {required bool isRequired}) {
    if (group is! Map) return;
    group.forEach((key, value) {
      if (key is! String || value is! Map) return;
      properties[key] = _jsonSchemaParam(value.cast<String, Object?>());
      if (isRequired) required.add(key);
    });
  }

  addParams(spec['required'], isRequired: true);
  addParams(spec['optional'], isRequired: false);
  return {
    'name': name,
    'description': spec['description']?.toString() ?? '',
    'params': {
      'type': 'object',
      if (properties.isNotEmpty) 'properties': properties,
      if (required.isNotEmpty) 'required': required,
    },
  };
}

Map<String, Object?> _jsonSchemaParam(Map<String, Object?> param) {
  final out = <String, Object?>{};
  for (final key in const [
    'type',
    'description',
    'minimum',
    'maximum',
    'enum',
    'items',
    'default',
  ]) {
    final value = param[key];
    if (value != null) out[key] = value;
  }
  if (!out.containsKey('type')) out['type'] = 'string';
  return out;
}

/// The full hello `actions` list for [specs] (the map GadgetService was
/// constructed with), plus the gateway's special `camera.capture` action
/// (hub `tools.py` saves its RGB565 result as a PNG for the agent).
List<Map<String, Object?>> hermesActionCatalogue(
  Map<String, Object?> specs,
) {
  final actions = <Map<String, Object?>>[
    for (final entry in specs.entries)
      if (entry.value is Map)
        hermesActionFromSpec(
          entry.key,
          (entry.value as Map).cast<String, Object?>(),
        ),
    hermesCameraCaptureAction(),
  ];
  return actions;
}

/// The `camera.capture` action the gateway treats specially: the result
/// must be `{format: "rgb565le", width, height, image_b64}` with raw
/// little-endian RGB565 pixels, at most 640x512 (gateway
/// `camera_capture.py`). The executor implements it over the phone
/// bridge's RGB565 capture.
Map<String, Object?> hermesCameraCaptureAction() => {
  'name': 'camera.capture',
  'description':
      'Take one photo with the phone camera and return it as raw '
      'RGB565 pixels (format rgb565le, base64 in image_b64).',
  'params': {
    'type': 'object',
    'properties': {
      'facing': {
        'type': 'string',
        'description': 'Camera to use: "back" or "front". Default "back".',
        'enum': ['back', 'front'],
      },
    },
  },
};
