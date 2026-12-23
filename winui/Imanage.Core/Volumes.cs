namespace Imanage.Core;

/// <summary>パスがどのディスクにあり、いまつながっているか（テストで差し替える）</summary>
public interface IVolumeProbe
{
    /// <summary>ディスクの根元（"E:\" や "\\server\share"）。分からなければ null</summary>
    string? RootOf(string path);

    /// <summary>番号と、外れているか。権限などで調べられないだけなら (null, false)</summary>
    (uint? Serial, bool Missing) Probe(string root);
}

public sealed class WindowsVolumes : IVolumeProbe
{
    public static readonly WindowsVolumes Shared = new();

    public string? RootOf(string path) => Path.GetPathRoot(path) is { Length: > 0 } root ? root.ToUpperInvariant() : null;

    public (uint? Serial, bool Missing) Probe(string root)
    {
        var (serial, error) = Native.VolumeSerial(root);
        // カードを抜いた読み取り機では、ドライブ文字は残ったまま「準備ができていない」になる
        return (serial, error is Native.ErrorFileNotFound or Native.ErrorPathNotFound or Native.ErrorInvalidDrive
            or Native.ErrorNotReady or Native.ErrorBadNetPath or Native.ErrorDevNotExist or Native.ErrorBadNetName
            or Native.ErrorDeviceNotConnected);
    }
}

/// <summary>
/// 操作を始めたときにつながっていたディスク。途中で外れたか、別のディスクに替わったかを見分ける。
/// Windows ではドライブ文字が使い回される（別の USB メモリが同じ E: になる）ので、番号も比べる。
/// </summary>
internal sealed class ConnectedVolumes
{
    private readonly IVolumeProbe _probe;
    private readonly Dictionary<string, uint?> _serials = [];

    /// <param name="recorded">履歴に残っている番号。いまの番号より優先する</param>
    internal ConnectedVolumes(IVolumeProbe probe, IEnumerable<string> paths, IEnumerable<KeyValuePair<string, uint>> recorded)
    {
        _probe = probe;
        foreach (var (root, serial) in recorded) _serials[root] = serial;
        foreach (var path in paths)
            if (probe.RootOf(path) is { } root && !_serials.ContainsKey(root)) _serials[root] = probe.Probe(root).Serial;
    }

    /// <summary>paths のあるディスクのうち、外れたか別のものに替わったものの名前</summary>
    internal string? Lost(params IEnumerable<string?> paths)
    {
        foreach (var root in paths.OfType<string>().Select(_probe.RootOf).OfType<string>().Distinct())
        {
            var (serial, missing) = _probe.Probe(root);
            if (missing || (serial is not null && _serials.GetValueOrDefault(root) is { } known && serial != known))
                return Path.TrimEndingDirectorySeparator(root).TrimEnd('\\');
        }
        return null;
    }

    /// <summary>履歴に残すための、paths のあるディスクの番号</summary>
    internal Dictionary<string, uint> SerialsOf(params IEnumerable<string> paths)
    {
        var result = new Dictionary<string, uint>();
        foreach (var root in paths.Select(_probe.RootOf).OfType<string>())
            if (_serials.GetValueOrDefault(root) is { } serial) result[root] = serial;
        return result;
    }
}
