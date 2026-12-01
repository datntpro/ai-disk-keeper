using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;

namespace DiskKeeperApp.Animations;

/// <summary>
/// Attached behaviour that gives any control the Apple-style "press" feel: it scales to 0.97 the instant a
/// pointer goes down and springs back when it is released, cancelled, or leaves the element. Set
/// <c>anim:PressFeedback.IsEnabled="True"</c> on a Button or a list-row root. All motion goes through
/// <see cref="Motion"/>, so it is reduce-motion aware and purely visual.
/// </summary>
public static class PressFeedback
{
    public static readonly DependencyProperty IsEnabledProperty =
        DependencyProperty.RegisterAttached(
            "IsEnabled", typeof(bool), typeof(PressFeedback),
            new PropertyMetadata(false, OnIsEnabledChanged));

    public static bool GetIsEnabled(DependencyObject obj) => (bool)obj.GetValue(IsEnabledProperty);
    public static void SetIsEnabled(DependencyObject obj, bool value) => obj.SetValue(IsEnabledProperty, value);

    private static void OnIsEnabledChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not UIElement el) return;

        el.PointerPressed -= OnPressed;
        el.PointerReleased -= OnReleased;
        el.PointerCanceled -= OnReleased;
        el.PointerCaptureLost -= OnReleased;
        el.PointerExited -= OnReleased;

        if (e.NewValue is true)
        {
            el.PointerPressed += OnPressed;
            el.PointerReleased += OnReleased;
            el.PointerCanceled += OnReleased;
            el.PointerCaptureLost += OnReleased;
            el.PointerExited += OnReleased;
        }
    }

    private static void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        if (sender is UIElement el) Motion.PressDown(el);
    }

    private static void OnReleased(object sender, PointerRoutedEventArgs e)
    {
        if (sender is UIElement el) Motion.PressUp(el);
    }
}
