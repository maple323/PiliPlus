import 'dart:io';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/reply.dart';
import 'package:PiliPlus/utils/comment_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;
  late Interceptor fixture;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-reply-export-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
    await GStorage.localCache.put(
      LocalCacheKey.timeStamp,
      DateTime.now().millisecondsSinceEpoch,
    );
    await GStorage.localCache.put(
      LocalCacheKey.mixinKey,
      '0123456789abcdef0123456789abcdef',
    );
    Request();
  });

  tearDown(() => Request.dio.interceptors.remove(fixture));

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  void inject(Response<dynamic> Function(RequestOptions) reply) {
    fixture = InterceptorsWrapper(
      onRequest: (request, handler) => handler.resolve(reply(request)),
    );
    Request.dio.interceptors.insert(0, fixture);
  }

  test('翻页、置顶去重及楼中楼顺序', () async {
    final paths = <String>[];
    inject((request) {
      paths.add(request.path);
      if (request.path == Api.replyReplyList) {
        expect(request.queryParameters['root'], 2);
        return _ok(request, {
          'page': {'count': 1},
          'replies': [_item(3, '楼中楼')],
        });
      }
      expect(request.path, Api.replyMain);
      final first = request.queryParameters['next'] == 0;
      return _ok(request, {
        'cursor': {'is_end': !first, 'next': 1},
        if (first) 'top_replies': [_item(1, '置顶')],
        'replies': [
          _item(1, '重复置顶'),
          if (first) _item(2, '主评论', children: 1),
          if (!first) _item(4, '第二页'),
        ],
      });
    });
    final state = CommentCrawlState(mode: ReplyFetchMode.legacy);
    await ReplyHttp.crawlComments(oid: 100, state: state);
    expect(paths, [Api.replyMain, Api.replyReplyList, Api.replyMain]);
    expect(state.comments.map((e) => e.message), ['置顶', '主评论', '楼中楼', '第二页']);
    expect(state.comments[2].isSub, isTrue);
    expect(state.completed, isTrue);
  });

  test('HTTP 429 时停止，不改用旧接口', () async {
    final paths = <String>[];
    inject((request) {
      paths.add(request.path);
      return Response(
        requestOptions: request,
        statusCode: 429,
        data: {'message': 'rate limited'},
      );
    });
    final state = CommentCrawlState();
    await expectLater(
      ReplyHttp.crawlComments(oid: 100, state: state),
      throwsA(
        isA<CommentCrawlException>().having(
          (e) => e.isRiskControl,
          'isRiskControl',
          isTrue,
        ),
      ),
    );
    expect(paths, [Api.replyWbiMain]);
    expect(state.completed, isFalse);
  });

  test('楼中楼加载中取消，不提交半页记录或移动游标', () async {
    var cancel = false;
    inject((request) {
      if (request.path == Api.replyReplyList) {
        cancel = true;
        return _ok(request, {
          'page': {'count': 1},
          'replies': [_item(3, '未提交的楼中楼')],
        });
      }
      return _ok(request, {
        'cursor': {'is_end': false, 'next': 3},
        'replies': [_item(2, '未提交的主评论', children: 1)],
      });
    });
    final state = CommentCrawlState(mode: ReplyFetchMode.legacy, cursor: '2');
    await ReplyHttp.crawlComments(
      oid: 100,
      state: state,
      isCancelled: () => cancel,
    );
    expect(state.cursor, '2');
    expect(state.comments, isEmpty);
    expect(state.completed, isFalse);
  });

  test('服务端返回重复游标时退出', () async {
    var requests = 0;
    inject((request) {
      requests++;
      return _ok(request, {
        'cursor': {'is_end': false, 'next': 2},
        'replies': [_item(1, '不会反复写入')],
      });
    });
    final state = CommentCrawlState(mode: ReplyFetchMode.legacy, cursor: '2');
    await expectLater(
      ReplyHttp.crawlComments(oid: 100, state: state),
      throwsA(isA<CommentCrawlException>()),
    );
    expect(requests, 1);
    expect(state.comments, isEmpty);
  });
}

Map<String, dynamic> _item(int id, String text, {int children = 0}) => {
  'rpid': id,
  'rcount': children,
  'content': {'message': text},
};

Response<Map<String, dynamic>> _ok(
  RequestOptions request,
  Map<String, dynamic> data,
) => Response(
  requestOptions: request,
  statusCode: 200,
  data: {'code': 0, 'data': data},
);
