using System;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.Foundation;
using Windows.UI.ViewManagement;

namespace DiskKeeperApp.Animations;

/// <summary>
/// The one place UI motion lives. Every animation here is short, GPU-cheap (opacity / <see cref="CompositeTransform"/>
/// scale + translate) and <b>reduce-motion aware</b>: when the system "Play animations in Windows" switch is off
/// (<see cref="UISettings.AnimationsEnabled"/> == false) each method jumps straight to its end state and starts no
/// storyboard. Purely presentational — it touches no scan, cleanup or safety logic.
/// </summary>
internal static class Motion
{
    private static readonly UISettings _ui = new();

    /// <summary>Honours the system animation switch. False → snap to the end state, no animation.</summary>
    public static bool Enabled => _ui.AnimationsEnabled;

    // --- press feedback: scale to 0.97 while held, spring back on release ---

    public static void PressDown(UIElement el)
    {
        var t = EnsureTransform(el);
        if (!Enabled) { t.ScaleX = t.ScaleY = 0.97; return; }
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        AnimateTransform(el, "ScaleX", 0.97, 100, ease);
        AnimateTransform(el, "ScaleY", 0.97, 100, ease);
    }

    public static void PressUp(UIElement el)
    {
        var t = EnsureTransform(el);
        if (!Enabled) { t.ScaleX = t.ScaleY = 1.0; return; }
        var spring = new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.6 };
        AnimateTransform(el, "ScaleX", 1.0, 260, spring);
        AnimateTransform(el, "ScaleY", 1.0, 260, spring);
    }

    // --- selection tick: grow from 0.6 → 1 with a decelerating curve (350ms) ---

    public static void Tick(UIElement el)
    {
        var t = EnsureTransform(el);
        if (!Enabled) { t.ScaleX = t.ScaleY = 1.0; return; }
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        AnimateTransform(el, "ScaleX", 1.0, 350, ease, from: 0.6);
        AnimateTransform(el, "ScaleY", 1.0, 350, ease, from: 0.6);
    }

    // --- list row entrance: slide up a little + fade in, staggered by row index (75ms apart) ---

    public static void Entrance(UIElement el, int index)
    {
        var t = EnsureTransform(el);
        if (!Enabled) { el.Opacity = 1; t.TranslateY = 0; return; }
        // Cap the stagger so a long list does not take seconds to settle.
        double delay = Math.Min(index, 12) * 75.0;
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        AnimateTransform(el, "TranslateY", 0, 300, ease, from: 12, beginMs: delay);
        AnimateOpacity(el, 1, 300, from: 0, beginMs: delay);
    }

    // --- cleanup finished: draw a ring (300ms), then pop the tick (170ms) ---

    public static void SuccessCheck(UIElement ring, UIElement tick)
    {
        var rt = EnsureTransform(ring);
        var tt = EnsureTransform(tick);
        if (!Enabled)
        {
            ring.Opacity = 1; rt.ScaleX = rt.ScaleY = 1;
            tick.Opacity = 1; tt.ScaleX = tt.ScaleY = 1;
            return;
        }
        rt.ScaleX = rt.ScaleY = 0; ring.Opacity = 0;
        tt.ScaleX = tt.ScaleY = 0; tick.Opacity = 0;
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        AnimateTransform(ring, "ScaleX", 1, 300, ease, from: 0);
        AnimateTransform(ring, "ScaleY", 1, 300, ease, from: 0);
        AnimateOpacity(ring, 1, 200, from: 0);
        var pop = new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.5 };
        AnimateTransform(tick, "ScaleX", 1, 170, pop, from: 0, beginMs: 300);
        AnimateTransform(tick, "ScaleY", 1, 170, pop, from: 0, beginMs: 300);
        AnimateOpacity(tick, 1, 120, from: 0, beginMs: 300);
    }

    // --- toast: slide up from below + fade in (400ms) ---

    public static void ToastIn(UIElement el)
    {
        var t = EnsureTransform(el);
        if (!Enabled) { el.Opacity = 1; t.TranslateY = 0; return; }
        t.TranslateY = 40; el.Opacity = 0;
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        AnimateTransform(el, "TranslateY", 0, 400, ease, from: 40);
        AnimateOpacity(el, 1, 400, from: 0);
    }

    /// <summary>
    /// Counts a byte figure up from zero into <paramref name="format"/> over ~700ms. Reduce-motion jumps to the
    /// final value. <paramref name="apply"/> receives the formatted string on each frame.
    /// </summary>
    public static void CountUpBytes(DispatcherQueue queue, long targetBytes, Func<long, string> format, Action<string> apply)
    {
        if (!Enabled || targetBytes <= 0)
        {
            apply(format(Math.Max(targetBytes, 0)));
            return;
        }
        var start = DateTimeOffset.UtcNow;
        var duration = TimeSpan.FromMilliseconds(700);
        var timer = queue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(16);
        timer.Tick += (s, _) =>
        {
            double p = (DateTimeOffset.UtcNow - start) / duration;
            if (p >= 1.0)
            {
                apply(format(targetBytes));
                s.Stop();
                return;
            }
            // Ease-out so the number decelerates as it lands.
            double eased = 1 - Math.Pow(1 - p, 3);
            apply(format((long)(targetBytes * eased)));
        };
        apply(format(0));
        timer.Start();
    }

    // --- helpers ---

    private static CompositeTransform EnsureTransform(UIElement el)
    {
        if (el.RenderTransform is CompositeTransform existing) return existing;
        var t = new CompositeTransform();
        el.RenderTransform = t;
        el.RenderTransformOrigin = new Point(0.5, 0.5);
        return t;
    }

    private static void AnimateTransform(UIElement el, string property, double to, double ms,
        EasingFunctionBase ease, double? from = null, double beginMs = 0)
    {
        var transform = EnsureTransform(el);
        var anim = new DoubleAnimation
        {
            To = to,
            From = from,
            Duration = new Duration(TimeSpan.FromMilliseconds(ms)),
            EasingFunction = ease,
            BeginTime = TimeSpan.FromMilliseconds(beginMs),
            EnableDependentAnimation = true,
        };
        Storyboard.SetTarget(anim, transform);
        Storyboard.SetTargetProperty(anim, property);
        var sb = new Storyboard();
        sb.Children.Add(anim);
        sb.Begin();
    }

    private static void AnimateOpacity(UIElement el, double to, double ms, double? from = null, double beginMs = 0)
    {
        var anim = new DoubleAnimation
        {
            To = to,
            From = from,
            Duration = new Duration(TimeSpan.FromMilliseconds(ms)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut },
            BeginTime = TimeSpan.FromMilliseconds(beginMs),
            EnableDependentAnimation = true,
        };
        Storyboard.SetTarget(anim, el);
        Storyboard.SetTargetProperty(anim, "Opacity");
        var sb = new Storyboard();
        sb.Children.Add(anim);
        sb.Begin();
    }
}
