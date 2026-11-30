using System.ComponentModel;
using System.Runtime.CompilerServices;

namespace DiskKeeperApp.ViewModels.Mvvm;

/// <summary>
/// Minimal INotifyPropertyChanged base. Kept dependency-free (no CommunityToolkit) because the app only
/// needs change notification and a couple of commands. Port of the role SwiftUI's <c>@Observable</c> plays
/// on macOS.
/// </summary>
public abstract class ObservableObject : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    /// <summary>Sets the field and raises <see cref="PropertyChanged"/> only when the value actually changes.</summary>
    protected bool SetProperty<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(name);
        return true;
    }
}
