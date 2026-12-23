using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Imanage.Core;

/// <summary>.NET に無い、または挙動を選べないファイル操作だけを直接呼ぶ</summary>
internal static partial class Native
{
    internal const int ErrorFileNotFound = 2, ErrorPathNotFound = 3, ErrorInvalidDrive = 15, ErrorNotSameDevice = 17,
        ErrorNotReady = 21, ErrorHandleDiskFull = 39, ErrorBadNetPath = 53, ErrorDevNotExist = 55, ErrorBadNetName = 67,
        ErrorFileExists = 80, ErrorDiskFull = 112, ErrorAlreadyExists = 183, ErrorDeviceNotConnected = 1167;

    private const uint CopyAllowed = 2, WriteThrough = 8;

    /// <summary>同じボリュームの中で名前を変える。上書きも、別ボリュームへの書き写しもしない。</summary>
    /// <returns>0 なら成功。失敗なら Win32 のエラー番号</returns>
    internal static int Rename(string from, string to) =>
        MoveFileEx(Extended(from), Extended(to), 0) ? 0 : Marshal.GetLastPInvokeError();

    /// <summary>別ボリュームへの移動（書き写して、ディスクに書き終えてから元を消す）。上書きはしない。</summary>
    internal static void MoveAcrossVolumes(string from, string to)
    {
        if (!MoveFileEx(Extended(from), Extended(to), CopyAllowed | WriteThrough)) throw Error(Marshal.GetLastPInvokeError(), from);
    }

    internal static IOException Error(int code, string path) =>
        new($"{new Win32Exception(code).Message} ({path})", unchecked((int)0x80070000) | code);

    /// <summary>ファイルまたはフォルダがあるボリュームの番号</summary>
    internal static (uint? Serial, int Error) VolumeSerial(string path)
    {
        const uint shareAll = 7, openExisting = 3, backupSemantics = 0x02000000;
        using var handle = CreateFile(Extended(path), 0, shareAll, 0, openExisting, backupSemantics, 0);
        if (handle.IsInvalid) return (null, Marshal.GetLastPInvokeError());
        return GetFileInformationByHandle(handle, out var info) ? (info.VolumeSerialNumber, 0) : (null, Marshal.GetLastPInvokeError());
    }

    internal static long? FreeBytes(string directory) =>
        GetDiskFreeSpaceEx(Extended(directory).TrimEnd('\\') + "\\", out var free, 0, 0) ? (long)Math.Min(free, long.MaxValue) : null;

    /// <summary>長いパスでも使える形。GetFullPath を先に通すので、指す場所は .NET のファイル操作と同じ</summary>
    private static string Extended(string path)
    {
        var full = Path.GetFullPath(path);
        return full.StartsWith(@"\\?\") || full.StartsWith(@"\\.\") ? full
            : full.StartsWith(@"\\") ? @"\\?\UNC\" + full[2..]
            : @"\\?\" + full;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct FileInformation
    {
        public uint Attributes;
        public uint CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
        public uint VolumeSerialNumber, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }

    [LibraryImport("kernel32.dll", EntryPoint = "MoveFileExW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool MoveFileEx(string from, string to, uint flags);

    [LibraryImport("kernel32.dll", EntryPoint = "CreateFileW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    private static partial SafeFileHandle CreateFile(string name, uint access, uint share, nint security, uint disposition, uint flags, nint template);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetFileInformationByHandle(SafeFileHandle file, out FileInformation info);

    [LibraryImport("kernel32.dll", EntryPoint = "GetDiskFreeSpaceExW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetDiskFreeSpaceEx(string directory, out ulong available, nint total, nint free);
}
