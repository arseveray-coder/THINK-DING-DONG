import 'package:audioplayers/audioplayers.dart';

class SoundService {
  final AudioPlayer _player = AudioPlayer();

  Future<void> playSuspense() async {
    await _player.stop();
    await _player.play(AssetSource('audio/suspense_tick.mp3'));
  }

  Future<void> playCorrectBong() async {
    await _player.stop();
    await _player.play(AssetSource('audio/correct_bong.mp3'));
  }

  Future<void> playWrongBuzz() async {
    await _player.stop();
    await _player.play(AssetSource('audio/wrong_buzz.mp3'));
  }

  void dispose() {
    _player.dispose();
  }
}
