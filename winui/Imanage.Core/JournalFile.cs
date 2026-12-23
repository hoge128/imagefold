using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Imanage.Core;

/// <summary>
/// 操作の履歴ファイル（JSON Lines、1 行 1 記録、追記のみ）。Mac 版の JournalFile と同じ形式。
/// 始める前に Begin、行うたびに Append、取り消したら MarkUndone。取り消すのは、未取り消しのうち最新の操作
/// （formal/Imanage/JournalFlow.lean・AppFlow.lean）。
/// </summary>
public sealed class JournalFile(string path)
{
    public string FilePath { get; } = path;

    /// <summary>履歴に残す操作の数。超えたら、新しい操作を始めるときに古いものから捨てる</summary>
    public const int KeepOperations = 30;

    public sealed class Operation(string id)
    {
        public string Id { get; } = id;
        public Journal Journal { get; } = new();
        public bool Undone { get; internal set; }
    }

    /// <summary>操作の開始を書き、その ID を返す。書けなければ例外（呼び出し側は実行しない）</summary>
    public string Begin()
    {
        CompactIfNeeded();
        var id = Guid.NewGuid().ToString("D").ToUpperInvariant();
        AppendLine(new JsonObject { ["at"] = DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"), ["op"] = id, ["t"] = "begin" });
        return id;
    }

    public void Append(string op, JournalAction action)
    {
        var line = new JsonObject { ["t"] = "action", ["op"] = op, ["type"] = action.Type };
        if (action.Src is { } src) line["src"] = src;
        if (action.Dest is { } dest) line["dest"] = dest;
        if (action.Path is { } path) line["path"] = path;
        if (action.Size is { } size) line["size"] = size;
        if (action.Modified is { } modified) line["modified"] = modified;
        if (action.SrcModified is { } srcModified) line["srcModified"] = srcModified;
        if (action.SrcBirth is { } srcBirth) line["srcBirth"] = srcBirth;
        if (action.Volumes.Count > 0)
            line["volumes"] = new JsonObject(action.Volumes.Select(v => KeyValuePair.Create(v.Key, (JsonNode?)v.Value)));
        AppendLine(line);
    }

    public void MarkUndone(string op) => AppendLine(new JsonObject { ["op"] = op, ["t"] = "undone" });

    /// <summary>すべての操作（古い順）。壊れた行（書きかけで落ちた最後の行など）は読み飛ばす</summary>
    public IReadOnlyList<Operation> Operations()
    {
        var operations = new List<Operation>();
        var index = new Dictionary<string, Operation>();
        foreach (var line in ReadLines())
        {
            if (Parse(line) is not { } entry) continue;
            var (type, op, json) = entry;
            if (type == "begin")
            {
                index[op] = new Operation(op);
                operations.Add(index[op]);
            }
            else if (!index.TryGetValue(op, out var operation)) continue;
            else if (type == "undone") operation.Undone = true;
            else if (type == "action" && ToAction(json) is { } action) operation.Journal.Add(action);
        }
        return operations;
    }

    /// <summary>まだ取り消していない操作のうち最新のもの。何も記録していない操作は飛ばす</summary>
    public Operation? LatestLive() => Operations().LastOrDefault(o => !o.Undone && o.Journal.Actions.Count > 0);

    private static (string Type, string Op, JsonObject Json)? Parse(string line)
    {
        try
        {
            return JsonNode.Parse(line) is JsonObject o && Text(o, "t") is { } t && Text(o, "op") is { } op ? (t, op, o) : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static JournalAction? ToAction(JsonObject o)
    {
        if (Text(o, "type") is not { } type) return null;
        var volumes = new Dictionary<string, uint>();
        if (o["volumes"] is JsonObject v)
            foreach (var (root, serial) in v)
                if (serial is JsonValue s && s.TryGetValue<uint>(out var n)) volumes[root] = n;
        return new()
        {
            Type = type, Src = Text(o, "src"), Dest = Text(o, "dest"), Path = Text(o, "path"),
            Size = Number(o, "size"), Modified = Number(o, "modified"),
            SrcModified = Number(o, "srcModified"), SrcBirth = Number(o, "srcBirth"), Volumes = volumes,
        };
    }

    private static string? Text(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    private static long? Number(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<long>(out var n) ? n : null;

    private string[] ReadLines()
    {
        try
        {
            return File.Exists(FilePath) ? File.ReadAllText(FilePath).Split('\n', StringSplitOptions.RemoveEmptyEntries) : [];
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return [];
        }
    }

    private void AppendLine(JsonObject line)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        using var stream = new FileStream(FilePath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read);
        var text = line.ToJsonString() + "\n";
        if (stream.Length > 0)
        {
            // 前回、行の途中で落ちていたら改行を補う。続けて書くと、この行まで読めなくなり、
            // 新しい操作の開始が失われて、次の取り消しが 1 つ前の操作を取り消してしまう
            stream.Seek(-1, SeekOrigin.End);
            if (stream.ReadByte() != '\n') text = "\n" + text;
        }
        stream.Write(Encoding.UTF8.GetBytes(text));
        stream.Flush(flushToDisk: true);
    }

    private void CompactIfNeeded()
    {
        var operations = Operations();
        if (operations.Count <= KeepOperations) return;
        var keep = operations.TakeLast(KeepOperations).Select(o => o.Id).ToHashSet();
        var lines = ReadLines().Where(l => Parse(l) is { } e && keep.Contains(e.Op));
        try
        {
            // 書き終えてから置き換える。途中で落ちても、元の履歴は残る
            var next = FilePath + ".new";
            using (var stream = new FileStream(next, FileMode.Create, FileAccess.Write))
            {
                stream.Write(Encoding.UTF8.GetBytes(string.Join('\n', lines) + "\n"));
                stream.Flush(flushToDisk: true);
            }
            File.Move(next, FilePath, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            // 整理できなくても履歴は使える。次の操作のときにまた試す
        }
    }
}
