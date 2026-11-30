using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Data;

namespace DiskKeeperApp.Converters;

/// <summary>Maps <c>true</c> to Visible and <c>false</c> to Collapsed (WinUI has no built-in converter).</summary>
public sealed class BoolToVisibilityConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, string language)
        => value is true ? Visibility.Visible : Visibility.Collapsed;

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => value is Visibility v && v == Visibility.Visible;
}
