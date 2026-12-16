import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/http/reply.dart';
import 'package:PiliPlus/utils/comment_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 一次后台评论抓取任务。
///
/// 抓取过程与导出弹窗的生命周期完全解耦：关掉弹窗、点空白处、
/// 返回上一页，任务都继续在后台跑。重新打开同一视频的导出弹窗会
/// 挂回同一个任务，接着显示进度和结果。
///
/// 状态变化通过 [ChangeNotifier] 广播，弹窗只是它的一个视图；
/// 抓取本身不持有任何 [BuildContext]。
class CommentCrawlTask extends ChangeNotifier {
  CommentCrawlTask({
    required this.oid,
    required this.type,
    required this.fileName,
  }) : state = CommentCrawlState() {
    _restore();
  }

  /// 评论对象 id，视频为 aid，课程为 epId
  final int oid;

  /// 评论类型，见 VideoType.replyType
  final int type;

  /// 不含扩展名的文件名，保存时使用
  final String fileName;

  /// 抓取进度与已抓内容，可序列化落盘做断点
  final CommentCrawlState state;

  final Stopwatch _watch = Stopwatch();
  Timer? _ticker;

  bool _running = false;
  bool _stopRequested = false;
  bool _checkpointSaved = false;
  CommentCrawlException? _risk;
  Object? _error;

  String get resumeKey => '${LocalCacheKey.commentExportPrefix}${type}_$oid';

  bool get running => _running;
  bool get completed => state.completed;
  bool get stopped => _stopRequested && !_running && !state.completed;
  bool get hasResult => state.comments.isNotEmpty;

  int get count => state.comments.length;
  Duration get elapsed => _watch.elapsed;
  CommentCrawlException? get risk => _risk;
  Object? get error => _error;

  /// 弹窗标题下方的一行状态文案
  String get statusText {
    if (_running) return '正在抓取...已获取 $count 条';
    if (_risk case final e?) {
      return '平台限制了请求：${e.message}\n'
          '已获取 $count 条，$_checkpointStatus';
    }
    if (_error case final e?) {
      return '获取评论失败：$e\n$_checkpointStatus';
    }
    if (state.completed) {
      return '抓取完成：共 $count 条评论，耗时 ${elapsed.inSeconds} 秒，可复制或保存';
    }
    if (_stopRequested && count > 0) {
      return '已暂停：已抓 $count 条，可复制或保存，也可继续抓取';
    }
    if (count > 0) {
      return '检测到上次未完成的抓取，已恢复 $count 条，可继续';
    }
    return '将抓取全部评论（含楼中楼），预计需要一会儿';
  }

  String get _checkpointStatus =>
      _checkpointSaved ? '已保存断点，可稍后手动继续' : '断点未能保存到本机，当前结果仍可导出';

  void _restore() {
    final saved =
        GStorage.localCache.get(resumeKey) ??
        // 旧版只按 oid 写入。仅对默认视频评论恢复旧断点。
        (type == 1
            ? GStorage.localCache.get(
                '${LocalCacheKey.commentExportPrefix}$oid',
              )
            : null);
    if (saved is! String) return;
    try {
      final restored = CommentCrawlState.fromJson(
        jsonDecode(saved) as Map<String, dynamic>,
      );
      state
        ..cursor = restored.cursor
        ..mode = restored.mode
        ..completed = restored.completed
        ..comments.addAll(restored.comments);
      _checkpointSaved = true;
    } catch (_) {
      // 断点损坏就当作没有，重新从头抓
    }
  }

  Future<void> _checkpoint() async {
    try {
      await GStorage.localCache.put(resumeKey, jsonEncode(state.toJson()));
      _checkpointSaved = true;
    } catch (e) {
      _checkpointSaved = false;
      if (kDebugMode) debugPrint('comment export checkpoint: $e');
    }
  }

  /// 开始（或继续）用户手动触发的任务。
  Future<void> start() async {
    if (_running || state.completed) return;
    _running = true;
    _stopRequested = false;
    _risk = null;
    _error = null;
    _watch
      ..reset()
      ..start();
    // 低频广播，且任务不依赖弹窗是否打开。
    _ticker = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => notifyListeners(),
    );
    notifyListeners();

    try {
      await ReplyHttp.crawlComments(
        oid: oid,
        type: type,
        state: state,
        isCancelled: () => _stopRequested,
        onCheckpoint: (_) => _checkpoint(),
      );
    } on CommentCrawlException catch (e) {
      if (e.isRiskControl) {
        _risk = e;
      } else {
        _error = e;
      }
    } catch (e) {
      _error = e;
    } finally {
      await _checkpoint();
      _ticker?.cancel();
      _ticker = null;
      _watch.stop();
      _running = false;
      notifyListeners();
      // 弹窗可能已经关了，完成情况用 toast 告知
      if (state.completed) {
        SmartDialog.showToast('评论抓取完成：共 $count 条');
      } else if (_risk != null) {
        SmartDialog.showToast('平台限制了评论请求，$_checkpointStatus');
      }
    }
  }

  /// 请求停止，正在跑的循环会在下个检查点退出
  void stop() {
    if (!_running) return;
    _stopRequested = true;
    notifyListeners();
  }

  /// 清空已有结果，回到从头抓的状态。
  ///
  /// 抓完之后结果会一直保留，用户想重新抓一遍时才需要调这个。
  Future<void> reset() async {
    if (_running) return;
    state
      ..cursor = ''
      ..mode = ReplyFetchMode.auto
      ..completed = false
      ..comments.clear();
    _stopRequested = false;
    _risk = null;
    _error = null;
    _watch.reset();
    _checkpointSaved = false;
    // 清空旧版的断点，避免下一次打开重新导入。
    try {
      if (type == 1) {
        await GStorage.localCache.delete(
          '${LocalCacheKey.commentExportPrefix}$oid',
        );
      }
      await GStorage.localCache.delete(resumeKey);
    } catch (e) {
      _error = e;
    }
    notifyListeners();
  }

  /// 抓取是否已彻底结束（正常跑完，且当前没在跑）
  bool get finished => state.completed && !_running;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

/// 按评论类型及对象复用后台任务，多个视图共享同一进度。
abstract final class CommentCrawlManager {
  static final Map<(int, int), CommentCrawlTask> _tasks = {};

  static CommentCrawlTask taskFor({
    required int oid,
    required int type,
    required String fileName,
  }) => _tasks.putIfAbsent((
    type,
    oid,
  ), () => CommentCrawlTask(oid: oid, type: type, fileName: fileName));
}
