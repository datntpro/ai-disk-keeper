using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace DiskKeeperApp.Animations;

/// <summary>
/// Attached behaviour for a <see cref="CheckBox"/>: when it becomes checked, its tick grows from 0.6 to full
/// size with a decelerating curve (the macOS selection feel). Set <c>anim:CheckTick.IsEnabled="True"</c> on the
/// CheckBox. Reduce-motion aware via <see cref="Motion"/>; it never changes selection state, only its look.
/// </summary>
public static class CheckTick
{
    public static readonly DependencyProperty IsEnabledProperty =
        DependencyProperty.RegisterAttached(
            "IsEnabled", typeof(bool), typeof(CheckTick),
            new PropertyMetadata(false, OnIsEnabledChanged));

    public static bool GetIsEnabled(DependencyObject obj) => (bool)obj.GetValue(IsEnabledProperty);
    public static void SetIsEnabled(DependencyObject obj, bool value) => obj.SetValue(IsEnabledProperty, value);

    private static void OnIsEnabledChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not CheckBox cb) return;
        cb.Checked -= OnChecked;
        if (e.NewValue is true) cb.Checked += OnChecked;
    }

    private static void OnChecked(object sender, RoutedEventArgs e)
    {
        if (sender is CheckBox cb) Motion.Tick(cb);
    }
}
