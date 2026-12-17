import 'dart:math';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';

class SoundService {
  final AudioPlayer _player = AudioPlayer();

  // 1) Doğru cevap: Parlak, canlı "ding/bong" zil sesi
  Future<void> playCorrectBong() async {
    final bytes = _buildToneWav(
      notes: [
        _Note(freqHz: 880, durationMs: 90, gain: 0.45),
        _Note(freqHz: 1318.5, durationMs: 180, gain: 0.4),
      ],
    );
    await _playBytes(bytes);
  }

  // 2) Yanlış cevap / süre bitimi: Aşağı düşen, mat "ooo / dong" tonu
  Future<void> playWrongBuzz() async {
    final bytes = _buildToneWav(
      notes: [
        _Note(freqHz: 260, durationMs: 140, gain: 0.42),
        _Note(freqHz: 185, durationMs: 240, gain: 0.42),
      ],
    );
    await _playBytes(bytes);
  }

  // 3) Kazanma (9/9 parça veya doğru erken tahmin): Yükselen kutlama zil serisi
  Future<void> playWinFanfare() async {
    final bytes = _buildToneWav(
      notes: [
        _Note(freqHz: 523.25, durationMs: 110, gain: 0.42),
        _Note(freqHz: 659.25, durationMs: 110, gain: 0.42),
        _Note(freqHz: 783.99, durationMs: 110, gain: 0.45),
        _Note(freqHz: 1046.5, durationMs: 280, gain: 0.48),
      ],
    );
    await _playBytes(bytes);
  }

  Future<void> _playBytes(Uint8List wavBytes) async {
    await _player.stop();
    await _player.play(BytesSource(wavBytes));
  }

  Uint8List _buildToneWav({
    required List<_Note> notes,
    int sampleRate = 22050,
  }) {
    int totalSamples = 0;
    for (final n in notes) {
      totalSamples += ((sampleRate * n.durationMs) / 1000).round();
    }

    final pcmSamples = Int16List(totalSamples);
    int offset = 0;

    for (final n in notes) {
      final count = ((sampleRate * n.durationMs) / 1000).round();
      for (int i = 0; i < count && offset < totalSamples; i++) {
        final t = i / sampleRate;
        final env = _envelope(i, count);
        final wave = sin(2 * pi * n.freqHz * t) +
            0.25 * sin(4 * pi * n.freqHz * t);
        final sample = (wave * n.gain * env * 32767).clamp(-32767, 32767).toInt();
        pcmSamples[offset++] = sample;
      }
    }

    final dataSize = pcmSamples.length * 2;
    final buffer = ByteData(44 + dataSize);

    // RIFF header
    _writeAscii(buffer, 0, 'RIFF');
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    _writeAscii(buffer, 8, 'WAVE');

    // fmt chunk
    _writeAscii(buffer, 12, 'fmt ');
    buffer.setUint32(16, 16, Endian.little);
    buffer.setUint16(20, 1, Endian.little); // PCM
    buffer.setUint16(22, 1, Endian.little); // Mono
    buffer.setUint32(24, sampleRate, Endian.little);
    buffer.setUint32(28, sampleRate * 2, Endian.little);
    buffer.setUint16(32, 2, Endian.little);
    buffer.setUint16(34, 16, Endian.little);

    // data chunk
    _writeAscii(buffer, 36, 'data');
    buffer.setUint32(40, dataSize, Endian.little);

    for (int i = 0; i < pcmSamples.length; i++) {
      buffer.setInt16(44 + i * 2, pcmSamples[i], Endian.little);
    }

    return buffer.buffer.asUint8List();
  }

  double _envelope(int index, int total) {
    final attack = max(1, (total * 0.08).round());
    final release = max(1, (total * 0.25).round());
    if (index < attack) {
      return index / attack;
    }
    if (index > total - release) {
      return max(0.0, (total - index) / release);
    }
    return 1.0;
  }

  void _writeAscii(ByteData data, int offset, String text) {
    for (int i = 0; i < text.length; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  void dispose() {
    _player.dispose();
  }
}

class _Note {
  final double freqHz;
  final int durationMs;
  final double gain;

  const _Note({
    required this.freqHz,
    required this.durationMs,
    required this.gain,
  });
}
