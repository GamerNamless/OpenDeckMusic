import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

void main() {
  group('Android media notification layout', () {
    test('keeps native transport first and shows pressed icons when enabled', () {
      final controls = buildMediaNotificationControls(
        playing: true,
        shuffleEnabled: true,
        repeatMode: MediaControlRepeatMode.all,
      );

      expect(controls, hasLength(5));
      expect(controls[0].action, MediaAction.skipToPrevious);
      expect(controls[1].action, MediaAction.pause);
      expect(controls[2].action, MediaAction.skipToNext);
      expect(controls[3].action, MediaAction.custom);
      expect(controls[3].customAction?.name, 'toggleShuffle');
      expect(controls[3].androidIcon, 'drawable/ic_shuffle_on');
      expect(controls[3].label, 'Перемешивание: вкл');
      expect(controls[4].action, MediaAction.custom);
      expect(controls[4].customAction?.name, 'cycleRepeat');
      expect(controls[4].androidIcon, 'drawable/ic_repeat_on');
      expect(controls[4].label, 'Повтор: очередь');
    });

    test('paused state offers play and off states use distinct dim icons', () {
      final controls = buildMediaNotificationControls(
        playing: false,
        shuffleEnabled: false,
        repeatMode: MediaControlRepeatMode.off,
      );

      expect(controls[1].action, MediaAction.play);
      expect(controls[3].androidIcon, 'drawable/ic_shuffle_off');
      expect(controls[3].label, 'Перемешивание: выкл');
      expect(controls[4].androidIcon, 'drawable/ic_repeat_off');
      expect(controls[4].label, 'Повтор: выкл');
    });

    test(
      'repeat-one has its own active icon and maps to the platform repeat mode',
      () {
        final controls = buildMediaNotificationControls(
          playing: true,
          shuffleEnabled: false,
          repeatMode: MediaControlRepeatMode.one,
        );

        expect(controls[3].androidIcon, 'drawable/ic_shuffle_off');
        expect(controls[4].androidIcon, 'drawable/ic_repeat_one');
        expect(controls[4].label, 'Повтор: трек');
        expect(
          toAudioServiceRepeatMode(MediaControlRepeatMode.off),
          AudioServiceRepeatMode.none,
        );
        expect(
          toAudioServiceRepeatMode(MediaControlRepeatMode.all),
          AudioServiceRepeatMode.all,
        );
        expect(
          toAudioServiceRepeatMode(MediaControlRepeatMode.one),
          AudioServiceRepeatMode.one,
        );
      },
    );

    test('notification exposes a seek bar and compact media controls', () {
      expect(
        mediaNotificationSystemActions,
        containsAll(<MediaAction>[
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        ]),
      );
      expect(mediaNotificationCompactIndices, [0, 1, 2]);
    });
  });
}
