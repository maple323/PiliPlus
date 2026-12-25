import 'package:PiliPlus/utils/comment_utils.dart';
import 'package:PiliPlus/utils/subtitle_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('subtitle export format menu lists TXT first', () {
    expect(
      SubtitleFormat.values.map((format) => format.label),
      ['TXT', 'WEBVTT', 'SRT', 'JSON'],
    );
  });

  test('TXT 字幕保留时分秒并折叠多行文本', () {
    final result = SubtitleUtils.json2Txt([
      {'from': 0.999, 'content': ' 首行\r\n 次行 '},
      {'from': 3_661.75, 'content': '末行'},
      {'from': 2, 'content': '   '},
      {'from': null, 'content': '无时间的条目'},
      {'from': double.infinity, 'content': '时间无效的条目'},
    ]);
    expect(result, '[00:00:00] 首行 次行\n[01:01:01] 末行\n');
  });

  test('导出 TXT 保留评论文本，CSV 转义引号和公式前缀', () {
    const records = [
      CommentRecord(
        id: 123,
        message: '=2+2',
        uname: '示例, "作者"',
        like: 1,
        ctime: 0,
        isSub: true,
      ),
    ];
    expect(CommentUtils.toTxt(records), '=2+2');
    expect(
      CommentUtils.toCsv(records),
      '\uFEFF用户名,点赞,时间,类型,内容\n"示例, ""作者""",1,"",楼中楼,"\'=2+2"\n',
    );
  });

  test('旧断点无完成标记仍能读取，新断点保留完成和评论编号', () {
    final old = CommentCrawlState.fromJson({
      'comments': [
        {'message': '旧记录'},
      ],
    });
    expect(old.completed, isFalse);
    expect(old.comments.single.id, isNull);
    final migrated = CommentCrawlState.fromJson(
      CommentCrawlState(
        completed: true,
        comments: const [
          CommentRecord(
            id: 42,
            message: 'x',
            uname: 'u',
            like: 1,
            ctime: 0,
            isSub: false,
          ),
        ],
      ).toJson(),
    );
    expect(migrated.completed, isTrue);
    expect(migrated.comments.single.id, 42);
  });
}
