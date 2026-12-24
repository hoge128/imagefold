import Foundation

// MARK: - 引数と設定ファイル

/// 環境の言語に合わせた文。アプリと共通の文は Localizable.xcstrings、コマンドだけの文はここで日英を書く
func L(_ ja: String, _ en: String) -> String { isJapanese ? ja : en }
private let isJapanese = (Locale.preferredLanguages.first ?? "ja").hasPrefix("ja")

struct UsageError: Error { let message: String }

struct Options {
    var inputs: [String] = []
    /// 出力先。nil なら、渡したフォルダの中（写真を渡したときは、その写真のあるフォルダの中）
    var destination: String?
    var mode = TransferMode.move
    var config = ImanageConfig.default
    var dryRun = false
    var yes = false
    var json = false
    var undo = false
    var skip = false
    var help = false
    var version = false

    init(_ args: [String], settings: Settings) throws {
        if let h = settings.hierarchy { config.hierarchy = h }
        config.xmpPairIsJpg = settings.xmpPairIsJpg
        var usesConfiguredDestination = false
        var i = 0
        func value(_ name: String, _ inline: String?) throws -> String {
            if let inline { return inline }
            i += 1
            guard i < args.count else { throw UsageError(message: L("\(name) の値がありません", "\(name) needs a value")) }
            return args[i]
        }
        while i < args.count {
            let arg = args[i]
            if arg == "--" { inputs += args[(i + 1)...]; break }
            guard arg.hasPrefix("-"), arg != "-" else { inputs.append(arg); i += 1; continue }
            let parts = arg.hasPrefix("--") ? arg.split(separator: "=", maxSplits: 1).map(String.init) : [arg]
            let name = parts[0], inline = parts.count > 1 ? parts[1] : nil
            switch name {
            case "-O", "--dest":
                // 値を省くと、設定ファイルの destination を使う
                if inline == nil, i + 1 >= args.count || args[i + 1].hasPrefix("-") { usesConfiguredDestination = true }
                else { destination = try value(name, inline) }
            case "--hierarchy": config.hierarchy = try Self.hierarchy(try value(name, inline))
            case "--xmp-pair": config.xmpPairIsJpg = try Self.xmpPair(try value(name, inline))
            case "--copy": mode = .copy
            case "-n", "--dry-run": dryRun = true
            case "-y", "--yes": yes = true
            case "--json": json = true
            case "--undo": undo = true
            case "--skip": skip = true
            case "-h", "--help": help = true
            case "--version": version = true
            case "-o", "--organize": break  // 以前の書き方。今は指定しなくても同じ動作
            case "-d", "--delete", "-s", "--sync", "-m", "--meta", "-R", "--recursive",
                 "-RRR", "--restore-raw-datetime", "--xmp", "-ooo", "-OOO":
                throw UsageError(message: L(
                    "\(name) は無くなりました。imanage は振り分けだけを行います（サブフォルダの中の写真も、いつも対象です）",
                    "\(name) was removed. imanage only organizes photos (photos in subfolders are always included)"))
            default:
                throw UsageError(message: L("分からないオプションです: \(arg)", "Unknown option: \(arg)"))
            }
            if inline != nil, !["--dest", "--hierarchy", "--xmp-pair"].contains(name) {
                throw UsageError(message: L("\(name) に値は付けられません", "\(name) does not take a value"))
            }
            i += 1
        }
        if usesConfiguredDestination {
            guard let d = settings.destination else {
                throw UsageError(message: L("出力先がありません。-O DEST と書くか、\(Settings.path) の [organize] に destination を書いてください",
                                            "No destination. Use -O DEST, or set destination under [organize] in \(Settings.path)"))
            }
            destination = d
        }
        if destination?.isEmpty == true { throw UsageError(message: L("出力先が空です", "The destination is empty")) }
        if inputs.contains("") { throw UsageError(message: L("空のパスがあります", "A path is empty")) }
        if skip, !undo { throw UsageError(message: L("--skip は --undo と一緒に使います", "--skip must be used with --undo")) }
        if undo, !inputs.isEmpty || destination != nil || mode == .copy {
            throw UsageError(message: L("--undo にフォルダや出力先は指定できません（直前の操作を取り消します）",
                                        "--undo takes no folders or destination (it undoes the latest operation)"))
        }
    }

    static func hierarchy(_ text: String) throws -> [String] {
        try checked(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }

    static func checked(_ keys: [String]) throws -> [String] {
        let known = HierarchyField.allCases.map(\.key)
        if keys.isEmpty { throw UsageError(message: L("階層が空です", "The hierarchy is empty")) }
        if let bad = keys.first(where: { !known.contains($0) }) {
            throw UsageError(message: L("階層に使えない名前です: \(bad)\n使えるもの: ", "Unknown hierarchy field: \(bad)\nAvailable: ")
                             + known.joined(separator: ", "))
        }
        return keys
    }

    static func xmpPair(_ text: String) throws -> Bool {
        guard ["raw", "jpg"].contains(text) else {
            throw UsageError(message: L("xmp-pair は raw か jpg です: \(text)", "xmp-pair must be raw or jpg: \(text)"))
        }
        return text == "jpg"
    }

    static var helpText: String {
        let fields = HierarchyField.allCases.map(\.key).joined(separator: ", ")
        return L("""
        imanage — カメラで撮った写真（JPG / HEIC / RAW / XMP）を、撮影情報をもとにフォルダへ振り分けます。
        Mac アプリの Imagefold と同じ処理です。写真の中身は書き換えません。

        使い方:
          imanage [オプション] [フォルダや写真 ...]   省略すると、今いるフォルダ
          imanage --undo [-y]                         直前の操作を取り消す

        オプション:
          -n, --dry-run         振り分け先を表示するだけで、何も動かさない
          -y, --yes             確認せずに実行する（端末以外から使うときは必須）
          -O, --dest [DEST]     出力先。指定しなければ、渡したフォルダの中へ振り分ける
                                DEST を省くと、設定ファイルの destination を使う
          --copy                元の写真を残してコピーする（指定しなければ移動）
          --hierarchy A,B,...   フォルダの階層（既定: maker,model,date,imanage_pair）
          --xmp-pair raw|jpg    .xmp を RAW と JPG のどちらと同じ場所に置くか（既定: raw）
          --json                結果を JSON で標準出力へ書く
          --undo                直前の操作を取り消す（さかのぼって 1 つずつ）
          --undo --skip         使ったディスクがもう無いとき、その操作をとばす
          --version, -h, --help

        階層に使える名前:
          \(fields)
          imanage_pair は jpg / raw / retouch のフォルダ

        動作:
          - サブフォルダの中も対象です。隠しファイルと、撮影情報の無い JPG / HEIC はその場に残します
          - 移動先に同じ名前のファイルがあれば、上書きせずにその場に残します
          - 移動した後、空になったフォルダはゴミ箱へ送ります
          - Ctrl-C を押すと、処理中の 1 件を終えてから止まります。もう一度押すとすぐに終わります

        終了コード: 0 成功 / 1 失敗・途中で止まった / 2 使い方の誤り・確認が必要 / 130 Ctrl-C で止めた

        例:
          imanage -n ~/Pictures/撮影
          imanage -y --json -O ~/Pictures/Photo /Volumes/SD/DCIM
        """, """
        imanage — Organizes camera photos (JPG / HEIC / RAW / XMP) into folders using their EXIF data.
        Same behavior as the Imagefold Mac app. Photo contents are never modified.

        Usage:
          imanage [options] [folder or photo ...]     defaults to the current folder
          imanage --undo [-y]                         undo the latest operation

        Options:
          -n, --dry-run         show where photos would go without touching anything
          -y, --yes             run without asking (required when not run from a terminal)
          -O, --dest [DEST]     destination; defaults to inside the given folder
                                without DEST, uses destination from the config file
          --copy                copy and keep the originals (default: move)
          --hierarchy A,B,...   folder hierarchy (default: maker,model,date,imanage_pair)
          --xmp-pair raw|jpg    keep .xmp files with RAW or JPG (default: raw)
          --json                write the result to standard output as JSON
          --undo                undo the latest operation (repeat to go further back)
          --undo --skip         skip that operation when its disk is gone for good
          --version, -h, --help

        Hierarchy fields:
          \(fields)
          imanage_pair is the jpg / raw / retouch folder

        Behavior:
          - Subfolders are included. Hidden files and JPG / HEIC files without camera EXIF stay where they are
          - Existing files with the same name are never overwritten; the photo stays where it is
          - After moving, folders left empty go to the Trash
          - Ctrl-C stops after the current file. Press it again to quit immediately

        Exit codes: 0 success / 1 failed or stopped partway / 2 usage error or confirmation needed / 130 stopped by Ctrl-C

        Examples:
          imanage -n ~/Pictures/shoot
          imanage -y --json -O ~/Pictures/Photo /Volumes/SD/DCIM
        """)
    }
}

/// ~/.config/imanage/config.toml の [organize]（hierarchy・destination・xmp_pair だけを読む）
struct Settings {
    static let path = "~/.config/imanage/config.toml"
    var hierarchy: [String]?
    var destination: String?
    var xmpPairIsJpg = false

    init() {}

    init(toml: String) throws {
        let values = try Self.organizeTable(toml)
        if let v = values["hierarchy"] {
            var keys = try Options.checked(v)
            // 以前の設定には jpg / raw / retouch の段が書かれていない。アプリと同じく末尾に足す
            if !keys.contains(HierarchyField.pairing.key) { keys.append(HierarchyField.pairing.key) }
            hierarchy = keys
        }
        destination = values["destination"]?.first
        if let v = values["xmp_pair"]?.first { xmpPairIsJpg = try Options.xmpPair(v) }
    }

    /// [organize] の「名前 = "文字列"」と「名前 = ["文字列", …]」を読む（TOML のうち、この設定で使う分だけ）
    private static func organizeTable(_ text: String) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        var table = "", key: String?, isArray = false, items: [String] = []
        for (n, line) in text.components(separatedBy: .newlines).enumerated() {
            let bad = UsageError(message: L("\(path) の \(n + 1) 行目を読めません", "Cannot read line \(n + 1) of \(path)"))
            var rest = Substring(line).drop(while: \.isWhitespace)
            if key == nil {
                if rest.isEmpty || rest.first == "#" { continue }
                if rest.first == "[" { table = rest.dropFirst().prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces); continue }
                guard table == "organize" else { continue }
                guard let eq = rest.firstIndex(of: "=") else { throw bad }
                let name = rest[..<eq].trimmingCharacters(in: .whitespaces)
                rest = rest[rest.index(after: eq)...].drop(while: \.isWhitespace)
                guard ["hierarchy", "destination", "xmp_pair"].contains(name) else { continue }
                key = name; items = []; isArray = rest.first == "["
                if isArray { rest = rest.dropFirst() }
            }
            var closed = false
            scan: while let c = rest.first {
                switch c {
                case "#": break scan
                case "]" where isArray: closed = true; break scan
                case "\"", "'":
                    let body = rest.dropFirst()
                    guard let end = body.firstIndex(of: c), !body[..<end].contains("\\") else { throw bad }
                    items.append(String(body[..<end]))
                    rest = body[body.index(after: end)...]
                    continue scan
                case _ where c.isWhitespace || (isArray && c == ","): break
                default: throw bad
                }
                rest = rest.dropFirst()
            }
            if closed || !isArray {
                guard isArray || items.count == 1 else { throw bad }
                result[key!] = items; key = nil
            }
        }
        guard key == nil else { throw UsageError(message: L("\(path) の ] がありません", "Missing ] in \(path)")) }
        return result
    }

    static func load() throws -> Settings {
        let file = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: file) else { return Settings() }
        return try Settings(toml: String(contentsOfFile: file, encoding: .utf8))
    }
}
