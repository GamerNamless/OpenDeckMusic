import 'package:yaml/yaml.dart';

class ProfileFormatException implements FormatException {
  ProfileFormatException(this.message, [this.source]);

  @override
  final String message;

  @override
  final Object? source;

  @override
  int? get offset => null;

  @override
  String toString() => 'ProfileFormatException: $message';
}

/// Single plugin declaration inside a YAML profile.
class ProfilePluginEntry {
  const ProfilePluginEntry({
    required this.id,
    this.enabled = true,
    this.config = const <String, Object?>{},
  });

  final String id;
  final bool enabled;
  final Map<String, Object?> config;
}

/// Parsed YAML profile describing the ordered list of plugins and their configs.
class ProfileConfig {
  const ProfileConfig({required this.name, required this.plugins});

  final String name;
  final List<ProfilePluginEntry> plugins;
}

/// Pure-Dart YAML profile parser.
///
/// Deliberately takes raw YAML strings (no `dart:io` coupling) so the exact
/// same loader works for Flutter bundled assets, desktop config files, and tests.
class ProfileLoader {
  const ProfileLoader._();

  static ProfileConfig parseYaml(String yamlContent, {String? fallbackName}) {
    final Object? decoded;
    try {
      decoded = loadYaml(yamlContent);
    } on YamlException catch (error) {
      throw ProfileFormatException('Invalid YAML: ${error.message}', error);
    }

    if (decoded is! YamlMap) {
      throw ProfileFormatException(
        'Profile root must be a YAML mapping, got ${decoded.runtimeType}.',
      );
    }

    final rawName = decoded['name'];
    final profileName = switch (rawName) {
      String value when value.trim().isNotEmpty => value.trim(),
      null => fallbackName ?? 'unnamed',
      _ => throw ProfileFormatException(
        'Profile "name" must be a non-empty string.',
      ),
    };

    final rawPlugins = decoded['plugins'];
    if (rawPlugins is! YamlList) {
      throw ProfileFormatException(
        'Profile "$profileName" must contain a "plugins" list.',
      );
    }

    final entries = <ProfilePluginEntry>[];
    final seenIds = <String>{};

    for (var i = 0; i < rawPlugins.length; i++) {
      final item = rawPlugins[i];
      if (item is! YamlMap) {
        throw ProfileFormatException(
          'Plugin entry #$i in "$profileName" must be a mapping.',
        );
      }

      final rawId = item['id'];
      if (rawId is! String || rawId.trim().isEmpty) {
        throw ProfileFormatException(
          'Plugin entry #$i in "$profileName" must define a non-empty string "id".',
        );
      }
      final id = rawId.trim();
      if (!seenIds.add(id)) {
        throw ProfileFormatException(
          'Duplicate plugin id "$id" in profile "$profileName".',
        );
      }

      final rawEnabled = item['enabled'];
      final bool enabled;
      if (rawEnabled == null) {
        enabled = true;
      } else if (rawEnabled is bool) {
        enabled = rawEnabled;
      } else {
        throw ProfileFormatException(
          'Plugin "$id" field "enabled" must be a boolean.',
        );
      }

      final rawConfig = item['config'];
      final Map<String, Object?> config;
      if (rawConfig == null) {
        config = const <String, Object?>{};
      } else if (rawConfig is YamlMap) {
        config = _convertYamlMap(rawConfig, pluginId: id);
      } else {
        throw ProfileFormatException(
          'Plugin "$id" field "config" must be a mapping.',
        );
      }

      entries.add(ProfilePluginEntry(id: id, enabled: enabled, config: config));
    }

    return ProfileConfig(
      name: profileName,
      plugins: List<ProfilePluginEntry>.unmodifiable(entries),
    );
  }

  static Map<String, Object?> _convertYamlMap(
    YamlMap map, {
    required String pluginId,
  }) {
    final result = <String, Object?>{};
    for (final entry in map.entries) {
      if (entry.key is! String) {
        throw ProfileFormatException(
          'Plugin "$pluginId" config keys must be strings, got ${entry.key.runtimeType}.',
        );
      }
      result[entry.key as String] = _convertYamlValue(
        entry.value,
        pluginId: pluginId,
      );
    }
    return Map<String, Object?>.unmodifiable(result);
  }

  static Object? _convertYamlValue(Object? value, {required String pluginId}) {
    if (value is YamlMap) {
      return _convertYamlMap(value, pluginId: pluginId);
    }
    if (value is YamlList) {
      return List<Object?>.unmodifiable(
        value.map((item) => _convertYamlValue(item, pluginId: pluginId)),
      );
    }
    return value;
  }
}
