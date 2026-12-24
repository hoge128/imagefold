using System.Text.Json;
using System.Text.Json.Serialization;
using Imanage.Core;

namespace Imanage.Model;

public enum DestinationMode
{
    /// <summary>ドロップされたフォルダ（ファイルなら親フォルダ）の中で整理する</summary>
    DroppedParent,
    /// <summary>選んだフォルダへ整理する</summary>
    Fixed,
}

public enum AppLanguage { System, Ja, En }

/// <summary>階層の並びに名前を付けたもの</summary>
public sealed record HierarchyPreset(Guid Id, string Name, IReadOnlyList<string> Fields);

/// <summary>settings.json の中身</summary>
public sealed record SettingsData
{
    public DestinationMode DestinationMode { get; init; }
    public string FixedDestination { get; init; } = "";
    public IReadOnlyList<string> Favorites { get; init; } = [];
    /// <summary>新しく始めるときに選ぶ出力先。空なら、前の選択のまま</summary>
    public string DefaultDestination { get; init; } = "";
    public TransferMode TransferMode { get; init; }
    public IReadOnlyList<string> Hierarchy { get; init; } = new ImanageConfig().Hierarchy;
    public IReadOnlyList<HierarchyPreset> Presets { get; init; } = [];
    /// <summary>起動時に当てはめるプリセット</summary>
    public Guid? DefaultPreset { get; init; }
    public bool XmpPairIsJpg { get; init; }
    public bool ChipHelp { get; init; } = true;
    public AppLanguage Language { get; init; }
}

[JsonSourceGenerationOptions(WriteIndented = true, UseStringEnumConverter = true)]
[JsonSerializable(typeof(SettingsData))]
internal sealed partial class SettingsJson : JsonSerializerContext;

/// <summary>
/// アプリの設定。app/Imanage/Stores/SettingsStore.swift の移植。変えるたびにファイルへ書く。
/// LocalSettings を使わないのは、1 項目 8 KB までで、プリセットが増えると入らないため。
/// </summary>
public sealed class SettingsStore : ObservableObject
{
    public const int MaxFavorites = 3;
    public static readonly Guid BuiltinPresetId = new("00000000-0000-0000-0000-000000000001");

    private readonly Texts _texts;
    private readonly string _path;
    private SettingsData _data;

    /// <summary>階層・出力先・XMP の行き先が変わった（プレビューを作り直す）</summary>
    public event Action? PlanChanged;

    public SettingsStore(Texts texts, string path)
    {
        (_texts, _path) = (texts, path);
        _data = Load(path);
        if (AllPresets.FirstOrDefault(p => p.Id == _data.DefaultPreset) is { } preset) _data = _data with { Hierarchy = preset.Fields };
    }

    /// <summary>読めない設定は既定値にする。知らない項目や、絶対パスでない出力先は捨てる</summary>
    public static SettingsData Load(string path)
    {
        SettingsData? data = null;
        try
        {
            if (File.Exists(path)) data = JsonSerializer.Deserialize(File.ReadAllText(path), SettingsJson.Default.SettingsData);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException)
        {
            SafeFile.Warn?.Invoke($"設定を読めないため、既定値で始めます: {e.Message}");
        }
        if (data is null) return new();
        var favorites = (data.Favorites ?? []).Where(IsUsable).Distinct(StringComparer.OrdinalIgnoreCase).Take(MaxFavorites).ToList();
        return data with
        {
            FixedDestination = IsUsable(data.FixedDestination) ? data.FixedDestination : "",
            Favorites = favorites,
            DefaultDestination = favorites.FirstOrDefault(f => Same(f, data.DefaultDestination)) ?? "",
            Hierarchy = data.Hierarchy is null ? new ImanageConfig().Hierarchy : Known(data.Hierarchy),
            Presets = (data.Presets ?? []).Where(p => p is { Name: not null, Fields: not null } && p.Id != BuiltinPresetId)
                .Select(p => p with { Fields = Known(p.Fields) }).ToList(),
        };
    }

    private static bool IsUsable(string? path) => !string.IsNullOrEmpty(path) && Path.IsPathFullyQualified(path);
    private static bool Same(string? a, string? b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
    private static List<string> Known(IEnumerable<string> keys) => keys.Where(k => HierarchyField.All.Any(f => f.Key == k)).Distinct().ToList();

    private void Update(SettingsData data)
    {
        if (data == _data) return;
        var old = _data;
        _data = data;
        Save();
        Notify();
        if (old.Hierarchy != data.Hierarchy || old.DestinationMode != data.DestinationMode
            || old.FixedDestination != data.FixedDestination || old.XmpPairIsJpg != data.XmpPairIsJpg) PlanChanged?.Invoke();
    }

    private void Save()
    {
        try
        {
            // 書いている途中で落ちても前の設定が残るように、別の名前で書いてから置き換える
            Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
            var next = _path + ".new";
            File.WriteAllText(next, JsonSerializer.Serialize(_data, SettingsJson.Default.SettingsData));
            File.Move(next, _path, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            SafeFile.Warn?.Invoke($"設定を保存できませんでした: {e.Message}");
        }
    }

    /// <summary>Core へ渡す設定</summary>
    public ImanageConfig Config => new() { Hierarchy = _data.Hierarchy, XmpPairIsJpg = _data.XmpPairIsJpg };

    public TransferMode TransferMode { get => _data.TransferMode; set => Update(_data with { TransferMode = value }); }
    public bool XmpPairIsJpg { get => _data.XmpPairIsJpg; set => Update(_data with { XmpPairIsJpg = value }); }
    public bool ChipHelp { get => _data.ChipHelp; set => Update(_data with { ChipHelp = value }); }
    public AppLanguage Language { get => _data.Language; set => Update(_data with { Language = value }); }

    // MARK: 階層

    public IReadOnlyList<string> Hierarchy
    {
        get => _data.Hierarchy;
        set
        {
            var next = Known(value);
            if (!next.SequenceEqual(_data.Hierarchy)) Update(_data with { Hierarchy = next });
        }
    }

    public IEnumerable<string> AvailableFields => HierarchyField.All.Select(f => f.Key).Except(_data.Hierarchy);

    /// <summary>index の位置へ入れる。既にあれば動かす。null なら最後</summary>
    public void InsertField(string key, int? index = null)
    {
        var next = _data.Hierarchy.Where(k => k != key).ToList();
        next.Insert(Math.Clamp(index ?? next.Count, 0, next.Count), key);
        Hierarchy = next;
    }

    /// <summary>空の階層も認める（出力先の直下にそのまま入れる）</summary>
    public void RemoveField(string key) => Hierarchy = _data.Hierarchy.Where(k => k != key).ToList();

    public string FieldName(string key) => _texts["Field_" + key];

    // MARK: プリセット

    /// <summary>組み込みの「既定」は、消すことも名前を変えることもできない</summary>
    public IReadOnlyList<HierarchyPreset> AllPresets =>
        _data.Presets.Prepend(new(BuiltinPresetId, _texts["PresetBuiltin"], new ImanageConfig().Hierarchy)).ToList();

    public bool IsDefaultPreset(Guid id) => _data.DefaultPreset == id;
    public void ApplyPreset(HierarchyPreset preset) => Hierarchy = preset.Fields;
    public void ToggleDefaultPreset(Guid id) => Update(_data with { DefaultPreset = IsDefaultPreset(id) ? null : id });

    public string SuggestedPresetName() =>
        _data.Hierarchy.Count == 0 ? _texts["PresetNew"] : string.Join('›', _data.Hierarchy.Take(3).Select(FieldName));

    public void SavePreset(string name)
    {
        name = name.Trim();
        var preset = new HierarchyPreset(Guid.NewGuid(), name.Length > 0 ? name : SuggestedPresetName(), _data.Hierarchy);
        Update(_data with { Presets = _data.Presets.Append(preset).ToList() });
    }

    public void RenamePreset(Guid id, string name)
    {
        name = name.Trim();
        if (name.Length > 0) Update(_data with { Presets = _data.Presets.Select(p => p.Id == id ? p with { Name = name } : p).ToList() });
    }

    public void RemovePreset(Guid id) => Update(_data with
    {
        Presets = _data.Presets.Where(p => p.Id != id).ToList(),
        DefaultPreset = id != BuiltinPresetId && IsDefaultPreset(id) ? null : _data.DefaultPreset,
    });

    // MARK: 出力先

    /// <summary>選んだ出力先。「ドロップ元と同じ場所」なら null</summary>
    public string? Destination => _data is { DestinationMode: DestinationMode.Fixed, FixedDestination.Length: > 0 } ? _data.FixedDestination : null;
    public IReadOnlyList<string> Favorites => _data.Favorites;

    public string ResolveDestination(string droppedFolder) => Destination ?? droppedFolder;
    public bool IsFavorite(string path) => _data.Favorites.Any(f => Same(f, path));
    public bool IsDefaultDestination(string path) => _data.DefaultDestination.Length > 0 && Same(_data.DefaultDestination, path);
    public bool CanSaveDestination => Destination is { } path && !IsFavorite(path) && _data.Favorites.Count < MaxFavorites;

    public void UseDroppedParent() => Update(_data with { DestinationMode = DestinationMode.DroppedParent });

    public void UseDestination(string path)
    {
        if (IsUsable(path)) Update(_data with { DestinationMode = DestinationMode.Fixed, FixedDestination = path });
    }

    public void SaveDestination()
    {
        if (CanSaveDestination) Update(_data with { Favorites = _data.Favorites.Append(Destination!).ToList() });
    }

    public void RemoveFavorite(string path) => Update(_data with
    {
        Favorites = _data.Favorites.Where(f => !Same(f, path)).ToList(),
        DefaultDestination = IsDefaultDestination(path) ? "" : _data.DefaultDestination,
    });

    public void ToggleDefaultDestination(string path)
    {
        if (IsFavorite(path)) Update(_data with { DefaultDestination = IsDefaultDestination(path) ? "" : path });
    }

    /// <summary>新しく始めるときに、既定の出力先を選ぶ。決めていなければ、いまの選択のまま</summary>
    public void UseDefaultDestination()
    {
        if (_data.DefaultDestination.Length > 0) UseDestination(_data.DefaultDestination);
    }
}
