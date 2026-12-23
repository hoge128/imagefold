using System.Runtime.InteropServices;
using System.Runtime.InteropServices.Marshalling;

namespace Imanage.Core;

/// <summary>ゴミ箱へ送れなかった（完全には削除していない）</summary>
public sealed class RecycleException(string message) : IOException(message);

/// <summary>
/// ファイル・フォルダをゴミ箱へ送る。
///
/// Windows の削除は、ゴミ箱の無い場所（SD カード・USB メモリ・NAS など）では確認なしで完全に消すことがある。
/// 実際に消す直前の通知（PreDeleteItem）で「ゴミ箱に入る」印が無ければ中止し、消さずに例外にする。
/// </summary>
public static partial class RecycleBin
{
    public static void Send(string path)
    {
        var full = Path.GetFullPath(path);
        if (!Path.Exists(full)) throw new RecycleException($"見つかりません ({full})");
        if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA) SendCore(full);
        else
        {
            // シェルの機能は STA で使う決まり
            Exception? error = null;
            var thread = new Thread(() =>
            {
                try { SendCore(full); }
                catch (Exception e) { error = e; }
            }) { IsBackground = true };
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            thread.Join();
            if (error is not null) throw new RecycleException(error.Message);
        }
    }

    private static void SendCore(string path)
    {
        // 画面を出さない、確認しない、エラーなら最初で止める、ゴミ箱へ入れる
        const uint flags = 0x0004 | 0x0010 | 0x0200 | 0x0400 | 0x00080000 | 0x00100000;
        var clsid = new Guid("3ad05575-8857-4850-9277-11b85bdb8e09");
        var iid = typeof(IFileOperation).GUID;
        Marshal.ThrowExceptionForHR(CoCreateInstance(in clsid, 0, 1 | 4, in iid, out var operation));
        var itemId = typeof(IShellItem).GUID;
        var hr = SHCreateItemFromParsingName(path, 0, in itemId, out var item);
        if (hr < 0) throw new RecycleException($"{Marshal.GetExceptionForHR(hr)?.Message} ({path})");
        var sink = new Sink();
        Marshal.ThrowExceptionForHR(operation.SetOperationFlags(flags));
        Marshal.ThrowExceptionForHR(operation.DeleteItem(item, sink));
        hr = operation.PerformOperations();
        operation.GetAnyOperationsAborted(out var aborted);
        if (sink.Refused) throw new RecycleException($"ゴミ箱の無い場所なので、消さずに残しました ({path})");
        if (hr < 0 || aborted != 0 || sink.Result < 0 || Path.Exists(path))
            throw new RecycleException($"ゴミ箱へ送れませんでした: 0x{(hr < 0 ? hr : sink.Result):X8} ({path})");
    }

    [GeneratedComClass]
    internal sealed partial class Sink : IFileOperationProgressSink
    {
        private const uint RecycleIfPossible = 0x80;
        private const int Abort = unchecked((int)0x80004004);

        public bool Refused { get; private set; }
        public int Result { get; private set; }

        public int PreDeleteItem(uint flags, nint item)
        {
            if ((flags & RecycleIfPossible) != 0) return 0;
            Refused = true;
            return Abort;
        }

        public int PostDeleteItem(uint flags, nint item, int result, nint created)
        {
            Result = result;
            return 0;
        }

        public int StartOperations() => 0;
        public int FinishOperations(int result) => 0;
        public int PreRenameItem(uint flags, nint item, nint name) => 0;
        public int PostRenameItem(uint flags, nint item, nint name, int result, nint created) => 0;
        public int PreMoveItem(uint flags, nint item, nint folder, nint name) => 0;
        public int PostMoveItem(uint flags, nint item, nint folder, nint name, int result, nint created) => 0;
        public int PreCopyItem(uint flags, nint item, nint folder, nint name) => 0;
        public int PostCopyItem(uint flags, nint item, nint folder, nint name, int result, nint created) => 0;
        public int PreNewItem(uint flags, nint folder, nint name) => 0;
        public int PostNewItem(uint flags, nint folder, nint name, nint template, uint attributes, int result, nint item) => 0;
        public int UpdateProgress(uint total, uint done) => 0;
        public int ResetTimer() => 0;
        public int PauseTimer() => 0;
        public int ResumeTimer() => 0;
    }

    [GeneratedComInterface, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe")]
    internal partial interface IShellItem;

    // メソッドの順番は shobjidl_core.h の宣言どおり（変えると別のメソッドが呼ばれる）
    [GeneratedComInterface, Guid("04b0f1a7-9490-44bc-96e1-4296a31252e2")]
    internal partial interface IFileOperationProgressSink
    {
        [PreserveSig] int StartOperations();
        [PreserveSig] int FinishOperations(int result);
        [PreserveSig] int PreRenameItem(uint flags, nint item, nint name);
        [PreserveSig] int PostRenameItem(uint flags, nint item, nint name, int result, nint created);
        [PreserveSig] int PreMoveItem(uint flags, nint item, nint folder, nint name);
        [PreserveSig] int PostMoveItem(uint flags, nint item, nint folder, nint name, int result, nint created);
        [PreserveSig] int PreCopyItem(uint flags, nint item, nint folder, nint name);
        [PreserveSig] int PostCopyItem(uint flags, nint item, nint folder, nint name, int result, nint created);
        [PreserveSig] int PreDeleteItem(uint flags, nint item);
        [PreserveSig] int PostDeleteItem(uint flags, nint item, int result, nint created);
        [PreserveSig] int PreNewItem(uint flags, nint folder, nint name);
        [PreserveSig] int PostNewItem(uint flags, nint folder, nint name, nint template, uint attributes, int result, nint item);
        [PreserveSig] int UpdateProgress(uint total, uint done);
        [PreserveSig] int ResetTimer();
        [PreserveSig] int PauseTimer();
        [PreserveSig] int ResumeTimer();
    }

    [GeneratedComInterface, Guid("947aab5f-0a5c-4c13-b4d6-4bf7836fc9f8")]
    internal partial interface IFileOperation
    {
        [PreserveSig] int Advise(nint sink, out uint cookie);
        [PreserveSig] int Unadvise(uint cookie);
        [PreserveSig] int SetOperationFlags(uint flags);
        [PreserveSig] int SetProgressMessage(nint message);
        [PreserveSig] int SetProgressDialog(nint dialog);
        [PreserveSig] int SetProperties(nint properties);
        [PreserveSig] int SetOwnerWindow(nint owner);
        [PreserveSig] int ApplyPropertiesToItem(nint item);
        [PreserveSig] int ApplyPropertiesToItems(nint items);
        [PreserveSig] int RenameItem(nint item, nint name, nint sink);
        [PreserveSig] int RenameItems(nint items, nint name);
        [PreserveSig] int MoveItem(nint item, nint folder, nint name, nint sink);
        [PreserveSig] int MoveItems(nint items, nint folder);
        [PreserveSig] int CopyItem(nint item, nint folder, nint name, nint sink);
        [PreserveSig] int CopyItems(nint items, nint folder);
        [PreserveSig] int DeleteItem(IShellItem item, IFileOperationProgressSink sink);
        [PreserveSig] int DeleteItems(nint items);
        [PreserveSig] int NewItem(nint folder, uint attributes, nint name, nint template, nint sink);
        [PreserveSig] int PerformOperations();
        [PreserveSig] int GetAnyOperationsAborted(out int aborted);
    }

    [LibraryImport("ole32.dll")]
    private static partial int CoCreateInstance(in Guid clsid, nint outer, uint context, in Guid iid, out IFileOperation instance);

    [LibraryImport("shell32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int SHCreateItemFromParsingName(string path, nint context, in Guid iid, out IShellItem item);
}
