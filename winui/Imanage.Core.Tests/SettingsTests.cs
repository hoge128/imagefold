using Imanage.Core;
using Imanage.Model;

namespace Imanage.Core.Tests;

public class SettingsTests : TempFolderTest
{
    private static readonly Texts Names = new(key => key);
    private string File_ => At("settings.json");
    private SettingsStore Open() => new(Names, File_);

    private OrganizeStore Store(SettingsStore settings) =>
        new(Names, new JournalFile(At("app/operations.jsonl")), settings, FakeTrash);

    private string Photo(string rel, string maker = "SONY") => Jpeg(rel, maker: maker, model: "ILCE-7M4", taken: "2026:07:11 10:00:00");

    [Fact]
    public void 開き直しても設定が残る()
    {
        var s = Open();
        s.TransferMode = TransferMode.Copy;
        s.XmpPairIsJpg = true;
        s.ChipHelp = false;
        s.Language = AppLanguage.En;
        s.Hierarchy = ["date_ym", "maker"];
        s.SavePreset(" 月ごと ");
        s.UseDestination(At("out"));
        s.SaveDestination();
        s.ToggleDefaultDestination(At("out"));

        var r = Open();
        Assert.Equal((TransferMode.Copy, true, false, AppLanguage.En), (r.TransferMode, r.XmpPairIsJpg, r.ChipHelp, r.Language));
        Assert.Equal(["date_ym", "maker"], r.Hierarchy);
        Assert.Equal("月ごと", r.AllPresets[1].Name);
        Assert.Equal(At("out"), r.Destination);
        Assert.True(r.IsDefaultDestination(At("out")));
        Assert.False(File.Exists(File_ + ".new"));
    }

    [Theory]
    [InlineData("")]
    [InlineData("{ 壊れている")]
    [InlineData("null")]
    [InlineData("""{"DestinationMode":"Unknown"}""")]
    [InlineData("""{"Hierarchy":null,"Favorites":null,"Presets":[null,{"Name":null}],"FixedDestination":null}""")]
    public void 壊れた設定では既定値で始める(string json)
    {
        File.WriteAllText(File_, json);
        var s = Open();
        Assert.Equal(new ImanageConfig().Hierarchy, s.Hierarchy);
        Assert.Null(s.Destination);
        Assert.Empty(s.Favorites);
        Assert.Single(s.AllPresets);
    }

    [Fact]
    public void 知らない項目と相対パスは捨てる()
    {
        File.WriteAllText(File_, """
            {"DestinationMode":"Fixed","FixedDestination":"photos","Favorites":["a","C:\\p","c:\\P"],"DefaultDestination":"C:\\other",
             "Hierarchy":["maker","nazo","maker","date"]}
            """);
        var s = Open();
        Assert.Null(s.Destination);
        Assert.Equal([@"C:\p"], s.Favorites);
        Assert.False(s.IsDefaultDestination(@"C:\other"));
        Assert.Equal(["maker", "date"], s.Hierarchy);
    }

    [Fact]
    public void 階層の項目を足す_動かす_外す()
    {
        var s = Open();
        s.Hierarchy = ["maker", "model", "date"];
        s.InsertField("lens");
        Assert.Equal(["maker", "model", "date", "lens"], s.Hierarchy);
        s.InsertField("lens", 0);
        Assert.Equal(["lens", "maker", "model", "date"], s.Hierarchy);
        s.InsertField("lens", 99);
        Assert.Equal(["maker", "model", "date", "lens"], s.Hierarchy);
        s.InsertField("nazo");
        Assert.DoesNotContain("nazo", s.Hierarchy);
        s.RemoveField("model");
        Assert.Equal(["maker", "date", "lens"], s.Hierarchy);
        Assert.Contains("model", s.AvailableFields);
        Assert.DoesNotContain("lens", s.AvailableFields);
    }

    [Fact]
    public void プリセット()
    {
        var s = Open();
        s.Hierarchy = ["date_ym", "lens"];
        s.SavePreset("  ");
        var mine = s.AllPresets[1];
        Assert.Equal("Field_date_ym›Field_lens", mine.Name);
        s.RenamePreset(mine.Id, "月");
        s.RenamePreset(mine.Id, " ");
        s.RenamePreset(SettingsStore.BuiltinPresetId, "変えられない");
        s.RemovePreset(SettingsStore.BuiltinPresetId);
        Assert.Equal(["PresetBuiltin", "月"], s.AllPresets.Select(p => p.Name));

        // 既定にしたものは、次に開いたときに当てはまる
        s.ToggleDefaultPreset(mine.Id);
        s.ApplyPreset(s.AllPresets[0]);
        Assert.Equal(new ImanageConfig().Hierarchy, s.Hierarchy);
        var next = Open();
        Assert.Equal(["date_ym", "lens"], next.Hierarchy);
        next.RemovePreset(mine.Id);
        Assert.False(next.IsDefaultPreset(mine.Id));
        Assert.Single(next.AllPresets);
    }

    [Fact]
    public void 出力先のお気に入りは3件まで()
    {
        var s = Open();
        Assert.False(s.CanSaveDestination);
        foreach (var name in new[] { "a", "b", "c", "d" })
        {
            s.UseDestination(At(name));
            s.SaveDestination();
        }
        Assert.Equal([At("a"), At("b"), At("c")], s.Favorites);
        s.UseDestination(At("A"));
        Assert.True(s.IsFavorite(At("A")));
        Assert.False(s.CanSaveDestination);

        s.ToggleDefaultDestination(At("d")); // お気に入りでなければ既定にできない
        Assert.False(s.IsDefaultDestination(At("d")));
        s.ToggleDefaultDestination(At("a"));
        s.RemoveFavorite(At("a"));
        Assert.False(s.IsDefaultDestination(At("a")));
        s.UseDroppedParent();
        Assert.Equal(At("in"), s.ResolveDestination(At("in")));
    }

    [Fact]
    public async Task 階層と出力先を変えるとプレビューだけ作り直す()
    {
        Photo("in/a.jpg");
        Write("in/a.xmp");
        Photo("more/b.jpg", "NIKON");
        var settings = Open();
        var store = Store(settings);
        await store.AddAsync([At("in"), At("more")]);
        Assert.Equal(2, store.DestTrees.Count);
        string Dest(string name) => store.Plan!.Sections.SelectMany(p => p.Moves).Single(m => Path.GetFileName(m.Source) == name).Destination;

        settings.UseDestination(At("out"));
        Assert.Equal(At("out"), Assert.Single(store.DestTrees).Root);
        Assert.Equal(At("out/SONY/ILCE-7M4/20260711/raw/a.xmp"), Dest("a.xmp"));
        settings.XmpPairIsJpg = true;
        Assert.Equal(At("out/SONY/ILCE-7M4/20260711/jpg/a.xmp"), Dest("a.xmp"));
        settings.Hierarchy = ["date_ym_b"];
        Assert.Equal(At("out/2026/07/b.jpg"), Dest("b.jpg"));
        settings.Hierarchy = [];
        Assert.Equal(At("out/b.jpg"), Dest("b.jpg"));

        await store.ExecuteAsync();
        Assert.True(File.Exists(At("out/a.jpg")) && File.Exists(At("out/b.jpg")));
        // 実行した後は、設定を変えても結果の表示は変わらない
        settings.Hierarchy = ["maker"];
        Assert.Equal(At("out/b.jpg"), Dest("b.jpg"));
        await store.UndoAsync();
        Assert.True(File.Exists(At("in/a.jpg")) && File.Exists(At("more/b.jpg")));
        Assert.Equal(At("out/NIKON/b.jpg"), Dest("b.jpg"));
    }

    [Fact]
    public async Task 既定の出力先は新しく始めるときだけ選ぶ()
    {
        Photo("in/a.jpg");
        Photo("more/b.jpg");
        var settings = Open();
        settings.UseDestination(At("out"));
        settings.SaveDestination();
        settings.ToggleDefaultDestination(At("out"));
        settings.UseDroppedParent();

        var store = Store(settings);
        await store.AddAsync([At("in")]);
        Assert.Equal(At("out"), settings.Destination);
        settings.UseDroppedParent();
        await store.AddAsync([At("more")]);
        Assert.Null(settings.Destination);
    }
}
