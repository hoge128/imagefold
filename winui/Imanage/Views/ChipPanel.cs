using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;

namespace Imanage.Views;

/// <summary>チップを左から並べる。Wrap なら、幅に入りきらない分を次の行へ折り返す</summary>
public sealed partial class ChipPanel : Panel
{
    private const double Spacing = 6;
    private bool _wrap;

    public bool Wrap
    {
        get => _wrap;
        set
        {
            _wrap = value;
            InvalidateMeasure();
        }
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        foreach (var child in Children) child.Measure(new(double.PositiveInfinity, double.PositiveInfinity));
        return Layout(availableSize.Width, null);
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        Layout(finalSize.Width, (child, rect) => child.Arrange(rect));
        return finalSize;
    }

    private Size Layout(double width, Action<UIElement, Rect>? place)
    {
        double x = 0, y = 0, row = 0, right = 0;
        foreach (var child in Children)
        {
            var size = child.DesiredSize;
            if (_wrap && x > 0 && x + size.Width > width) (x, y, row) = (0, y + row + Spacing, 0);
            place?.Invoke(child, new(x, y, size.Width, size.Height));
            right = Math.Max(right, x + size.Width);
            row = Math.Max(row, size.Height);
            x += size.Width + Spacing;
        }
        return new(right, y + row);
    }
}
