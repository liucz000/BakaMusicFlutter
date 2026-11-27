class MusicComment {
  MusicComment.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      author = json['nickName'] as String,
      avatar = json['avatar'] as String,
      content = json['comment'] as String,
      likes = json['like'] as int?,
      createdAt = json['createAt'] as int?,
      location = json['location'] as String,
      replies = (json['replies'] as List)
          .map(
            (v) => MusicComment.fromJson(Map<String, dynamic>.from(v as Map)),
          )
          .toList();

  final String id, author, avatar, content, location;
  final int? likes, createdAt;
  final List<MusicComment> replies;
}

class MusicCommentPage {
  const MusicCommentPage(this.items, this.nextCursor);
  final List<MusicComment> items;
  final String? nextCursor;
  bool get isEnd => nextCursor == null;
}
