using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using Imanage.Core;
using Imanage.Model;

namespace Imanage.Core.Tests;

/// <summary>画面の状態の移り変わり（ドロップ → プレビュー → 実行 → 取り消し）</summary>
public class StoreTests : TempFolderTest
{
    private readonly Dictionary<string, string> _ja = Strings("ja-JP");

    private SettingsStore Settings() => new(new Texts(key => _ja[key]), At("settings/settings.json"));

    private OrganizeStore Store(IVolumeProbe? volumes = null, SettingsStore? settings = null) => new(
        new Texts(key => _ja[key]), new JournalFile(At("app/operations.jsonl")), settings ?? Settings(), FakeTrash, volumes);

    private string Photo(string rel, string maker = "SONY") => Jpeg(rel, maker: maker, model: "ILCE-7M4", taken: "2026:07:11 10:00:00");

    /// <summary>条件が成り立つのを、変更の通知のたびに確かめて待つ</summary>
    private static async Task Until(OrganizeStore store, Func<bool> condition, Action then)
    {
        var done = new TaskCompletionSource();
        store.PropertyChanged += (_, _) =>
        {
            if (done.Task.IsCompleted || !condition()) return;
            done.TrySetResult();
            then();
        };
        await Task.CompletedTask;
    }

    [Fact]
    public async Task 追加から取り消しまで()
    {
        Photo("in/a.jpg");
        Write("in/a.ARW");
        Write("in/memo.txt");
        var store = Store();
        await store.LoadAsync();
        Assert.False(store.CanUndo);

        await store.AddAsync([At("in")]);
        Assert.False(store.IsScanning);
        Assert.True(store.CanExecute);
        Assert.Equal(2, store.Plan!.MoveCount);
        Assert.Single(store.Units);

        await store.ExecuteAsync();
        Assert.True(store.DidExecute);
        Assert.False(store.CanExecute);
        Assert.True(store.CanUndo);
        Assert.Equal("2 件を振り分けました / 対象外 1 件はそのまま残しました", store.Status!.Message);
        Assert.Equal(StatusKind.Success, store.Status.Kind);
        Assert.True(File.Exists(At("in/SONY/ILCE-7M4/20260711/jpg/a.jpg")));

        await store.UndoAsync();
        Assert.False(store.DidExecute);
        Assert.False(store.CanUndo);
        Assert.True(store.CanExecute);
        Assert.Equal("取り消し: 2 件成功", store.Status!.Message);
        Assert.True(File.Exists(At("in/a.jpg")) && File.Exists(At("in/a.ARW")));
        Assert.False(Directory.Exists(At("in/SONY")));
    }

    [Fact]
    public async Task 起動し直しても取り消せる()
    {
        Photo("in/a.jpg");
        var first = Store();
        await first.AddAsync([At("in")]);
        await first.ExecuteAsync();

        var second = Store();
        await second.LoadAsync();
        Assert.True(second.CanUndo);
        await second.UndoAsync();
        Assert.True(File.Exists(At("in/a.jpg")));
    }

    [Fact]
    public async Task コピーの取り消しは元の写真に触れない()
    {
        var photo = Photo("in/a.jpg");
        var store = Store();
        store.Mode = TransferMode.Copy;
        await store.AddAsync([At("in")]);
        await store.ExecuteAsync();
        Assert.Equal("1 件をコピーしました", store.Status!.Message);
        Assert.True(File.Exists(photo));

        await store.UndoAsync();
        Assert.Equal("取り消し: コピー 1 件をゴミ箱へ", store.Status!.Message);
        Assert.True(File.Exists(photo));
        Assert.False(File.Exists(At("in/SONY/ILCE-7M4/20260711/jpg/a.jpg")));
    }

    [Fact]
    public async Task 途中で止めると処理した分だけを見せ取り消せる()
    {
        for (var i = 0; i < 300; i++) Photo($"in/{i:000}.jpg");
        var store = Store();
        await store.AddAsync([At("in")]);
        await Until(store, () => store.IsOrganizing && store.ProgressDone > 0, store.Stop);
        await store.ExecuteAsync();

        Assert.True(store.WasStopped);
        var done = store.LastResult!.StoppedAfter!.Value;
        Assert.InRange(done, 1, 299);
        Assert.Equal(done, store.Plan!.MoveCount);
        Assert.Equal(300 - done, Directory.GetFiles(At("in"), "*.jpg").Length);
        Assert.False(store.IsOrganizing || store.IsStopping || store.IsExecuting);

        await store.UndoAsync();
        Assert.Equal(300, Directory.GetFiles(At("in"), "*.jpg").Length);
        Assert.Equal(300, store.Plan!.MoveCount);
    }

    [Fact]
    public async Task 始める前に止めると何も動かさない()
    {
        var photo = Photo("in/a.jpg");
        var store = Store();
        await store.AddAsync([At("in")]);
        await Until(store, () => store.IsOrganizing, store.Stop);
        await store.ExecuteAsync();
        Assert.False(store.DidExecute);
        Assert.True(File.Exists(photo));
        Assert.Equal(_ja["ExecuteStoppedBefore"], store.Status!.Message);
        Assert.True(store.CanExecute);
    }

    [Fact]
    public async Task 履歴を書けなければ実行しない()
    {
        var photo = Photo("in/a.jpg");
        Write("app", "フォルダのはずの場所にファイル");
        var store = Store();
        await store.AddAsync([At("in")]);
        await store.ExecuteAsync();
        Assert.False(store.DidExecute);
        Assert.True(File.Exists(photo));
        Assert.Equal(_ja["ExecuteNoJournal"], store.Status!.Message);
    }

    [Fact]
    public async Task 解析中と実行中は実行も追加もできない()
    {
        Photo("in/a.jpg");
        Photo("more/b.jpg");
        var store = Store();
        await store.AddAsync([At("in")]);
        var adding = store.AddAsync([At("more")]);
        Assert.True(store.IsScanning);
        Assert.False(store.CanExecute);
        await store.ExecuteAsync();
        Assert.False(store.DidExecute);
        await adding;
        Assert.Equal(2, store.Units.Count);
        Assert.Equal(2, store.DestTrees.Count);

        var running = store.ExecuteAsync();
        Assert.True(store.IsExecuting);
        await store.AddAsync([At("more")]);
        store.Reset();
        store.Remove(store.Units[0]);
        store.Mode = TransferMode.Copy;
        Assert.Equal(TransferMode.Move, store.Mode);
        await running;
        Assert.Equal(2, store.Units.Count);
        Assert.Equal(2, store.LastResult!.MovedCount);
    }

    [Fact]
    public async Task 同じものは二重に追加しない()
    {
        Photo("in/a.jpg");
        var store = Store();
        await Task.WhenAll(store.AddAsync([At("in")]), store.AddAsync([At("in")]));
        Assert.Single(store.Units);
        await store.AddAsync([At("in")]);
        Assert.Single(store.Units);
        Assert.Equal(_ja["AddRepeatedAll"], store.Status!.Message);

        store.Remove(store.Units[0]);
        Assert.Null(store.Plan);
        Assert.Empty(store.DestTrees);
    }

    [Fact]
    public async Task 完了後に追加すると新しく始まる()
    {
        Photo("in/a.jpg");
        Photo("more/b.jpg", "NIKON");
        var store = Store();
        await store.AddAsync([At("in")]);
        await store.ExecuteAsync();
        await store.AddAsync([At("more")]);
        Assert.False(store.DidExecute);
        Assert.Equal(At("more"), Assert.Single(store.Units).Folder);
    }

    [Fact]
    public async Task 対象が無ければ知らせる()
    {
        Write("in/memo.txt");
        var store = Store();
        await store.AddAsync([At("in")]);
        Assert.Null(store.Plan);
        Assert.Equal(_ja["AddNothing"], store.Status!.Message);
    }

    [Fact]
    public async Task 外れたディスクの操作はとばして前の操作を取り消せる()
    {
        Photo("C/in/a.jpg");
        Photo("E/in/b.jpg");
        var volumes = new FakeVolumes(Root);
        var store = Store(volumes);
        await store.AddAsync([At("C/in")]);
        await store.ExecuteAsync();
        await store.AddAsync([At("E/in")]);
        await store.ExecuteAsync();

        Directory.Move(At("E"), At("gone"));
        await store.UndoAsync();
        Assert.Equal("E", store.BlockedUndo!.Volume);
        Assert.False(store.IsExecuting);
        await store.SkipBlockedUndoAsync();
        Assert.Equal(_ja["SkipDone"], store.Status!.Message);
        await store.UndoAsync();
        Assert.True(File.Exists(At("C/in/a.jpg")));
        Assert.False(store.CanUndo);
    }

    // MARK: 文言

    private static string Project([CallerFilePath] string here = "") => Path.Combine(Path.GetDirectoryName(here)!, "..", "Imanage");

    private static Dictionary<string, string> Strings(string language) =>
        XDocument.Load(Path.Combine(Project(), "Strings", language, "Resources.resw")).Root!.Elements("data")
            .ToDictionary(d => d.Attribute("name")!.Value, d => d.Element("value")!.Value);

    [Fact]
    public void 日本語と英語の文言が揃っている()
    {
        var en = Strings("en-US");
        Assert.Equal(_ja.Keys.Order(), en.Keys.Order());
        foreach (var (key, ja) in _ja)
        {
            Assert.NotEmpty(ja);
            Assert.NotEmpty(en[key]);
            Assert.Equal(Places(ja), Places(en[key]));
        }
        static IEnumerable<string> Places(string s) => Regex.Matches(s, @"\{\d\}").Select(m => m.Value).Distinct().Order();
    }

    [Fact]
    public void 画面が使う文言はすべてある()
    {
        var files = new[] { "*.xaml", "*.cs" }.SelectMany(p => Directory.GetFiles(Project(), p, SearchOption.AllDirectories))
            .Where(f => !f.Contains(@"\obj\") && !f.Contains(@"\bin\")).Select(File.ReadAllText).ToList();
        var prefixes = _ja.Keys.Where(k => k.Contains('.')).Select(k => k.Split('.')[0]).ToHashSet();
        var uids = files.SelectMany(f => Regex.Matches(f, "x:Uid=\"(\\w+)\"")).Select(m => m.Groups[1].Value).ToHashSet();
        Assert.Equal(prefixes.Order(), uids.Order());
        // 名前に "." の無い文は、コードのどこかに文字列として現れる（使われない文を残さない）
        var literals = files.SelectMany(f => Regex.Matches(f, "\"(\\w+)\"")).Select(m => m.Groups[1].Value).ToHashSet();
        string[] composed = ["DestMovePartial", "DestMoveDone", "DestCopyPartial", "DestCopyDone",
            .. HierarchyField.All.SelectMany(f => new[] { "Field_" + f.Key, "FieldHelp_" + f.Key })];
        Assert.Empty(composed.Except(_ja.Keys));
        Assert.Empty(_ja.Keys.Where(k => !k.Contains('.')).Except(literals).Except(composed));
        var asked = files.SelectMany(f => Regex.Matches(f, "(?:T|t|texts)(?:\\[|\\.Format\\()\"(\\w+)\"")).Select(m => m.Groups[1].Value);
        Assert.Empty(asked.Where(k => !k.EndsWith('_')).Except(_ja.Keys));
    }
}
