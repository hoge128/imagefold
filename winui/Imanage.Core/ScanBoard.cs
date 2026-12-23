namespace Imanage.Core;

/// <summary>走っている解析（ドロップごとに 1 つ）の進捗をまとめる。画面のスレッドから使う。</summary>
public sealed class ScanBoard
{
    public sealed class Token
    {
        internal int? Total;
        internal int Done;
        internal bool IsFinished;
    }

    private readonly List<Token> _entries = [];

    /// <summary>まだ終わっていない解析の数。0 のときだけ実行できる（formal/Imanage/AppFlow.lean の stepFix）</summary>
    public int ActiveCount => _entries.Count(e => !e.IsFinished);
    public bool IsActive => ActiveCount > 0;
    /// <summary>分かっている総数の合計。どれもファイルを集めている途中なら 0</summary>
    public int Total => _entries.Sum(e => e.Total ?? 0);
    public int Done => _entries.Sum(e => e.Done);

    public Token Begin()
    {
        var token = new Token();
        _entries.Add(token);
        return token;
    }

    public void SetTotal(Token token, int total)
    {
        if (!token.IsFinished) token.Total = total;
    }

    /// <summary>通知の順は保証されないので、後退させない。総数も超えない</summary>
    public void Advance(Token token, int done)
    {
        if (!token.IsFinished && token.Total is { } total) token.Done = Math.Min(total, Math.Max(token.Done, done));
    }

    /// <summary>先に終わった分は、全部が終わるまで合計に残す（途中で分母が減らないように）</summary>
    public void Finish(Token token)
    {
        token.IsFinished = true;
        token.Done = token.Total ?? 0;
        if (!IsActive) _entries.Clear();
    }
}
