import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 重连退避：第 [attempt] 次（从 1 开始）重连前的等待时长，1s 起步翻倍、封顶 30s
@visibleForTesting
Duration reconnectDelay(int attempt) {
  const baseMs = 1000;
  const maxMs = 30000;
  if (attempt <= 1) return const Duration(milliseconds: baseMs);
  final ms = baseMs << (attempt - 1 > 5 ? 5 : attempt - 1);
  return Duration(milliseconds: ms > maxMs ? maxMs : ms);
}

class PackageHeader {
  final int protocolVer;
  final int operationCode;
  final int seq;

  @override
  String toString() {
    return 'PackageHeader{protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }

  const PackageHeader({
    required this.protocolVer,
    required this.operationCode,
    required this.seq,
  });

  Uint8List toBytes(int contentSize) {
    final bytes = ByteData(0x10)
      ..setInt32(0, 0x10 + contentSize, Endian.big)
      ..setInt16(4, 0x10, Endian.big)
      ..setInt16(6, protocolVer, Endian.big)
      ..setInt32(8, operationCode, Endian.big)
      ..setInt32(12, seq, Endian.big);
    return bytes.buffer.asUint8List();
  }
}

class PackageHeaderRes extends PackageHeader {
  PackageHeaderRes({
    required this.totalSize,
    required this.headerSize,
    required super.protocolVer,
    required super.operationCode,
    required super.seq,
  });
  final int totalSize;
  final int headerSize;

  /// 固定头长度：totalSize(4) + headerSize(2) + protocolVer(2)
  /// + operationCode(4) + seq(4)，读取 seq 至少需要 16 字节。
  static const int fixedHeaderSize = 0x10;

  static PackageHeaderRes? fromBytesData(Uint8List data) {
    if (data.length < fixedHeaderSize) {
      logger.w('数据不足以解析PackageHeader');
      return null;
    }
    final byteData = ByteData.sublistView(data);

    final totalSize = byteData.getUint32(0, Endian.big);
    final headerSize = byteData.getUint16(4, Endian.big);
    final protocolVer = byteData.getUint16(6, Endian.big);
    final operationCode = byteData.getUint32(8, Endian.big);
    final seq = byteData.getUint32(12, Endian.big);

    if (headerSize < fixedHeaderSize || headerSize > data.length) {
      logger.w('PackageHeader 头长非法: headerSize=$headerSize len=${data.length}');
      return null;
    }
    if (totalSize < headerSize) {
      logger.w(
        'PackageHeader 总长非法: totalSize=$totalSize headerSize=$headerSize',
      );
      return null;
    }

    return PackageHeaderRes(
      totalSize: totalSize,
      headerSize: headerSize,
      protocolVer: protocolVer,
      operationCode: operationCode,
      seq: seq,
    );
  }

  @override
  String toString() {
    return 'PackageHeaderRes{totalSize: $totalSize, headerSize: $headerSize, protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }
}

abstract class Message {
  String toJsonStr();
}

class AuthMessage implements Message {
  int roomid;
  int uid;
  int protover;
  String platform;
  int type;
  String key;

  AuthMessage({
    required this.roomid,
    required this.uid,
    required this.protover,
    required this.platform,
    required this.type,
    required this.key,
  });

  @override
  String toJsonStr() {
    final message = {
      'roomid': roomid,
      'uid': uid,
      'protover': protover,
      'platform': platform,
      'type': type,
      'key': key,
    };
    return jsonEncode(message);
  }
}

abstract class AbstractPackage<T> {
  PackageHeader header;
  T body;
  Uint8List marshal();
  AbstractPackage({required this.header, required this.body});
}

//认证包
class AuthPackage extends AbstractPackage<Message> {
  AuthPackage({required super.header, required super.body});

  @override
  Uint8List marshal() {
    final json = utf8.encode(body.toJsonStr());
    final buffer = BytesBuilder()
      ..add(header.toBytes(json.length))
      ..add(json);
    return buffer.toBytes();
  }
}

//心跳包
class HeartbeatPackage extends AbstractPackage<dynamic> {
  HeartbeatPackage({required super.header, super.body});

  @override
  Uint8List marshal() {
    return header.toBytes(0);
  }
}

class LiveMessageStream {
  String streamToken;
  int roomId, uid;
  List<String> servers;
  final List<void Function(dynamic obj)> _eventListeners = [];
  LiveMessageStream({
    required this.streamToken,
    required this.roomId,
    required this.uid,
    required this.servers,
    this.heartbeatTimeout = _defaultHeartbeatTimeout,
    this.handshakeTimeout = _defaultHandshakeTimeout,
    this.maxReconnectAttempts = _defaultMaxReconnectAttempts,
    this.toast = SmartDialog.showToast,
  });

  static final _zlib = ZLibDecoder();

  bool _active = true;
  WebSocketChannel? _channel;
  StreamSubscription? _socketSubscription;
  Timer? _timer;
  Timer? _reconnectTimer;
  Timer? _watchdogTimer;
  DateTime _lastMessageAt = DateTime.now();
  int _reconnectAttempt = 0;
  static const String logTag = "LiveStreamService";

  /// 心跳间隔（服务端 op=8 认证回包后启动）
  static const Duration _heartbeatInterval = Duration(seconds: 30);

  /// 超过该时长没收到任何帧即判定为半开连接，主动重连（测试可注入短超时）
  static const Duration _defaultHeartbeatTimeout = Duration(seconds: 75);
  static const Duration _watchdogInterval = Duration(seconds: 15);

  /// 单个 host 从发起连接到 WS 升级完成的上限。
  static const Duration _defaultHandshakeTimeout = Duration(seconds: 8);

  /// 单次断开后的最大连续重连次数
  static const int _defaultMaxReconnectAttempts = 5;

  /// op=8 认证回包里表示 token 失效的 code（-101/-111/-400）
  static const Set<int> tokenInvalidCodes = {-101, -111, -400};

  final Duration heartbeatTimeout;
  final Duration handshakeTimeout;
  final int maxReconnectAttempts;
  final void Function(String message) toast;

  /// 认证失败（token 失效）回调：通知页面作废缓存的弹幕凭证并重取
  void Function(int code)? onAuthFailed;

  /// 重连次数耗尽时的回调：通知页面清理失效流引用以便后续可重新建连
  void Function()? onReconnectExhausted;

  @visibleForTesting
  String? get lastDisconnectReason => _lastDisconnectReason;
  String? _lastDisconnectReason;

  @visibleForTesting
  int get reconnectAttempt => _reconnectAttempt;

  Future<void> init() => _connect();

  AuthPackage _authPackage() => AuthPackage(
    header: const PackageHeader(protocolVer: 1, operationCode: 7, seq: 1),
    body: AuthMessage(
      roomid: roomId,
      uid: uid,
      protover: 3,
      platform: 'web',
      type: 2,
      key: streamToken,
    ),
  );

  Future<WebSocketChannel> _getSocket() async {
    final failures = <String>[];
    for (final server in servers) {
      WebSocketChannel? channel;
      try {
        channel = WebSocketChannel.connect(Uri.parse(server));
        await channel.ready.timeout(handshakeTimeout);
        return channel;
      } catch (e) {
        failures.add('$server -> $e');
        logger.w("$logTag 握手失败 host=$server timeout=$handshakeTimeout: $e");
        try {
          channel?.sink.close();
        } catch (_) {}
      }
    }
    throw Exception(
      failures.isEmpty
          ? 'all servers connect failed: no server'
          : 'all servers connect failed: ${failures.join(', ')}',
    );
  }

  Future<void> _connect() async {
    if (!_active) return;

    final WebSocketChannel channel;
    try {
      channel = await _getSocket();
    } catch (e) {
      _onDisconnected("连接失败: $e");
      return;
    }

    if (!_active) {
      if (kDebugMode) logger.i("$logTag init inactive $hashCode");
      channel.sink.close();
      return;
    }

    _channel = channel;
    _lastMessageAt = DateTime.now();
    _socketSubscription = channel.stream.listen(
      onData,
      onDone: () => _onDisconnected('连接已关闭'),
      onError: (Object _) => _onDisconnected('连接出错'),
      cancelOnError: true,
    );
    try {
      channel.sink.add(_authPackage().marshal());
    } catch (e) {
      _onDisconnected("认证包发送失败: $e");
      return;
    }
    _watchdogTimer ??= Timer.periodic(_watchdogInterval, _checkAlive);
  }

  void _checkAlive(Timer timer) {
    if (!_active) {
      timer.cancel();
      _watchdogTimer = null;
      return;
    }
    if (DateTime.now().difference(_lastMessageAt) > heartbeatTimeout) {
      _onDisconnected('心跳超时');
    }
  }

  void _onDisconnected(String reason) {
    _lastDisconnectReason = reason;
    if (!_active) {
      _teardown();
      return;
    }
    if (kDebugMode) logger.i("$logTag 断开 $hashCode: $reason");
    _teardown();
    _scheduleReconnect(reason);
  }

  void _scheduleReconnect(String reason) {
    if (!_active) return;
    _reconnectTimer?.cancel();
    _reconnectAttempt++;
    if (_reconnectAttempt > maxReconnectAttempts) {
      _active = false;
      if (kDebugMode) logger.w("$logTag 重连达上限 $hashCode: $reason");
      toast("弹幕连接已断开，重连失败");
      onReconnectExhausted?.call();
      return;
    }
    final delay = reconnectDelay(_reconnectAttempt);
    if (kDebugMode) {
      logger.i(
        "$logTag ${delay.inMilliseconds}ms 后第 $_reconnectAttempt 次重连 $hashCode: $reason",
      );
    }
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      _connect();
    });
  }

  void _teardown() {
    _timer?.cancel();
    _timer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _socketSubscription?.cancel();
    _socketSubscription = null;
    _channel?.sink.close();
    _channel = null;
  }

  @pragma('vm:notify-debugger-on-exception')
  void _processingData(Uint8List data) {
    try {
      final subHeader = PackageHeaderRes.fromBytesData(data);
      if (subHeader != null) {
        if (_eventListeners.isNotEmpty) {
          final msgBody = jsonDecode(
            utf8.decode(
              Uint8List.sublistView(
                data,
                subHeader.headerSize,
                subHeader.totalSize,
              ),
            ),
          );
          for (final f in _eventListeners) {
            f(msgBody);
          }
        }
        if (subHeader.totalSize < data.length) {
          _processingData(Uint8List.sublistView(data, subHeader.totalSize));
        }
      }
    } catch (_) {}
  }

  Future<void> _heartBeat() async {
    if (!_active) {
      if (kDebugMode) logger.i("$logTag init heartBeat inactive $hashCode");
      _teardown();
      return;
    }
    if (kDebugMode) logger.i("$logTag 直播间信息流认证成功 $hashCode");
    _reconnectAttempt = 0;
    int heartBeatCount = 1;
    _timer ??= Timer.periodic(_heartbeatInterval, (timer) {
      if (!_active) {
        if (kDebugMode) logger.i("$logTag heartBeat inactive $hashCode");
        timer.cancel();
        _teardown();
        return;
      }
      if (kDebugMode) logger.i("$logTag heartBeat $hashCode");
      final package = HeartbeatPackage(
        header: PackageHeader(
          protocolVer: 1,
          operationCode: 2,
          seq: heartBeatCount,
        ),
      );
      try {
        _channel?.sink.add(package.marshal());
      } catch (_) {
        timer.cancel();
        _timer = null;
        _onDisconnected('心跳发送失败');
      }
      heartBeatCount++;
    });
  }

  void addEventListener(void Function(dynamic) func) {
    _eventListeners.add(func);
  }

  @pragma('vm:notify-debugger-on-exception')
  void onData(dynamic data) {
    _lastMessageAt = DateTime.now();
    final header = PackageHeaderRes.fromBytesData(data as Uint8List);
    if (header != null) {
      //心跳包回复不用处理
      if (header.operationCode == 3) return;
      if (header.operationCode == 8) {
        final code = _authCode(data, header);
        if (code != null && code != 0) {
          if (tokenInvalidCodes.contains(code)) {
            _onAuthFailure(code);
          } else {
            _onDisconnected('认证回包 code=$code');
          }
          return;
        }
        _heartBeat();
      }
      final List<int> decompressedData;
      try {
        switch (header.protocolVer) {
          case 0:
          case 1:
            _processingData(data);
            return;
          case 2:
            decompressedData = _zlib.convert(Uint8List.sublistView(data, 0x10));
            break;
          case 3:
            decompressedData = Request.brotli.convert(
              Uint8List.sublistView(data, 0x10),
            );
          //debugPrint('Body: ${utf8.decode()}');
          default:
            return;
        }
        _processingData(
          decompressedData is Uint8List
              ? decompressedData
              : Uint8List.fromList(decompressedData),
        );
      } catch (_) {}
    }
  }

  int? _authCode(Uint8List data, PackageHeaderRes header) {
    try {
      final body = jsonDecode(
        utf8.decode(
          Uint8List.sublistView(data, header.headerSize, header.totalSize),
        ),
      );
      if (body is Map) {
        if (body['code'] case final int code) return code;
      }
    } catch (_) {}
    return null;
  }

  void _onAuthFailure(int code) {
    _active = false;
    logger.w("$logTag 认证失败 $hashCode: code=$code");
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _teardown();
    toast('弹幕连接认证失败');
    onAuthFailed?.call(code);
  }

  void close() {
    _active = false;
    if (kDebugMode) logger.i("$logTag close $hashCode");
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _teardown();
    _eventListeners.clear();
  }
}
