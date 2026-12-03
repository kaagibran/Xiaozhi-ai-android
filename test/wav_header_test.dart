import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaozhi/xiaozhi/opus_utils.dart';

void main() {
  group('WAV header (live PCM stream)', () {
    test('is 44 bytes with the right markers', () {
      final header = OpusCodec.wavHeader(sampleRate: 24000, channels: 1);
      expect(header.length, 44);
      expect(String.fromCharCodes(header.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(header.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(header.sublist(12, 16)), 'fmt ');
      expect(String.fromCharCodes(header.sublist(36, 40)), 'data');
    });

    test('declares unknown length for streaming', () {
      final header = OpusCodec.wavHeader(sampleRate: 24000, channels: 1);
      final view = ByteData.view(header.buffer);
      // RIFF chunk size and data chunk size: a large finite length
      // (0x40000000 data bytes, ~6 h of 24 kHz mono PCM16), not
      // 0xFFFFFFFF — ExoPlayer cannot stream an unknown-length WAV.
      expect(view.getUint32(4, Endian.little), 0x40000024);
      expect(view.getUint32(40, Endian.little), 0x40000000);
    });

    test('declares 24 kHz mono PCM16', () {
      final header = OpusCodec.wavHeader(sampleRate: 24000, channels: 1);
      final view = ByteData.view(header.buffer);
      expect(view.getUint16(20, Endian.little), 1); // PCM
      expect(view.getUint16(22, Endian.little), 1); // mono
      expect(view.getUint32(24, Endian.little), 24000);
      expect(view.getUint16(34, Endian.little), 16); // bits per sample
      expect(view.getUint32(28, Endian.little), 24000 * 2); // byte rate
      expect(view.getUint16(32, Endian.little), 2); // block align
    });
  });

  group('generated MAC address', () {
    test('is a unicast, locally-administered address', () {
      for (var i = 0; i < 20; i++) {
        final mac = OpusCodec.generateUnicastMacAddress();
        final parts = mac.split(':');
        expect(parts.length, 6);
        for (final part in parts) {
          expect(part.length, 2);
          expect(int.tryParse(part, radix: 16), isNotNull);
        }
        final firstOctet = int.parse(parts.first, radix: 16);
        expect(firstOctet & 0x01, 0); // unicast (multicast bit clear)
        expect(firstOctet & 0x02, 0x02); // locally administered
      }
    });
  });
}
