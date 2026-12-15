import Foundation
// bt get <path...>        : st_birthtimespec を「秒.ナノ秒」で表示
// bt move <src> <dst>     : アプリの BTimeUtils.safeMove で移動
let a = CommandLine.arguments
if a[1] == "get" {
    for p in a.dropFirst(2) {
        var st = stat(); stat(p, &st)
        print(String(format: "%ld.%09ld", st.st_birthtimespec.tv_sec, st.st_birthtimespec.tv_nsec))
    }
} else if a[1] == "move" {
    print(try! BTimeUtils.safeMove(from: URL(fileURLWithPath: a[2]), to: URL(fileURLWithPath: a[3])))
}
