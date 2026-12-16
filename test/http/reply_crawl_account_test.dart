import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/reply.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 公共评论导出不应携带用户的帐号或设备回话信息。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-crawl-test-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    // AccountManager 的 static 初始化会读 Pref.blockServer，需要 setting box；
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  group('ReplyHttp.options', () {
    test('抓取用的 options 绑定 NoAccount 且不带 cookie', () {
      expect(ReplyHttp.options.extra!['account'], isA<NoAccount>());
      expect(ReplyHttp.options.extra!['account'], equals(const NoAccount()));
      expect(ReplyHttp.options.headers!['cookie'], '');
    });
  });

  group('AccountManager.onRequest', () {
    /// 捕获拦截器最终放行的 [RequestOptions]。
    Future<RequestOptions> run(Account account) {
      final interceptor = AccountManager();
      final options = RequestOptions(
        path: 'https://api.bilibili.com/x/v2/reply/wbi/main',
        extra: {'account': account},
      );
      final completer = Completer<RequestOptions>();
      interceptor.onRequest(options, _CaptureHandler(completer));
      return completer.future;
    }

    test('NoAccount 请求不附加 buvid3', () async {
      final opts = await run(const NoAccount());
      final cookie = opts.headers[HttpHeaders.cookieHeader] as String?;
      expect(cookie ?? '', isNot(contains('buvid3')));
    });
  });
}

class _CaptureHandler extends RequestInterceptorHandler {
  _CaptureHandler(this._completer);

  final Completer<RequestOptions> _completer;

  @override
  void next(RequestOptions requestOptions) =>
      _completer.complete(requestOptions);

  @override
  void resolve(
    Response response, [
    bool callFollowingResponseInterceptor = false,
  ]) => _completer.completeError(StateError('unexpected resolve'));

  @override
  void reject(
    DioException error, [
    bool callFollowingErrorInterceptor = false,
  ]) => _completer.completeError(error);
}
