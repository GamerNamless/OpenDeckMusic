import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

void main() {
  test('KernelController loads profile YAML and toggles dev:stub_probe',
      () async {
    const sampleYaml = '''
name: test-desktop
plugins:
  - id: dev:stub_probe
    config:
      probeLabel: unit-probe
      tickMs: 0
  - id: music_source:yandex
    config:
      filterAds: true
  - id: ui:theme_dark
  - id: future:experimental_plugin
''';

    final container = ProviderContainer(
      overrides: [
        profileYamlLoaderProvider.overrideWithValue((_) async => sampleYaml),
        tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
        playerServiceOverrideProvider.overrideWithValue(FakePlayerService()),
      ],
    );
    addTearDown(container.dispose);

    final initial = await container.read(kernelProvider.future);
    expect(initial.profile.name, 'test-desktop');
    expect(initial.isStubMounted, isTrue);
    expect(initial.stubProbeLabel, 'unit-probe');
    expect(initial.mountedPluginIds, contains('music_source:yandex'));
    expect(initial.mountedPluginIds, contains('ui:theme_dark'));
    expect(initial.report.skippedIds, contains('future:experimental_plugin'));

    await container.read(kernelProvider.notifier).toggleStubPlugin();
    final afterUnmount = container.read(kernelProvider).requireValue;
    expect(afterUnmount.isStubMounted, isFalse);
    expect(afterUnmount.stubProbeLabel, isNull);

    await container.read(kernelProvider.notifier).toggleStubPlugin();
    final afterRemount = container.read(kernelProvider).requireValue;
    expect(afterRemount.isStubMounted, isTrue);
    expect(afterRemount.stubProbeLabel, 'unit-probe');
  });
}
