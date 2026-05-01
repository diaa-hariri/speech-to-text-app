import 'dart:io';
import 'dart:typed_data';

/// Minimal RIFF/WAVE PCM-16 reader/writer.
///
/// Tolerates non-PCM chunks ("LIST", "JUNK", etc.) before "data" — scans for
/// "data" rather than assuming offset 36. Only PCM-16 mono is supported,
/// which is exactly what the recorder produces (Phase 1 settings).

class WavData {
  WavData({
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.samples,
  });

  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final Int16List samples;

  Duration get duration =>
      Duration(milliseconds: ((samples.length / channels) * 1000 / sampleRate).round());
}

class WavParseException implements Exception {
  WavParseException(this.message);
  final String message;
  @override
  String toString() => 'WavParseException: $message';
}

WavData readWav(File file) {
  final bytes = file.readAsBytesSync();
  if (bytes.length < 44) {
    throw WavParseException('File too small to be a WAV (${bytes.length} bytes)');
  }
  final bd = ByteData.sublistView(bytes);

  if (_ascii4(bd, 0) != 'RIFF' || _ascii4(bd, 8) != 'WAVE') {
    throw WavParseException('Not a RIFF/WAVE file');
  }

  // Walk chunks looking for "fmt " and "data".
  int? fmtOffset;
  int? fmtSize;
  int? dataOffset;
  int? dataSize;

  int p = 12; // first chunk after the RIFF/WAVE preamble
  while (p + 8 <= bytes.length) {
    final id = _ascii4(bd, p);
    final size = bd.getUint32(p + 4, Endian.little);
    final payloadStart = p + 8;
    if (id == 'fmt ') {
      fmtOffset = payloadStart;
      fmtSize = size;
    } else if (id == 'data') {
      dataOffset = payloadStart;
      dataSize = size;
      break; // PCM samples; we don't care about chunks after this
    }
    // chunks are word-aligned
    p = payloadStart + size + (size.isOdd ? 1 : 0);
  }

  if (fmtOffset == null || dataOffset == null) {
    throw WavParseException('Missing fmt or data chunk');
  }
  if (fmtSize! < 16) {
    throw WavParseException('fmt chunk too small ($fmtSize)');
  }

  final audioFormat = bd.getUint16(fmtOffset, Endian.little);
  final channels = bd.getUint16(fmtOffset + 2, Endian.little);
  final sampleRate = bd.getUint32(fmtOffset + 4, Endian.little);
  final bitsPerSample = bd.getUint16(fmtOffset + 14, Endian.little);

  if (audioFormat != 1) {
    throw WavParseException('Only PCM is supported (got format=$audioFormat)');
  }
  if (bitsPerSample != 16) {
    throw WavParseException('Only 16-bit PCM is supported (got $bitsPerSample)');
  }

  final sampleByteCount = dataSize!;
  final sampleCount = sampleByteCount ~/ 2;
  final samples = Int16List(sampleCount);
  // Copy little-endian int16s.
  for (int i = 0; i < sampleCount; i++) {
    samples[i] = bd.getInt16(dataOffset + i * 2, Endian.little);
  }

  return WavData(
    sampleRate: sampleRate,
    channels: channels,
    bitsPerSample: bitsPerSample,
    samples: samples,
  );
}

/// Write a PCM-16 mono WAV to [file].
void writeWav(
  File file,
  Int16List samples, {
  required int sampleRate,
  int channels = 1,
}) {
  const bitsPerSample = 16;
  final byteRate = sampleRate * channels * bitsPerSample ~/ 8;
  final blockAlign = channels * bitsPerSample ~/ 8;
  final dataSize = samples.length * 2;
  final fileSize = 36 + dataSize;

  final out = BytesBuilder();
  void writeAscii(String s) => out.add(s.codeUnits);
  void writeU32(int v) {
    final b = ByteData(4)..setUint32(0, v, Endian.little);
    out.add(b.buffer.asUint8List());
  }

  void writeU16(int v) {
    final b = ByteData(2)..setUint16(0, v, Endian.little);
    out.add(b.buffer.asUint8List());
  }

  // RIFF header
  writeAscii('RIFF');
  writeU32(fileSize);
  writeAscii('WAVE');

  // fmt chunk
  writeAscii('fmt ');
  writeU32(16); // PCM chunk size
  writeU16(1); // audio format = PCM
  writeU16(channels);
  writeU32(sampleRate);
  writeU32(byteRate);
  writeU16(blockAlign);
  writeU16(bitsPerSample);

  // data chunk
  writeAscii('data');
  writeU32(dataSize);

  // PCM samples (little-endian int16)
  final pcmBytes = ByteData(dataSize);
  for (int i = 0; i < samples.length; i++) {
    pcmBytes.setInt16(i * 2, samples[i], Endian.little);
  }
  out.add(pcmBytes.buffer.asUint8List());

  file.writeAsBytesSync(out.toBytes());
}

String _ascii4(ByteData bd, int offset) {
  return String.fromCharCodes([
    bd.getUint8(offset),
    bd.getUint8(offset + 1),
    bd.getUint8(offset + 2),
    bd.getUint8(offset + 3),
  ]);
}
