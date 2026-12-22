import 'dart:convert';
import 'dart:io';

import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_local/music_source_local.dart';
import 'package:test/test.dart';

void _writeId3v1Mp3(File file, {required String title, required String artist, required String album}) {
  final tag = List<int>.filled(128, 0);
  void writeStr(int offset, String value, int maxLen) {
    final bytes = latin1.encode(value);
    for (var i = 0; i < bytes.length && i < maxLen; i++) {
      tag[offset + i] = bytes[i];
    }
  }

  writeStr(0, 'TAG', 3);
  writeStr(3, title, 30);
  writeStr(33, artist, 30);
  writeStr(63, album, 30);
  file.writeAsBytesSync(<int>[0xFF, 0xFB, 0x90, 0x64, ...tag]);
}

void main() {
  test('LocalFilesMusicSource scans audio files, reads ID3v1, searches and resolves LocalFileSource',
      () async {
    final dir = Directory.systemTemp.createTempSync('opendeck_local_src_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final sep = Platform.pathSeparator;
    final mp3 = File('${dir.path}${sep}tagged.mp3');
    _writeId3v1Mp3(mp3, title: 'Midnight Drive', artist: 'Synthwave', album: 'Neon');

    final wav = File('${dir.path}${sep}Daft Punk - Voyager.wav')
      ..writeAsBytesSync([0, 1, 2, 3]);
    File('${dir.path}${sep}notes.txt').writeAsStringSync('ignore me');

    final source = LocalFilesMusicSource(directories: [dir.path]);
    expect(await source.isAuthenticated(), isTrue);

    final tracks = await source.getRecommendations().toList();
    expect(tracks.length, 2);

    final mp3Track = tracks.firstWhere((t) => t.sourceId == mp3.absolute.path);
    expect(mp3Track.title, 'Midnight Drive');
    expect(mp3Track.artist, 'Synthwave');
    expect(mp3Track.album, 'Neon');

    final wavTrack = tracks.firstWhere((t) => t.sourceId == wav.absolute.path);
    expect(wavTrack.artist, 'Daft Punk');
    expect(wavTrack.title, 'Voyager');

    final searchHits = await source.search('voyager');
    expect(searchHits.length, 1);
    expect(searchHits.first.title, 'Voyager');

    final playback = await source.resolvePlayback(wavTrack.sourceId);
    expect(playback, isA<LocalFileSource>());
  });
}
