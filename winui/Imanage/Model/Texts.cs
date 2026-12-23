using System.Globalization;

namespace Imanage.Model;

/// <summary>.resw の文を引く。テストではファイルから読むので、引き方は渡してもらう</summary>
public sealed class Texts(Func<string, string> lookup)
{
    public string this[string key] => lookup(key);

    public string Format(string key, params object[] args) => string.Format(CultureInfo.CurrentCulture, lookup(key), args);

    public static string Bytes(long bytes)
    {
        string[] units = ["B", "KB", "MB", "GB", "TB"];
        double value = bytes;
        var unit = 0;
        for (; value >= 1024 && unit < units.Length - 1; unit++) value /= 1024;
        return value.ToString(unit < 2 ? "0" : "0.0", CultureInfo.CurrentCulture) + " " + units[unit];
    }
}
