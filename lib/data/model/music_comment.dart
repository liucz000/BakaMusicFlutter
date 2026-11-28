enum MusicCommentSort { hot, latest }

class MusicComment {
  MusicComment.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      author = json['nickName'] as String,
      avatar = json['avatar'] as String,
      content = json['comment'] as String,
      likes = json['like'] as int?,
      createdAt = json['createAt'] as int?,
      location = json['location'] as String,
      replyCount = json['replyCount'] as int?,
      replyContext = json['replyContext'] == null
          ? null
          : Map<String, dynamic>.from(json['replyContext'] as Map),
      quote = json['quote'] == null
          ? null
          : MusicComment.fromJson(
              Map<String, dynamic>.from(json['quote'] as Map),
            ),
      replies = (json['replies'] as List)
          .map(
            (v) => MusicComment.fromJson(Map<String, dynamic>.from(v as Map)),
          )
          .toList();

  final String id, author, avatar, content, location;
  final int? likes, createdAt;
  final int? replyCount;
  final Map<String, dynamic>? replyContext;
  final MusicComment? quote;
  final List<MusicComment> replies;
}

class MusicCommentPage {
  const MusicCommentPage(this.items, this.nextCursor);
  final List<MusicComment> items;
  final String? nextCursor;
  bool get isEnd => nextCursor == null;
}
