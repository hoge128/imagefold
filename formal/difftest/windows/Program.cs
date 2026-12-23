// 差分テスト用ドライバ: Lean モデルのケースを、Windows 版の実コード（Imanage.Core）で実ファイルに対して実行し、
// 同じ形式で出力する。使い方: DiffDriver files|names <作業フォルダ> <ケース> <結果>
// ゴミ箱は作業フォルダの中の trash で代用し、本物は使わない。
using Imanage.Core;

var work = Directory.CreateDirectory(Path.GetFullPath(args[1])).FullName;
var lines = File.ReadAllLines(args[2]);
var output = new string[lines.Length];
Parallel.For(0, lines.Length, i => output[i] = args[0] == "names" ? NameCase(i, lines[i]) : FileCase(lines[i]));
File.WriteAllText(args[3], string.Join('\n', output) + "\n");

string NameCase(int index, string line)
{
    var input = FromHex(line.Split('|')[0]);
    var name = FolderName.Sanitize(input);
    // 期待値と比べるだけでなく、実際に作ったフォルダの名前と場所も確かめる
    var root = Path.Combine(work, $"n{index}");
    Directory.CreateDirectory(Path.Combine(root, name));
    var made = Directory.GetFileSystemEntries(root).Select(Path.GetFileName).ToArray();
    var note = made is [var only] && only == name && FolderName.Sanitize(name) == name ? "" : $"|作られたもの: {string.Join(",", made)}";
    return $"{ToHex(input)}|{ToHex(name)}{note}";
}

static string FromHex(string s) =>
    string.Concat(s.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(h => char.ConvertFromUtf32(Convert.ToInt32(h, 16))));
static string ToHex(string s) => string.Join(' ', s.EnumerateRunes().Select(r => r.Value.ToString("x")));

string FileCase(string line)
{
    var f = line.Split('|');
    var root = Path.Combine(work, $"c{f[0]}");
    var trash = Path.Combine(work, $"t{f[0]}");
    Directory.CreateDirectory(root);
    Directory.CreateDirectory(trash);
    string At(string p) => Path.Combine([root, .. p.Split('/')]);
    static string[] Items(string s) => s.Split(';', StringSplitOptions.RemoveEmptyEntries);

    foreach (var d in Items(f[2])) Directory.CreateDirectory(At(d));
    foreach (var item in Items(f[1]))
    {
        var kv = item.Split('=');
        File.WriteAllText(At(kv[0]), kv[1]);
    }
    var moves = Items(f[3]).Select(m => m.Split('>'))
        .Select(m => new PlannedMove(At(m[0]), At(m[1]), FileCategory.Jpg, "")).ToList();
    var (result, journal) = new FileOrganizer().Execute(new OrganizePlan(At("D"), moves));
    var afterExecute = Show(root);
    string Rel(string? p) => p!.StartsWith(root + "\\") ? p[(root.Length + 1)..].Replace('\\', '/') : "!" + p;
    var actions = string.Join(';', journal.Actions.Select(a =>
        a.Type == "move" ? $"move:{Rel(a.Src)}>{Rel(a.Dest)}" : $"{a.Type}:{Rel(a.Path)}"));

    foreach (var change in Items(f[4]))
    {
        var body = change[4..].Split('=', '>');
        var target = At(body[0]);
        try
        {
            if (change.StartsWith("ren:")) File.Move(target, At(body[1]));
            else if (!Path.Exists(target))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                File.WriteAllText(target, body[1]);
            }
        }
        catch (IOException) { } // モデルでも、できない変更は何もしない
    }

    var count = 0;
    var undone = journal.ExecuteUndo(p =>
    {
        var to = Path.Combine(trash, $"{count++}");
        if (Directory.Exists(p)) Directory.Move(p, to);
        else File.Move(p, to);
    });
    var trashed = Directory.EnumerateFiles(trash, "*", SearchOption.AllDirectories).Select(File.ReadAllText).OrderBy(int.Parse);
    return string.Join('|', f[0], f[1], f[2], f[3], f[4], afterExecute,
        $"{result.MovedCount},{result.SkippedExisting.Count},{result.Errors.Count}", actions,
        Show(root), string.Join(';', trashed), $"{undone.Success},{undone.Skipped}");
}

static string Show(string root) => string.Join(';', Directory.EnumerateFiles(root, "*", SearchOption.AllDirectories)
    .Select(p => $"{Path.GetRelativePath(root, p).Replace('\\', '/')}={File.ReadAllText(p)}").Order(StringComparer.Ordinal));
