import Imanage.Search

/-! 有界モデル検査の実行（約 1 分）: `lake env lean Imanage/SearchRun.lean` -/
namespace Imanage
-- 現行の undo / 修正版 undo それぞれで、反例の個数と最初の 1 件を表示
#eval let cs := findCounterexamples undo 3; (cs.length, cs.head?)
#eval let cs := findCounterexamples undoFixed 3; (cs.length, cs.head?)
end Imanage
