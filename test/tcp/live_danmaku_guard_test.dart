import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/http/live.dart';
import 'package:PiliPlus/models_new/live/live_trace/data.dart';
import 'package:PiliPlus/tcp/live.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildFrame({
  required int protocolVer,
  required int operationCode,
  int seq = 1,
  List<int> body = const [],
  int? overrideTotalSize,
  int? overrideHeaderSize,
}) {
  final headerSize = overrideHeaderSize ?? PackageHeaderRes.fixedHeaderSize;
  final totalSize = overrideTotalSize ?? (headerSize + body.length);
  final buf = Uint8List(PackageHeaderRes.fixedHeaderSize + body.length);
  final bd = ByteData.sublistView(buf)
    ..setUint32(0, totalSize, Endian.big)
    ..setUint16(4, headerSize, Endian.big)
    ..setUint16(6, protocolVer, Endian.big)
    ..setUint32(8, operationCode, Endian.big)
    ..setUint32(12, seq, Endian.big);
  buf.setAll(PackageHeaderRes.fixedHeaderSize, body);
  return bd.buffer.asUint8List();
}

void main() {
  group('PackageHeaderRes.fromBytesData', () {
    test('rejects frames shorter than 16 bytes without throwing', () {
      for (int len = 0; len < PackageHeaderRes.fixedHeaderSize; len++) {
        expect(PackageHeaderRes.fromBytesData(Uint8List(len)), isNull);
      }
    });

    test('rejects invalid headerSize or totalSize', () {
      expect(
        PackageHeaderRes.fromBytesData(
          _buildFrame(
            protocolVer: 1,
            operationCode: 8,
            overrideHeaderSize: 12,
          ),
        ),
        isNull,
      );
      expect(
        PackageHeaderRes.fromBytesData(
          _buildFrame(
            protocolVer: 1,
            operationCode: 8,
            overrideHeaderSize: 32,
          ),
        ),
        isNull,
      );
      expect(
        PackageHeaderRes.fromBytesData(
          _buildFrame(
            protocolVer: 1,
            operationCode: 8,
            overrideTotalSize: 10,
          ),
        ),
        isNull,
      );
    });

    test('parses valid 16-byte header', () {
      final body = utf8.encode('{"code":0}');
      final header = PackageHeaderRes.fromBytesData(
        _buildFrame(protocolVer: 1, operationCode: 8, seq: 7, body: body),
      );
      expect(header, isNotNull);
      expect(header!.headerSize, 16);
      expect(header.totalSize, 16 + body.length);
      expect(header.protocolVer, 1);
      expect(header.operationCode, 8);
      expect(header.seq, 7);
    });
  });

  group('LiveMessageStream', () {
    test('reconnectDelay doubles from 1s and caps at 30s', () {
      expect(reconnectDelay(1), const Duration(seconds: 1));
      expect(reconnectDelay(2), const Duration(seconds: 2));
      expect(reconnectDelay(3), const Duration(seconds: 4));
      expect(reconnectDelay(5), const Duration(seconds: 16));
      expect(reconnectDelay(6), const Duration(seconds: 30));
      expect(reconnectDelay(10), const Duration(seconds: 30));
    });

    test('op=8 token invalid code triggers onAuthFailed without reconnect', () {
      final toasts = <String>[];
      int? authFailedCode;
      final stream = LiveMessageStream(
        streamToken: 'expired',
        roomId: 123,
        uid: 0,
        servers: const [],
        toast: toasts.add,
      )..onAuthFailed = (code) => authFailedCode = code;

      final frame = _buildFrame(
        protocolVer: 1,
        operationCode: 8,
        body: utf8.encode('{"code":-111}'),
      );
      stream.onData(frame);

      expect(authFailedCode, -111);
      expect(stream.reconnectAttempt, 0);
      expect(toasts, ['弹幕连接认证失败']);
    });
  });

  group('LiveHttp.liveTraceEParams', () {
    test('omits empty heart_beat key to keep WBI signature consistent', () {
      final params = LiveHttp.liveTraceEParams(
        traceReq: LiveTraceReq(
          parentAreaId: 1,
          areaId: 2,
          roomId: 3,
          liveBuvid: 'buvid',
          liveUuid: 'uuid',
          ruid: 100,
        ),
        csrf: 'test_csrf',
        ts: 1700000000000,
      );
      expect(params.containsKey('heart_beat'), isFalse);
      expect(params['csrf'], 'test_csrf');
      expect(params['ts'], 1700000000000);
    });
  });
}
