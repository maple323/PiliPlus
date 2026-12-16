import 'dart:convert' show jsonEncode;

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/emote/data.dart';
import 'package:PiliPlus/models_new/emote/package.dart';
import 'package:PiliPlus/models_new/reply/data.dart';
import 'package:PiliPlus/models_new/reply/reply.dart';
import 'package:PiliPlus/models_new/reply2reply/data.dart';
import 'package:PiliPlus/models_new/reply_interaction/data.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/comment_utils.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

abstract final class ReplyHttp {
  static final Options options = Options(
    headers: {...Constants.baseHeaders, 'cookie': ''},
    extra: {'account': const NoAccount()},
  );

  static Future<LoadingState<ReplyData>> replyList({
    required bool isLogin,
    required int oid,
    required String nextOffset,
    required int type,
    required int page,
    int sort = 1,
  }) async {
    final res = !isLogin
        ? await Request().get(
            '${Api.replyList}/main',
            queryParameters: {
              'oid': oid,
              'type': type,
              'pagination_str':
                  '{"offset":"${nextOffset.replaceAll('"', '\\"')}"}',
              'mode': sort + 2, //2:按时间排序；3：按热度排序
            },
            options: !isLogin ? options : null,
          )
        : await Request().get(
            Api.replyList,
            queryParameters: {
              'oid': oid,
              'type': type,
              'sort': sort,
              'pn': page,
              'ps': 20,
            },
            options: !isLogin ? options : null,
          );
    if (res.data['code'] == 0) {
      return Success(ReplyData.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<ReplyReplyData>> replyReplyList({
    required bool isLogin,
    required int oid,
    required int root,
    required int pageNum,
    required int type,
    bool isCheck = false,
  }) async {
    final res = await Request().get(
      Api.replyReplyList,
      queryParameters: {
        'oid': oid,
        'root': root,
        'pn': pageNum,
        'type': type,
        'sort': 1,
        if (isLogin) 'csrf': Accounts.main.csrf,
      },
      options: !isLogin ? options : null,
    );
    if (res.data['code'] == 0) {
      ReplyReplyData replyData = ReplyReplyData.fromJson(res.data['data']);
      return Success(replyData);
    } else {
      return Error(
        isCheck
            ? '${res.data['code']}${res.data['message']}'
            : res.data['message'],
      );
    }
  }

  static Future<LoadingState<void>> hateReply({
    required int type,
    required int action,
    required int oid,
    required int rpid,
  }) async {
    final res = await Request().post(
      Api.hateReply,
      data: {
        'type': type,
        'oid': oid,
        'rpid': rpid,
        'action': action,
        'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  // 评论点赞
  static Future<LoadingState<void>> likeReply({
    required int type,
    required int oid,
    required int rpid,
    required int action,
  }) async {
    final res = await Request().post(
      Api.likeReply,
      data: {
        'type': type,
        'oid': oid,
        'rpid': rpid,
        'action': action,
        'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<List<Package>?>> getEmoteList({
    String? business,
  }) async {
    final res = await Request().get(
      Api.myEmote,
      queryParameters: {
        'business': business ?? 'reply',
        'web_location': '333.1245',
      },
    );
    if (res.data['code'] == 0) {
      return Success(EmoteModelData.fromJson(res.data['data']).packages);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<void>> replyTop({
    required Object oid,
    required Object type,
    required Object rpid,
    required bool isUpTop,
  }) async {
    final res = await Request().post(
      Api.replyTop,
      data: {
        'oid': oid,
        'type': type,
        'rpid': rpid,
        'action': isUpTop ? 0 : 1,
        'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<void>> report({
    required Object rpid,
    required Object oid,
    required int reasonType,
    bool banUid = true,
    String? reasonDesc,
  }) async {
    final res = await Request().post(
      Api.replyReport,
      data: {
        'add_blacklist': banUid,
        'csrf': Accounts.main.csrf,
        'gaia_source': 'main_h5',
        'oid': oid,
        'platform': 'android',
        'reason': reasonType,
        'rpid': rpid,
        'scene': 'main',
        'type': 1,
        'content': ?reasonDesc,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );

    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<ReplyInteractData>> replyInteraction({
    required Object oid,
    required Object type,
  }) async {
    final res = await Request().get(
      Api.replyInteraction,
      queryParameters: {
        'oid': oid,
        'type': type,
        'web_location': 333.1369,
      },
    );
    if (res.data['code'] == 0) {
      try {
        return Success(ReplyInteractData.fromJson(res.data['data']));
      } catch (e) {
        return Error(e.toString());
      }
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<void>> replySubjectModify({
    required int oid,
    required int type,
    required int action,
  }) async {
    final res = await Request().post(
      Api.replySubjectModify,
      data: {
        'oid': oid,
        'type': type,
        'action': action,
        'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      if (res.data['data']?['action_toast'] case final String toast) {
        SmartDialog.showToast(toast);
      }
      return const Success(null);
    } else {
      SmartDialog.showToast(res.data['message'].toString());
      return const Error(null);
    }
  }

  /// 平台拒绝或限流时停止导出，不切换请求方式继续。
  static const Set<int> _riskCodes = {-352, -412, -429};
  static const Set<int> _deniedStatuses = {401, 403, 412, 429};
  static const Duration _crawlInterval = Duration(milliseconds: 500);
  static const int _subConcurrency = 6;

  /// 导出用户当前选择的视频下、公开接口允许读取的评论及楼中楼。
  ///
  /// 仅在整页完成后提交记录与下一页游标。不完整的当前页会在恢复时重取，
  /// 已保存的完整页不会重复写入。
  static Future<void> crawlComments({
    required int oid,
    required CommentCrawlState state,
    int type = 1,
    bool Function()? isCancelled,
    Future<void> Function(CommentCrawlState state)? onCheckpoint,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    final cursors = {state.cursor};
    final seenIds = state.comments.map((record) => record.id).nonNulls.toSet();
    var pageNo = 0;
    while (!cancelled()) {
      final page = await _fetchReplyMain(oid: oid, type: type, state: state);
      if (cancelled()) return;
      if (!page.isEnd &&
          (page.next.isEmpty || page.next == '0' || !cursors.add(page.next))) {
        throw const CommentCrawlException('评论分页没有取得有效的下一页');
      }

      final pending = <({int root, int slot})>[];
      final pageRecords = <CommentRecord>[];
      final pageIds = <int>{};
      void add(CommentRecord? record) {
        if (record == null) return;
        final id = record.id;
        if (id == null || (!seenIds.contains(id) && pageIds.add(id))) {
          pageRecords.add(record);
        }
      }

      final seenRoots = <int>{};
      for (final item in page.replies) {
        final rpid = item.rpid;
        if (rpid != null && (seenIds.contains(rpid) || !seenRoots.add(rpid))) {
          continue;
        }
        add(item.toCommentRecord());
        if ((item.rcount ?? 0) > 0 && rpid != null) {
          pending.add((root: rpid, slot: pageRecords.length));
        }
      }

      if (pending.isNotEmpty) {
        final fetched = List<List<CommentRecord>?>.filled(pending.length, null);
        var next = 0;
        Object? failure;
        final workers = List.generate(_subConcurrency, (_) async {
          while (!cancelled() && failure == null && next < pending.length) {
            final i = next++;
            try {
              fetched[i] = await _fetchSubReplies(
                oid: oid,
                root: pending[i].root,
                type: type,
                cancelled: () => cancelled() || failure != null,
              );
            } catch (e) {
              failure ??= e;
            }
          }
        });
        await Future.wait(workers);
        if (cancelled()) return;
        if (failure case final error?) throw error;
        for (var i = pending.length - 1; i >= 0; i--) {
          final records = fetched[i];
          if (records == null) continue;
          pageRecords.insertAll(
            pending[i].slot,
            records.where((record) {
              final id = record.id;
              return id == null || (!seenIds.contains(id) && pageIds.add(id));
            }),
          );
        }
      }

      state.comments.addAll(pageRecords);
      seenIds.addAll(pageIds);
      if (page.isEnd) {
        state.completed = true;
        return;
      }
      state.cursor = page.next;
      if (++pageNo % 5 == 0) await onCheckpoint?.call(state);
      await Future<void>.delayed(_crawlInterval);
    }
  }

  static Future<({List<ReplyItemModel> replies, bool isEnd, String next})>
  _fetchReplyMain({
    required int oid,
    required int type,
    required CommentCrawlState state,
  }) async {
    if (state.mode != ReplyFetchMode.legacy) {
      final res = await Request().get(
        Api.replyWbiMain,
        queryParameters: await WbiSign.makSign({
          'oid': oid,
          'type': type,
          'mode': 3,
          'plat': 1,
          'web_location': 1315875,
          'pagination_str': jsonEncode({'offset': state.cursor}),
        }),
        options: options,
      );
      if (res.statusCode == 200 && res.data is Map && res.data['code'] == 0) {
        final data = ReplyData.fromJson(res.data['data']);
        state.mode = ReplyFetchMode.wbi;
        return _commentPage(data, wbi: true, firstPage: state.cursor.isEmpty);
      }
      // 仅在首次请求明确表示接口不存在时尝试旧版；不是拒绝/限流绕过。
      if (state.mode != ReplyFetchMode.auto || !_isNotFound(res)) {
        throw _replyExportError(res);
      }
      state.mode = ReplyFetchMode.legacy;
    }
    final res = await Request().get(
      Api.replyMain,
      queryParameters: {
        'oid': oid,
        'type': type,
        'mode': 3,
        'ps': 20,
        'next': int.tryParse(state.cursor) ?? 0,
      },
      options: options,
    );
    if (res.statusCode != 200 || res.data is! Map || res.data['code'] != 0) {
      throw _replyExportError(res);
    }
    final data = ReplyData.fromJson(res.data['data']);
    return _commentPage(data, wbi: false, firstPage: state.cursor.isEmpty);
  }

  static ({List<ReplyItemModel> replies, bool isEnd, String next}) _commentPage(
    ReplyData data, {
    required bool wbi,
    required bool firstPage,
  }) => (
    replies: [if (firstPage) ...?data.topReplies, ...?data.replies],
    isEnd: data.cursor?.isEnd == true || (data.replies?.isEmpty ?? true),
    next: wbi
        ? data.cursor?.paginationReply?.nextOffset ?? ''
        : data.cursor?.next?.toString() ?? '',
  );

  static Future<List<CommentRecord>> _fetchSubReplies({
    required int oid,
    required int root,
    required int type,
    required bool Function() cancelled,
  }) async {
    const pageSize = 20;
    final list = <CommentRecord>[];
    for (var page = 1; !cancelled(); page++) {
      final res = await Request().get(
        Api.replyReplyList,
        queryParameters: {
          'oid': oid,
          'type': type,
          'root': root,
          'ps': pageSize,
          'pn': page,
        },
        options: options,
      );
      // 评论可能在导出期间被删除。
      if (_isNotFound(res)) break;
      if (res.statusCode != 200 || res.data is! Map || res.data['code'] != 0) {
        throw _replyExportError(res);
      }
      final data = ReplyReplyData.fromJson(res.data['data']);
      final replies = data.replies;
      if (replies == null || replies.isEmpty) break;
      for (final item in replies) {
        final record = item.toCommentRecord(isSub: true);
        if (record != null) list.add(record);
      }
      final count = data.page?.count;
      if (count == null || page * pageSize >= count) break;
      await Future<void>.delayed(_crawlInterval);
    }
    return list;
  }

  static bool _isNotFound(Response res) =>
      res.statusCode == 404 ||
      (res.statusCode == 200 && res.data is Map && res.data['code'] == -404);

  static CommentCrawlException _replyExportError(Response res) {
    final data = res.data;
    final code = data is Map ? data['code'] : null;
    final message = data is Map ? data['message'] : null;
    return CommentCrawlException(
      '${message ?? '请求失败'} (${code ?? res.statusCode})',
      isRiskControl:
          _deniedStatuses.contains(res.statusCode) || _riskCodes.contains(code),
    );
  }
}
