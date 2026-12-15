"""before/after のスナップショットを比べ、ファイル名（basename）単位で失われた・変わったメタデータを表示する"""
import sys, json, os
a = json.load(open(sys.argv[1])); b = json.load(open(sys.argv[2]))
# 想定内の追記（imanage の処理記録）は除外
EXPECTED_ADDED_PREFIX = ("XMP-xmpMM:History", "XMP-xmp:CreatorTool", "XMP-xmp:MetadataDate", "XMP-xmp:ModifyDate",
                         "XMP-x:XMPToolkit", "XMP-crs:AlreadyApplied", "XMP-dc:Format", "Photoshop:IPTCDigest")
byname_b = {os.path.basename(k): v for k, v in b.items()}
for k, va in a.items():
    name = os.path.basename(k)
    vb = byname_b.get(name)
    print(f"\n## {name}")
    if vb is None:
        print("  ファイルが見つからない（移動・削除）"); continue
    print("  バイト:", "不変" if va["bytes"] == vb["bytes"] else "変更あり",
          "/ 画素:", "-" if va["pixels"] is None else ("不変" if va["pixels"] == vb["pixels"] else "変更あり"),
          "/ btime:", "不変" if va.get("btime") == vb.get("btime") else f"変更 {va.get('btime')} -> {vb.get('btime')}")
    ma, mb = va["meta"], vb["meta"]
    lost = [t for t in ma if t not in mb]
    changed = [t for t in ma if t in mb and ma[t] != mb[t]]
    added = [t for t in mb if t not in ma and not t.startswith(EXPECTED_ADDED_PREFIX)]
    for t in lost: print(f"  - 消失 {t} = {str(ma[t])[:70]}")
    for t in changed: print(f"  ~ 変化 {t}: {str(ma[t])[:50]} -> {str(mb[t])[:50]}")
    for t in added: print(f"  + 追加 {t} = {str(mb[t])[:70]}")
