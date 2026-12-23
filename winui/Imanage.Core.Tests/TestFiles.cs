using System.Buffers.Binary;
using System.Text;
using Imanage.Core;

namespace Imanage.Core.Tests;

/// <summary>使い捨ての作業フォルダ。ゴミ箱は中の trash で代用し、本物は使わない。</summary>
public abstract class TempFolderTest
{
    protected string Root { get; } = Directory.CreateTempSubdirectory("imanage-test-").FullName;

    protected string At(params string[] parts) => Path.Combine([Root, .. parts.SelectMany(p => p.Split('/'))]);

    protected string Write(string rel, string text = "x")
    {
        var path = At(rel);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, text);
        return path;
    }

    protected static string? Text(string path) => File.Exists(path) ? File.ReadAllText(path) : null;

    protected void FakeTrash(string path)
    {
        var to = Path.Combine(Directory.CreateDirectory(At("trash")).FullName, $"{Guid.NewGuid()}-{Path.GetFileName(path)}");
        if (Directory.Exists(path)) Directory.Move(path, to);
        else File.Move(path, to);
    }

    protected int TrashCount => Directory.Exists(At("trash")) ? Directory.GetFileSystemEntries(At("trash")).Length : 0;

    protected bool NoLeftovers => Directory.GetFiles(Root, "*.partial", SearchOption.AllDirectories).Length == 0;

    /// <summary>EXIF だけを持つ JPEG（自作素材）</summary>
    protected string Jpeg(string rel, string? maker = null, string? model = null, string? artist = null, string? software = null,
        string? taken = null, string? lens = null, (uint, uint)? exposure = null, (uint, uint)? fNumber = null,
        (uint, uint)? focal = null, ushort? iso = null, ushort? focal35 = null)
    {
        var ifd0 = new List<(ushort, object)>();
        if (maker is not null) ifd0.Add((0x010F, maker));
        if (model is not null) ifd0.Add((0x0110, model));
        if (software is not null) ifd0.Add((0x0131, software));
        if (artist is not null) ifd0.Add((0x013B, artist));
        var exif = new List<(ushort, object)>();
        if (exposure is not null) exif.Add((0x829A, exposure));
        if (fNumber is not null) exif.Add((0x829D, fNumber));
        if (iso is not null) exif.Add((0x8827, iso));
        if (taken is not null) exif.Add((0x9003, taken));
        if (focal is not null) exif.Add((0x920A, focal));
        if (focal35 is not null) exif.Add((0xA405, focal35));
        if (lens is not null) exif.Add((0xA434, lens));

        var tiff = Tiff(ifd0, exif);
        var bytes = new List<byte> { 0xFF, 0xD8, 0xFF, 0xE1 };
        var length = new byte[2];
        BinaryPrimitives.WriteUInt16BigEndian(length, (ushort)(tiff.Length + 8));
        bytes.AddRange(length);
        bytes.AddRange("Exif\0\0"u8);
        bytes.AddRange(tiff);
        bytes.AddRange([0xFF, 0xD9]);
        var path = At(rel);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllBytes(path, [.. bytes]);
        return path;
    }

    private static byte[] Tiff(List<(ushort Tag, object Value)> ifd0, List<(ushort Tag, object Value)> exif)
    {
        var exifAt = 8 + Size(ifd0) + 12;
        ifd0.Add((0x8769, (uint)exifAt));
        var stream = new MemoryStream();
        var w = new BinaryWriter(stream);
        w.Write("II*\0"u8);
        w.Write(8u);
        Ifd(ifd0, 8);
        Ifd(exif, exifAt);
        return stream.ToArray();

        static byte[] Data(object v) => v switch
        {
            string s => [.. Encoding.UTF8.GetBytes(s), 0],
            ushort n => BitConverter.GetBytes(n),
            uint n => BitConverter.GetBytes(n),
            (uint a, uint b) => [.. BitConverter.GetBytes(a), .. BitConverter.GetBytes(b)],
            _ => throw new ArgumentException(),
        };
        static int Size(List<(ushort, object Value)> entries) =>
            2 + entries.Count * 12 + 4 + entries.Select(e => Data(e.Value).Length).Where(n => n > 4).Sum();
        void Ifd(List<(ushort Tag, object Value)> entries, int at)
        {
            w.Write((ushort)entries.Count);
            var data = at + 2 + entries.Count * 12 + 4;
            foreach (var (tag, value) in entries)
            {
                var d = Data(value);
                w.Write(tag);
                w.Write((ushort)(value switch { string => 2, ushort => 3, uint => 4, _ => 5 }));
                w.Write(value is string ? d.Length : 1);
                if (d.Length > 4) { w.Write(data); data += d.Length; }
                else w.Write([.. d, .. new byte[4 - d.Length]]);
            }
            w.Write(0u);
            foreach (var (_, value) in entries)
                if (Data(value) is { Length: > 4 } d) w.Write(d);
        }
    }

    /// <summary>作業フォルダの中のフォルダを、ディスクに見立てる</summary>
    protected sealed class FakeVolumes(string directory) : IVolumeProbe
    {
        public Dictionary<string, uint> Serials { get; } = [];
        public string? RootOf(string path) => path.StartsWith(directory + "\\")
            ? path[(directory.Length + 1)..].Split('\\')[0] : null;
        public (uint? Serial, bool Missing) Probe(string root) =>
            Directory.Exists(Path.Combine(directory, root)) ? (Serials.GetValueOrDefault(root, 1u), false) : (null, true);
    }
}
