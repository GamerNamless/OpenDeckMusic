import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

void main() {
  group('Android media notification layout', () {
    test('has shuffle, previous, play/pause, next and repeat in order', () {
      final controls = buildMediaNotificationControls(
        playing: true,
        shuffleEnabled: true,
        repeatMode: MediaControlRepeatMode.all,
      );

      expect(controls, hasLength(5));
      expect(controls[0].action, MediaAction.custom);
      expect(controls[0].customAction?.name, 'toggleShuffle');
      expect(controls[0].androidIcon, 'drawable/ic_shuffle');
      expect(controls[0].label, 'Перемешивание: вкл');
      expect(controls[1].action, MediaAction.skipToPrevious);
      expect(controls[2].action, MediaAction.pause);
      expect(controls[3].action, MediaAction.skipToNext);
      expect(controls[4].action, MediaAction.custom);
      expect(controls[4].customAction?.name, 'cycleRepeat');
      expect(controls[4].androidIcon, 'drawable/ic_repeat');
      expect(controls[4].label, 'Повтор: очередь');
    });

    test('paused state offers play and off states use slashed icons', () {
      final controls = buildMediaNotificationControls(
        playing: false,
        shuffleEnabled: false,
        repeatMode: MediaControlRepeatMode.off,
      );

      expect(controls[2].action, MediaAction.play);
      expect(controls[0].androidIcon, 'drawable/ic_shuffle_off');
      expect(controls[4].androidIcon, 'drawable/ic_repeat_off');
      expect(controls[4].label, 'Повтор: выкл');
    });

    test(
      'repeat-one has its own icon and maps to the platform repeat mode',
      () {
        final controls = buildMediaNotificationControls(
          playing: true,
          shuffleEnabled: false,
          repeatMode: MediaControlRepeatMode.one,
        );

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
      expect(mediaNotificationCompactIndices, [1, 2, 3]);
    });
  });
}
