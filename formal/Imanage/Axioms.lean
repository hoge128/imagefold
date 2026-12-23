import Imanage

/-! 主要な定理が `sorry` などの未証明の仮定に依存していないことの確認 -/
open Imanage in
#print axioms execute_photos
open Imanage in
#print axioms execute_trash
open Imanage in
#print axioms execute_WF
open Imanage in
#print axioms undo_conserves
open Imanage in
#print axioms undoFixed_never_trashes
open Imanage in
#print axioms destDirOf_sanitize_under
open Imanage in
#print axioms pyBtimeSafeMove_ok
open Imanage in
#print axioms counterexample_A
open Imanage in
#print axioms counterexample_B
open Imanage in
#print axioms counterexample_C
open Imanage in
#print axioms counterexample_dotdot
open Imanage in
#print axioms counterexample_race
open Imanage.Orphan in
#print axioms counterexample_heic
open Imanage.Orphan in
#print axioms counterexample_darktable_sidecar
open Imanage.Orphan in
#print axioms jremoveFixed_respects
open Imanage.Chips in
#print axioms counterexample_cross_folder
open Imanage.Chips in
#print axioms scanFixed_local
open Imanage in
#print axioms cleanup_keeps_photos
open Imanage in
#print axioms cleanupFixed_respects_packages
open Imanage in
#print axioms counterexample_package
open Imanage.Flow in
#print axioms counterexample_crash
open Imanage.Flow in
#print axioms fixed_spec
open Imanage in
#print axioms nesting_always
open Imanage in
#print axioms fixed_idempotent

-- B: 大文字小文字、状態の移り変わり、読み込み順、プレビュー、CLI の移動、フォルダ監視
#print axioms Imanage.Fold.execute_sim
#print axioms Imanage.Fold.undo_sim
#print axioms Imanage.Fold.fold_execute_WF
#print axioms Imanage.Fold.fold_undo_conserves
#print axioms Imanage.App.appFix_spec
#print axioms Imanage.Flow2.hist_spec
#print axioms Imanage.ScanOrder.fixed_order_free
#print axioms Imanage.Preview.preview_eq_actual
#print axioms Imanage.Preview.preview_eq_actual_sanitized
#print axioms Imanage.Cli.pyMoves_photos
#print axioms Imanage.Cli.pyMoveStrict_dest
#print axioms Imanage.Cli.counterexample_retouch
#print axioms Imanage.interleave_photos
open Imanage.Chips in
#print axioms scanGrouped_local
open Imanage.ScanOrder in
#print axioms grouped_order_free

-- C: 出力先が複数ある振り分け
#print axioms Imanage.executeMulti_photos
#print axioms Imanage.executeMulti_WF
#print axioms Imanage.executeMulti_single
#print axioms Imanage.planMulti_under_own_root
#print axioms Imanage.dedup_sources_nodup
#print axioms Imanage.undo_executeMulti_conserves
#print axioms Imanage.undoFixed_executeMulti_trash

-- D: コピーでの振り分け
#print axioms Imanage.executeCopy_keeps_originals
#print axioms Imanage.executeCopy_WF
#print axioms Imanage.undoCopy_keeps_photos
#print axioms Imanage.counterexample_undo_unchecked

-- E: Windows のパス名
#print axioms Imanage.Win.winSanitize_safe
#print axioms Imanage.Win.winDestDir_sanitize
#print axioms Imanage.Win.winDestDir_under
#print axioms Imanage.Win.winSanitize_idempotent
#print axioms Imanage.Win.counterexample_backslash
#print axioms Imanage.Win.counterexample_drive
#print axioms Imanage.Win.counterexample_device
#print axioms Imanage.Win.counterexample_trailing_dot
#print axioms Imanage.Win.counterexample_dots
