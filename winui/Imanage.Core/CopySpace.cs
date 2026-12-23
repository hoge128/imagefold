namespace Imanage.Core;

/// <summary>コピーを始める前に、出力先の空き容量が足りるか確かめる。
/// NTFS の同じディスク内のコピーは中身を共有しない（APFS と違う）ので、必ず数える。</summary>
public static class CopySpace
{
    public sealed record Shortage(long Needed, long Available);

    /// <summary>空きが足りないディスクがあれば返す。空きが分からないディスクは調べない</summary>
    public static Shortage? Check(OrganizePlan plan)
    {
        var byVolume = new Dictionary<uint, (long Needed, long? Free)>();
        foreach (var section in plan.Sections)
        {
            var dir = section.DestRoot;
            while (!Directory.Exists(dir) && Path.GetDirectoryName(dir) is { } parent) dir = parent;
            if (Native.VolumeSerial(dir).Serial is not { } serial) continue;
            var (needed, free) = byVolume.GetValueOrDefault(serial, (0, Native.FreeBytes(dir)));
            // 同名ファイルがあればスキップされるので、場所は要らない
            needed += section.Moves.Where(m => !Path.Exists(m.Destination)).Sum(m => SafeFile.StampOf(m.Source)?.Size ?? 0);
            byVolume[serial] = (needed, free);
        }
        return byVolume.Values.Where(v => v.Free is { } f && v.Needed > f)
            .Select(v => new Shortage(v.Needed, v.Free!.Value)).FirstOrDefault();
    }
}
