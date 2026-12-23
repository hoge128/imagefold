using System.Globalization;
using System.Text;

namespace Imanage.Core;

/// <summary>
/// EXIF の値を、Windows で 1 つのフォルダ名として安全な形にする。
///
/// Mac 版の無害化（"/"・"."・".." だけ）では足りない。Windows では "..\Evil"・"C:\Users"・"A:B"・"NUL" が
/// 出力先の外を指し、"SONY." は "SONY" と同じフォルダになる。
/// モデルと証明は formal/Imanage/Windows.lean の winSanitize。変えるときは両方を直し、差分テストで確かめる。
/// </summary>
public static class FolderName
{
    private static readonly HashSet<string> Reserved = new(
        ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$",
         .. "0123456789¹²³".SelectMany(d => new[] { "COM" + d, "LPT" + d })],
        StringComparer.OrdinalIgnoreCase);

    public static string Sanitize(string? value)
    {
        if (value is null) return ExifFields.Unknown;
        var trimmed = value.AsSpan().Trim(BlankChars);
        var sb = new StringBuilder(trimmed.Length + 1);
        foreach (var c in trimmed)
        {
            if (c == '\0') continue;
            sb.Append(c == ' ' ? '_' : c < ' ' || "<>:\"/\\|?*".Contains(c) ? '-' : c);
        }
        // Windows は末尾の "." を取り除いて別の名前にする（空白は上で "_" になっている）
        while (sb.Length > 0 && sb[^1] == '.') sb.Length--;
        if (sb.Length == 0) return ExifFields.Unknown;
        var name = sb.ToString();
        // 予約名は拡張子が付いていても装置を指すことがあるので、最初の "." の前に "_" を入れる
        var dot = name.IndexOf('.');
        var stem = dot < 0 ? name : name[..dot];
        return Reserved.Contains(stem) ? stem + "_" + name[stem.Length..] : name;
    }

    /// <summary>Mac 版の CharacterSet.whitespaces と同じ（空白の区切り文字とタブ。改行は含まない）</summary>
    private static readonly char[] BlankChars =
        [.. Enumerable.Range(0, 0x10000).Select(i => (char)i)
            .Where(c => c == '\t' || char.GetUnicodeCategory(c) == UnicodeCategory.SpaceSeparator)];
}
