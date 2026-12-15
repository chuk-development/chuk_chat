import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Energy-based endpointing for the Android PCM stream. The pre-roll keeps
/// quiet consonants immediately before the first voiced frame.
class AssistantMicrophone {
  AssistantMicrophone({required this.onUtterance, this.onLevel});

  /// One complete utterance as a 16 kHz mono WAV file.
  final void Function(Uint8List wav) onUtterance;

  /// Smoothed input level, 0..1, for the waveform.
  final void Function(double level)? onLevel;

  static const int sampleRate = 16000;
  static const int channels = 1;
  static const int _bytesPerSample = 2;

  /// Audio kept before speech is confirmed, so the onset is not cut off.
  static const Duration _preRoll = Duration(milliseconds: 320);

  /// Silence after speech that closes the utterance.
  static const Duration _silenceHold = Duration(milliseconds: 560);

  /// Speech shorter than this is a cough, a door, or a clipped word.
  static const Duration _minUtterance = Duration(milliseconds: 180);

  /// Hard cap so a noisy room cannot record forever.
  static const Duration _maxUtterance = Duration(seconds: 30);

  /// Absolute floor. Below this nothing counts as speech, however quiet the
  /// room is — otherwise the noise floor adapts down to silence itself.
  static const double _absoluteFloor = 0.006;

  /// Speech must exceed the tracked noise floor by this factor.
  static const double _floorMultiplier = 3.2;

  final BytesBuilder _utterance = BytesBuilder(copy: false);
  final List<Uint8List> _preRollChunks = <Uint8List>[];
  int _preRollBytes = 0;

  double _noiseFloor = _absoluteFloor / _floorMultiplier;
  double _level = 0;
  bool _inSpeech = false;
  Duration _speechLength = Duration.zero;
  Duration _silenceLength = Duration.zero;
  bool _paused = false;
  Duration _voiced = Duration.zero;
  double _quietest = 1;
  double _loudest = 0;

  void pause() {
    _paused = true;
    _resetUtterance();
    _level = 0;
    onLevel?.call(0);
  }

  void resume() => _paused = false;

  @visibleForTesting
  void debugFeed(Uint8List chunk) => feed(chunk);

  void feed(Uint8List chunk) {
    if (_paused || chunk.length < _bytesPerSample) return;
    final duration = _durationOf(chunk.length);
    final rms = _rms(chunk);
    // Compress the dynamic range so normal speech is visible even on mics
    // delivering quiet PCM. Silence stays flat.
    _setLevel(math.sqrt(math.max(0, rms - 0.002) * 6));

    final threshold = math.max(_absoluteFloor, _noiseFloor * _floorMultiplier);
    final isSpeech = rms >= threshold;

    if (!_inSpeech) {
      if (!isSpeech) {
        _trackNoiseFloor(rms);
        _pushPreRoll(chunk);
        return;
      }
      // Speech started. The pre-roll carries the onset that is already gone.
      // This chunk is NOT in it — it is appended below like every other one,
      // and pushing it here first would write it into the utterance twice.
      _inSpeech = true;
      _speechLength = Duration.zero;
      _silenceLength = Duration.zero;
      for (final buffered in _preRollChunks) {
        _utterance.add(buffered);
      }
      _preRollChunks.clear();
      _preRollBytes = 0;
    }

    _utterance.add(chunk);
    _speechLength += duration;
    _quietest = math.min(_quietest, rms);
    _loudest = math.max(_loudest, rms);
    // A fan already running at launch can exceed the initial floor. Without
    // this check it holds the detector open until the 30 second cap, and a
    // real question in the same room never sees a quiet ending.
    if (_speechLength >= const Duration(milliseconds: 1400) &&
        _loudest <= _quietest * 1.5) {
      _noiseFloor = _quietest;
      _resetUtterance();
      return;
    }
    if (isSpeech) _voiced += duration;
    _silenceLength = isSpeech ? Duration.zero : _silenceLength + duration;

    if (_silenceLength >= _silenceHold || _speechLength >= _maxUtterance) {
      _finishUtterance();
    }
  }

  void _finishUtterance() {
    final voiced = _voiced;
    final pcm = _utterance.takeBytes();
    _resetUtterance();
    if (voiced < _minUtterance) return;
    onUtterance(pcmToWav(pcm, sampleRate: sampleRate, channels: channels));
  }

  void _resetUtterance() {
    _utterance.clear();
    _preRollChunks.clear();
    _preRollBytes = 0;
    _inSpeech = false;
    _voiced = Duration.zero;
    _quietest = 1;
    _loudest = 0;
    _speechLength = Duration.zero;
    _silenceLength = Duration.zero;
  }

  void _pushPreRoll(Uint8List chunk) {
    _preRollChunks.add(chunk);
    _preRollBytes += chunk.length;
    final limit = _bytesOf(_preRoll);
    while (_preRollBytes > limit && _preRollChunks.length > 1) {
      _preRollBytes -= _preRollChunks.removeAt(0).length;
    }
  }

  /// Slow exponential tracking of the room. Rises slowly and falls quickly, so
  /// a passing truck does not deafen the assistant for the next minute.
  void _trackNoiseFloor(double rms) {
    final alpha = rms > _noiseFloor ? 0.02 : 0.15;
    _noiseFloor = _noiseFloor * (1 - alpha) + rms * alpha;
    if (_noiseFloor < _absoluteFloor / 4) _noiseFloor = _absoluteFloor / 4;
  }

  void _setLevel(double value) {
    final smoothed = _level * 0.6 + value.clamp(0.0, 1.0) * 0.4;
    final next = smoothed < .01 ? 0.0 : smoothed;
    if (next == _level || (next > 0 && (next - _level).abs() < .01)) return;
    _level = next;
    onLevel?.call(_level);
  }

  static Duration _durationOf(int bytes) => Duration(
    microseconds: (bytes / (_bytesPerSample * channels) / sampleRate * 1e6)
        .round(),
  );

  static int _bytesOf(Duration duration) =>
      (duration.inMicroseconds / 1e6 * sampleRate).round() *
      _bytesPerSample *
      channels;

  static double _rms(Uint8List chunk) {
    final view = ByteData.sublistView(chunk);
    var sum = 0.0;
    var count = 0;
    for (var i = 0; i + 1 < chunk.length; i += 2) {
      final sample = view.getInt16(i, Endian.little) / 32768.0;
      sum += sample * sample;
      count++;
    }
    if (count == 0) return 0;
    return math.sqrt(sum / count);
  }
}

/// Wraps raw 16-bit little-endian PCM in a 44-byte RIFF header.
Uint8List pcmToWav(
  Uint8List pcm, {
  required int sampleRate,
  required int channels,
}) {
  const int bitsPerSample = 16;
  final int byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
  final int blockAlign = channels * (bitsPerSample ~/ 8);
  final int dataSize = pcm.length;

  final header = ByteData(44);
  _writeAscii(header, 0, 'RIFF');
  header.setUint32(4, 36 + dataSize, Endian.little);
  _writeAscii(header, 8, 'WAVE');
  _writeAscii(header, 12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, blockAlign, Endian.little);
  header.setUint16(34, bitsPerSample, Endian.little);
  _writeAscii(header, 36, 'data');
  header.setUint32(40, dataSize, Endian.little);

  final out = Uint8List(44 + dataSize);
  out.setRange(0, 44, header.buffer.asUint8List());
  out.setRange(44, 44 + dataSize, pcm);
  return out;
}

void _writeAscii(ByteData buffer, int offset, String value) {
  for (var i = 0; i < value.length; i++) {
    buffer.setUint8(offset + i, value.codeUnitAt(i));
  }
}
