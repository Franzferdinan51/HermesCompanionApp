// Media helpers for the Hermes gadget flows (stage 3):
//
//  - [rgb565ToPng]: gateway face frames arrive as raw little-endian
//    RGB565 (hub.py `_send_face`); the stage character pipeline eats
//    PNG bytes (same path as the bundled avatar), so convert here.
//  - [wavBytesForPcm] / [pcmFromWav]: spoken replies arrive as raw
//    PCM16 binary frames and leave as a WAV the app's audio player can
//    play; hold-to-talk recordings come back from the phone bridge as
//    WAV and go up to Hermes STT as raw PCM16 frames.

import 'dart:io';
import 'dart:typed_data';

/// Encodes tightly packed little-endian [rgb565] pixels ([width] x
/// [height]) as an 8-bit RGB PNG. Returns null when the buffer does not
/// hold exactly width*height pixels.
Uint8List? rgb565ToPng(Uint8List rgb565, int width, int height) {
  if (width <= 0 || height <= 0) return null;
  if (rgb565.length < width * height * 2) return null;
  final raw = Uint8List(height * (1 + width * 3));
  var src = 0;
  var dst = 0;
  for (var y = 0; y < height; y++) {
    raw[dst++] = 0; // filter: none
    for (var x = 0; x < width; x++) {
      final v = rgb565[src] | (rgb565[src + 1] << 8);
      src += 2;
      final r5 = (v >> 11) & 0x1F;
      final g6 = (v >> 5) & 0x3F;
      final b5 = v & 0x1F;
      raw[dst++] = (r5 << 3) | (r5 >> 2);
      raw[dst++] = (g6 << 2) | (g6 >> 4);
      raw[dst++] = (b5 << 3) | (b5 >> 2);
    }
  }
  final idat = ZLibEncoder().convert(raw);
  final out = BytesBuilder();
  out.add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 2) // colour type: truecolour RGB
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  _pngChunk(out, 'IHDR', ihdr.buffer.asUint8List());
  _pngChunk(out, 'IDAT', idat);
  _pngChunk(out, 'IEND', const []);
  return out.toBytes();
}

void _pngChunk(BytesBuilder out, String type, List<int> data) {
  final header = ByteData(4)..setUint32(0, data.length);
  out.add(header.buffer.asUint8List());
  final typeBytes = type.codeUnits;
  out.add(typeBytes);
  out.add(data);
  final crcData = Uint8List(typeBytes.length + data.length)
    ..setRange(0, typeBytes.length, typeBytes)
    ..setRange(typeBytes.length, typeBytes.length + data.length, data);
  final crc = ByteData(4)..setUint32(0, _crc32(crcData));
  out.add(crc.buffer.asUint8List());
}

final List<int> _crcTable = () {
  final table = List<int>.filled(256, 0);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    table[n] = c;
  }
  return table;
}();

int _crc32(Uint8List data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc = _crcTable[(crc ^ byte) & 0xFF] ^ (crc >> 8);
  }
  return crc ^ 0xFFFFFFFF;
}

/// Wraps mono PCM16 [pcm] at [rate] Hz in a 44-byte WAV header.
Uint8List wavBytesForPcm(Uint8List pcm, int rate) {
  final out = Uint8List(44 + pcm.length);
  final header = ByteData.sublistView(out, 0, 44);
  void tag(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      out[offset + i] = text.codeUnitAt(i);
    }
  }

  tag(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 1, Endian.little); // mono
  header.setUint32(24, rate, Endian.little);
  header.setUint32(28, rate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  out.setRange(44, out.length, pcm);
  return out;
}

/// Extracts the PCM16 payload and sample rate from WAV [bytes] (the
/// phone bridge's recordings: canonical 44-byte header, mono PCM16).
/// Returns null when [bytes] is not a usable WAV.
({Uint8List pcm, int rate})? pcmFromWav(Uint8List bytes) {
  if (bytes.length < 44) return null;
  if (bytes[0] != 0x52 || bytes[1] != 0x49 || bytes[2] != 0x46 || bytes[3] != 0x46) {
    return null; // no RIFF tag
  }
  final view = ByteData.sublistView(bytes);
  final rate = view.getUint32(24, Endian.little);
  // Walk chunks to the data chunk (canonical files have it at 36).
  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final tag = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final size = view.getUint32(offset + 4, Endian.little);
    if (tag == 'data') {
      final start = offset + 8;
      final end = start + size <= bytes.length ? start + size : bytes.length;
      if (end <= start || rate <= 0) return null;
      return (pcm: Uint8List.sublistView(bytes, start, end), rate: rate);
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}
