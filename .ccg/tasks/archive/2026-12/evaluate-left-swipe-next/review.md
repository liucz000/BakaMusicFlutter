# 左滑下一首价值评估

范围：产品评估；不修改应用行为。S / low。

价值清晰度：明确。用户诉求是减少方向判断和反向误切；方向是否更直觉需用户验证。
价值兑现时间：立即，但已有用户可能有重新适应成本。
价值感知：封面随手指向左移，下一首从右进入；歌曲标题与实际播放保持一致。
价值发现：请求者已发现现有方向不符合预期，不能推断全部用户；验证首次方向选择和误切后的反向纠正。

决策：建议现有切歌区域采用左滑下一首、右滑上一首。保留封面/歌词横向分页，不将整页左滑定义为切歌。不优先增加方向设置。

证据：lib/widgets/mini_player_bar.dart 当前负位移调用 onPrevious；test/mini_player_swipe_test.dart 明确覆盖现有方向。lib/player/now_playing_layout.dart 保留独立 PageView 分页。

验证：D:/flutter/bin/flutter.bat test test/mini_player_swipe_test.dart --reporter compact，20 项通过。这只验证现有行为，不验证提案收益；无实机或用户实验。
本地审查：没有应用代码改动；不需要更新公共文档或通用规范。未执行外部 Claude 审查，遵循机器级禁用要求。
