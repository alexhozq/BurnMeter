using System;
using System.Linq;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Generic;
using System.Diagnostics;
using System.Windows;
using System.Windows.Media;
using System.Windows.Controls;
using System.Windows.Media.Imaging;
using System.Windows.Input;
using System.Windows.Threading;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using Forms = System.Windows.Forms;
using G = System.Drawing;
using System.Drawing.Drawing2D;
using Brush = System.Windows.Media.Brush;
using Color = System.Windows.Media.Color;
using System.Globalization;

[assembly: System.Reflection.AssemblyTitle("BurnMeter for Windows")]
[assembly: System.Reflection.AssemblyVersion("1.1.2.0")]
namespace BM
{
    static class Program
    {
        [DllImport("kernel32.dll")]
        static extern bool SetDefaultDllDirectories(uint flags);
        [STAThread]
        static int Main(string[] args)
        {
            SetDefaultDllDirectories(0xA00);
            CultureInfo.DefaultThreadCurrentCulture = CultureInfo.InvariantCulture;
            // csc.exe without a target-framework attribute inherits legacy .NET
            // networking defaults. Configure TLS before any network initialization.
            AppContext.SetSwitch("Switch.System.Net.DontEnableSystemDefaultTlsVersions", false);
            AppContext.SetSwitch("Switch.System.Net.DontEnableSchUseStrongCrypto", false);
            System.Net.ServicePointManager.SecurityProtocol = System.Net.SecurityProtocolType.SystemDefault;
            var app = new Application
            {
                ShutdownMode = ShutdownMode.OnExplicitShutdown
            };
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
            if (args.Length > 0 && args[0] == "--test")
                return Checks.Run(args);
            if (args.Length > 0 && args[0] == "--smoke")
                return Checks.Smoke(app);
            bool first;
            using (var mutex = new Mutex(true, @"Local\BurnMeter-Windows-1", out first))
            using (var wake = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\BurnMeter-Show-1"))
            {
                if (!first)
                {
                    bool older = false;
                    foreach (var other in Process.GetProcessesByName("BurnMeter"))
                    {
                        try
                        {
                            if (other.Id != Process.GetCurrentProcess().Id && other.MainModule.FileVersionInfo.FileBuildPart < 1)
                                older = true;
                        }
                        catch { }
                        finally { other.Dispose(); }
                    }
                    if (older)
                    {
                        MessageBox.Show("旧版正在运行。请右键任务栏的火焰图标，选择“退出”，然后再次打开新版。", "BurnMeter 1.1.2");
                        return 0;
                    }
                    wake.Set();
                    return 0;
                }

                Config c;
                try
                {
                    c = Config.Load();
                }
                catch
                {
                    MessageBox.Show("配置文件损坏，未覆盖原文件。请检查 " + Path.Combine(J.Dir, "settings.json"), "BurnMeter");
                    return 1;
                }

                var w = new Meter(c);
                var handler = ThreadPool.RegisterWaitForSingleObject(wake, delegate
                {
                    app.Dispatcher.BeginInvoke(new Action(w.Open));
                }, null, -1, false);
                w.Start(args.Contains("--silent"));
                app.Run();
                handler.Unregister(null);
                return 0;
            }
        }
    }

    class State
    {
        public Quota Q;
        public bool Busy, Blocked, Stale;
        public string Note = "";
        public DateTime Tried, Retry;
    }

    partial class Meter : Window
    {
        Config cfg;
        Dictionary<string, State> states = new Dictionary<string, State>();
        State StateOf(Provider p)
        {
            State s;
            if (!states.TryGetValue(p.Id, out s))
                states[p.Id] = s = new State();
            return s;
        }

        Forms.NotifyIcon tray;
        DispatcherTimer pulse = new DispatcherTimer(), anim = new DispatcherTimer();
        List<FileSystemWatcher> watchers = new List<FileSystemWatcher>();
        Scanner appLog = new Scanner(), cliLog = new Scanner(), codexLog = new Scanner();
        Turn[] turns = new Turn[0];
        Stats stats = new Stats();
        int page, demo, frame, hold, tick, level;
        bool expanded, sleeping, scanning, reading, disposed, dark, taskDark, smoke;
        volatile bool dirty = true;
        string filter, warning = "", logWarning = "";
        DateTime down, lastHeavy, flash, rateSince, authWrite;
        bool arm85 = true, arm100 = true, seed = true;
        DateTime[] notices = new DateTime[3];
        string[] tiers =
        {
            "熄火待机",
            "巡航中",
            "加速燃烧",
            "过载预警"
        }, modes =
        {
            "关",
            "Idle",
            "Cruise",
            "Boost",
            "Overdrive"
        }, sources =
        {
            "全部",
            "App",
            "CLI"
        };
        static SolidColorBrush B(string s)
        {
            var b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(s));
            b.Freeze();
            return b;
        }

        Brush bg, card, fg, muted, dim, line, track, ink, seg, sel, orange, red, blue, field;
        Border root;
        DockPanel shell;
        ScrollViewer scroll;
        StackPanel body, header, footer;
        public Meter(Config c, bool test = false)
        {
            cfg = c;
            smoke = test;
            Title = "BurnMeter";
            WindowStyle = WindowStyle.None;
            ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = false;
            Topmost = true;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            Width = 340;
            SizeToContent = SizeToContent.Height;
            MaxHeight = 720;
            FontFamily = new FontFamily("Segoe UI, Microsoft YaHei UI");
            FontSize = 13;
            UseLayoutRounding = true;
            SnapsToDevicePixels = true;
            TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
            root = new Border
            {
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(13, 9, 13, 8),
                BorderThickness = new Thickness(1)
            };
            Content = root;
            shell = new DockPanel();
            root.Child = shell;
            header = new StackPanel();
            footer = new StackPanel();
            DockPanel.SetDock(header, Dock.Top);
            DockPanel.SetDock(footer, Dock.Bottom);
            scroll = new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Hidden,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                PanningMode = PanningMode.VerticalOnly
            };
            body = new StackPanel();
            scroll.Content = body;
            shell.Children.Add(header);
            shell.Children.Add(footer);
            shell.Children.Add(scroll);
            PreviewMouseWheel += (o, e) =>
            {
                scroll.ScrollToVerticalOffset(scroll.VerticalOffset - e.Delta * .48);
                e.Handled = true;
            };
            Deactivated += (o, e) =>
            {
                if (hold == 0 && !smoke && page < 2)
                    Hide();
            };
            Closing += (o, e) =>
            {
                if (!disposed)
                {
                    e.Cancel = true;
                    Hide();
                }
            };
            PreviewKeyDown += (o, e) =>
            {
                if (e.Key == Key.Escape)
                {
                    if (page > 1)
                        Go(page == 2 ? lastPage : 2);
                    else
                        Hide();
                    e.Handled = true;
                }

                if (Keyboard.Modifiers != ModifierKeys.Control)
                    return;
                if (e.Key == Key.R)
                {
                    Refresh();
                    e.Handled = true;
                }

                if (e.Key == Key.OemComma)
                {
                    Go(page > 1 ? lastPage : 2);
                    e.Handled = true;
                }

                if (e.Key == Key.Q)
                {
                    Quit();
                    e.Handled = true;
                }
            };
            Palette();
            StyleButtons();
        }

        int lastPage;
        static bool Dark(string name)
        {
            return Convert.ToInt32(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", name, 1)) == 0;
        }

        void Palette()
        {
            dark = cfg.Theme == 2 || (cfg.Theme == 0 && Dark("AppsUseLightTheme"));
            taskDark = Dark("SystemUsesLightTheme");
            bg = B(dark ? "#202020" : "#F5F5F5");
            card = B(dark ? "#2A2A2A" : "#ECECEC");
            fg = B(dark ? "#EBEBEB" : "#262626");
            muted = B(dark ? "#B0B0B0" : "#727272");
            dim = B(dark ? "#989898" : "#858585");
            line = B(dark ? "#404040" : "#DCDCDC");
            track = B(dark ? "#464646" : "#DADADA");
            ink = B(dark ? "#CDCDCD" : "#555555");
            seg = B(dark ? "#393939" : "#E1E1E1");
            sel = B(dark ? "#5A5A5A" : "#C8C8C8");
            field = B(dark ? "#1E1E1E" : "#FFFFFF");
            orange = B(dark ? "#FFAB46" : "#E77800");
            red = B(dark ? "#FF6661" : "#D63830");
            blue = B(dark ? "#54A9FF" : "#076BCD");
            root.Background = bg;
            root.BorderBrush = B(dark ? "#505050" : "#C9C9C9");
            Foreground = fg;
        }

        void StyleButtons()
        {
            Resources["flat"] = XamlReader.Parse(@"<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' TargetType='Button'>
  <Border CornerRadius='6' Background='{TemplateBinding Background}' Padding='{TemplateBinding Padding}'><ContentPresenter VerticalAlignment='Center' HorizontalAlignment='{TemplateBinding HorizontalContentAlignment}'/></Border>
  <ControlTemplate.Triggers><Trigger Property='IsMouseOver' Value='True'><Setter Property='Opacity' Value='.7'/></Trigger><Trigger Property='IsPressed' Value='True'><Setter Property='Opacity' Value='.45'/></Trigger><Trigger Property='IsEnabled' Value='False'><Setter Property='Opacity' Value='.4'/></Trigger></ControlTemplate.Triggers></ControlTemplate>");
        }

        public void Start(bool silent)
        {
            try
            {
                Stats.Catalog.Load();
            }
            catch
            {
                warning = "定价文件不可用，使用内置价格";
            }

            tray = new Forms.NotifyIcon
            {
                Text = "BurnMeter"
            };
            SetIcon();
            tray.Visible = true;
            var m = new Forms.ContextMenuStrip();
            m.Items.Add("打开 BurnMeter", null, (o, e) => Open());
            m.Items.Add("刷新", null, (o, e) =>
            {
                Open();
                Refresh();
            });
            m.Items.Add("设置", null, (o, e) =>
            {
                Open();
                Go(2);
            });
            m.Items.Add("-");
            m.Items.Add("退出", null, (o, e) => Quit());
            tray.ContextMenuStrip = m;
            tray.MouseClick += (o, e) =>
            {
                if (e.Button == Forms.MouseButtons.Left)
                {
                    if (IsVisible && IsActive)
                        Hide();
                    else
                        Open();
                }
            };
            SystemEvents.PowerModeChanged += Power;
            pulse.Interval = TimeSpan.FromSeconds(1);
            pulse.Tick += (o, e) => Tick();
            pulse.Start();
            anim.Tick += (o, e) =>
            {
                frame++;
                SetIcon();
            };
            Watch();
            Scan();
            if (!silent)
                Open();
        }

        void Power(object o, PowerModeChangedEventArgs e)
        {
            Dispatcher.BeginInvoke(new Action(() =>
            {
                sleeping = e.Mode == PowerModes.Suspend;
                if (sleeping)
                    anim.Stop();
                else
                {
                    dirty = true;
                    UpdateStats();
                    if (IsVisible && page == 0)
                        Poll(false);
                }
            }));
        }

        void Watch()
        {
            foreach (var w in watchers)
                w.Dispose();
            watchers.Clear();
            for (int i = 1; i <= 2; i++)
            {
                if (i == 1 ? !cfg.App : !cfg.Cli)
                    continue;
                var dir = J.Brain(i);
                if (!Directory.Exists(dir))
                    continue;
                try
                {
                    var w = new FileSystemWatcher(dir, "transcript.jsonl")
                    {
                        IncludeSubdirectories = true,
                        NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size
                    };
                    w.Changed += (o, e) => dirty = true;
                    w.Created += (o, e) => dirty = true;
                    w.Renamed += (o, e) => dirty = true;
                    w.Deleted += (o, e) => dirty = true;
                    w.Error += (o, e) => dirty = true;
                    w.EnableRaisingEvents = true;
                    watchers.Add(w);
                }
                catch
                {
                    logWarning = "日志监听受限，可手动刷新";
                }
            }
        }

        async void Scan()
        {
            if (scanning || sleeping || smoke)
                return;
            scanning = true;
            dirty = false;
            bool a = cfg.App, b = cfg.Cli;
            try
            {
                turns = await Task.Run(() =>
                {
                    if (a)
                        appLog.Scan(Scanner.Paths(J.Brain(1), 1), 1);
                    if (b)
                        cliLog.Scan(Scanner.Paths(J.Brain(2), 2), 2);
                    return appLog.Turns().Concat(cliLog.Turns()).ToArray();
                });
                logWarning = (a && appLog.Errors > 0 || b && cliLog.Errors > 0) ? "部分日志无法读取" : "";
            }
            catch
            {
                logWarning = "日志读取失败";
            }
            finally
            {
                scanning = false;
            }

            if (!disposed)
                UpdateStats();
        }

        void Tick()
        {
            if (sleeping || disposed)
                return;
            tick++;
            if (dirty)
                Scan();
            if (tick % 60 == 0)
            {
                if (watchers.Count < (cfg.App ? 1 : 0) + (cfg.Cli ? 1 : 0))
                {
                    Watch();
                    dirty = true;
                }

                if (cfg.Theme == 0 && dark != Dark("AppsUseLightTheme") && page < 2)
                {
                    Palette();
                    Render();
                }
            }

            if (IsVisible && page == 0 && tick % 3 == 0)
                Poll(false, true);
            if (IsVisible || level > 0 || tick % 30 == 0 || demo != 0)
                UpdateStats();
        }

        void UpdateStats()
        {
            var now = DateTime.Now;
            stats = Stats.Make(demo == 0 ? (IEnumerable<Turn>)turns : Stats.Demo(demo, now, cfg.Total), cfg, filter, now, demo);
            if (demo == 0 && stats.Tier < level)
            {
                if (stats.Tier != 0 && stats.Rate >= (level == 3 ? cfg.Active.Boost : cfg.Active.Cruise) * .85)
                    down = DateTime.MinValue;
                else if (down == DateTime.MinValue)
                    down = now;
                else if ((now - down).TotalSeconds >= 5)
                {
                    level = stats.Tier;
                    down = DateTime.MinValue;
                }
            }
            else
            {
                level = stats.Tier;
                down = DateTime.MinValue;
            }

            if (demo == 0 && stats.Last > lastHeavy)
            {
                if (!seed && stats.LastSize >= cfg.Active.Heavy && (now - stats.Last).TotalSeconds < 60)
                    flash = now.AddSeconds(1.2);
                lastHeavy = stats.Last;
            }

            if (demo == 0 && !scanning)
                Notify(now);
            if (tray != null)
            {
                int fps = (!SystemParameters.ClientAreaAnimation || sleeping) ? 0 : new[]
                {
                    0,
                    2,
                    6,
                    10
                }[level];
                if (fps > 0)
                {
                    var span = TimeSpan.FromMilliseconds(1000.0 / fps);
                    if (anim.Interval != span)
                        anim.Interval = span;
                    if (!anim.IsEnabled)
                        anim.Start();
                }
                else
                {
                    anim.Stop();
                    frame = 0;
                }

                SetIcon();
                string tip = "BurnMeter" + (demo != 0 ? " · 试烧" : "") + " · " + tiers[level];
                if (cfg.Display > 0)
                    tip += "\n" + J.K(stats.Rate) + " tok/min · " + J.Money(stats.Cost);
                if (cfg.Display == 2)
                    tip += "\n5h " + stats.Ratio.ToString("0%") + " · 缓存 " + stats.Hit.ToString("0%");
                tray.Text = tip.Substring(0, Math.Min(tip.Length, 63));
            }

            if (IsVisible && page == 1 && !scroll.IsMouseOver && hold == 0)
                Render();
            else if (IsVisible && page == 1 && tick % 3 == 0 && hold == 0 && !MouseOverInteractive())
                Render();
        }

        bool MouseOverInteractive()
        {
            return Mouse.DirectlyOver is FrameworkElement && ((FrameworkElement)Mouse.DirectlyOver).ToolTip != null;
        }

        void Balloon(string s)
        {
            if (tray != null)
                tray.ShowBalloonTip(6000, "BurnMeter", s, Forms.ToolTipIcon.Info);
        }

        void Notify(DateTime now)
        {
            if (seed)
            {
                seed = false;
                arm85 = stats.Ratio < .85;
                arm100 = stats.Ratio < 1;
                rateSince = DateTime.MinValue;
                return;
            }

            if (stats.Ratio < .80)
                arm85 = true;
            if (stats.Ratio < .95)
                arm100 = true;
            if (stats.Rate <= cfg.Active.Boost)
                rateSince = DateTime.MinValue;
            else if (rateSince == DateTime.MinValue)
                rateSince = now;
            int id = -1;
            if (stats.Ratio >= 1 && arm100)
            {
                arm85 = arm100 = false;
                id = 1;
            }
            else if (stats.Ratio >= .85 && arm85)
            {
                arm85 = false;
                id = 0;
            }
            else if (cfg.RateNotify && rateSince != DateTime.MinValue && (now - rateSince).TotalSeconds >= 60)
                id = 2;
            if (id >= 0 && cfg.Notify && (now - notices[id]).TotalMinutes >= 30)
            {
                notices[id] = now;
                Balloon(id == 2 ? "燃速已连续 60 秒超过 Boost 上限" : "5 小时预算已使用 " + stats.Ratio.ToString("0%"));
            }
        }

        public void Open()
        {
            if (disposed)
                return;
            Palette();
            var area = Forms.Screen.FromPoint(Forms.Cursor.Position).WorkingArea;
            var dpi = VisualTreeHelper.GetDpi(this);
            MaxHeight = Math.Max(320, Math.Min(734, area.Height / dpi.DpiScaleY - 18));
            Render();
            Show();
            UpdateLayout();
            dpi = VisualTreeHelper.GetDpi(this);
            Left = area.Right / dpi.DpiScaleX - ActualWidth - 9;
            Top = area.Bottom / dpi.DpiScaleY - ActualHeight - 9;
            Activate();
            Focus();
            if (page == 0)
                Poll(false);
        }

        void Quit()
        {
            if (disposed)
                return;
            disposed = true;
            pulse.Stop();
            anim.Stop();
            SystemEvents.PowerModeChanged -= Power;
            foreach (var w in watchers)
                w.Dispose();
            if (tray != null)
            {
                tray.Visible = false;
                tray.Dispose();
            }

            foreach (var item in icons.Values)
                item.Dispose();
            Close();
            Application.Current.Shutdown();
        }

        void Go(int target)
        {
            if (page < 2 && target >= 2)
                lastPage = page;
            page = target;
            scroll.ScrollToTop();
            Render();
            if (target == 0 && IsVisible)
                Poll(false);
            if (target == 1)
                UpdateStats();
        }

        void Refresh()
        {
            if (page == 0)
                Poll(true);
            else if (page == 1)
            {
                Watch();
                dirty = true;
                Scan();
                UpdateStats();
            }
            else if (page == 2)
                ReloadPrices();
        }

        void Poll(bool force, bool timer = false)
        {
            if (sleeping || smoke || !IsVisible || page != 0)
                return;
            foreach (var p in cfg.Providers.Where(x => x.On))
            {
                var s = StateOf(p);
                double elapsed = (DateTime.Now - s.Tried).TotalSeconds;
                if (p.Id == "cx")
                    ReadLocal(p, s);
                if (s.Busy || DateTime.Now < s.Retry || (!force && (s.Blocked || (timer && !(s.Q != null && s.Q.Expired)) || elapsed < (s.Q != null && s.Q.Expired ? 15 : 60))))
                    continue;
                Fetch(p, s);
            }

            Render();
        }

        async void ReadLocal(Provider p, State s)
        {
            if (reading)
                return;
            reading = true;
            var path = p.Logs == "" ? J.Sessions : p.Logs;
            try
            {
                var write = File.GetLastWriteTimeUtc(Path.Combine(J.CodexHome, "auth.json"));
                if (authWrite != default(DateTime) && write != authWrite)
                {
                    s.Q = null;
                    s.Tried = DateTime.MinValue;
                }

                authWrite = write;
                var q = await Task.Run(() => codexLog.Latest(path));
                if (q != null && q.At.ToUniversalTime() < write && q.Expired && s.Q == null)
                    s.Stale = true;
                if (q != null && (s.Q == null || q.At > s.Q.At) && q.At.ToUniversalTime() >= write)
                {
                    s.Q = q;
                    if (!s.Busy && page == 0 && IsVisible)
                        Render();
                }
            }
            catch
            {
                if (s.Q == null && s.Note == "")
                    s.Note = "本地日志读取失败";
            }
            finally
            {
                reading = false;
            }
        }

        async void Fetch(Provider p, State s)
        {
            s.Busy = true;
            s.Tried = DateTime.Now;
            s.Note = "";
            s.Blocked = false;
            try
            {
                s.Q = await Task.Run(() => p.Remote ? Providers.Web(p) : Providers.Run(p));
            }
            catch (Exception ex)
            {
                s.Note = Providers.Error(ex);
                var e = ex.GetBaseException() as QueryError;
                if (e != null)
                {
                    if (e.Code == 401 || e.Code == 403)
                    {
                        s.Q = null;
                        s.Blocked = true;
                    }

                    if (e.Delay > 0)
                        s.Retry = DateTime.Now.AddSeconds(e.Delay);
                }
            }
            finally
            {
                s.Busy = false;
                if (page == 0 && IsVisible && !disposed)
                    Render();
            }
        }

        [DllImport("user32.dll")]
        static extern bool DestroyIcon(IntPtr h);
        Dictionary<int, G.Icon> icons = new Dictionary<int, G.Icon>();
        int previous = -1;
        void SetIcon()
        {
            bool hot = stats.Ratio >= .85, heavy = DateTime.Now < flash && SystemParameters.ClientAreaAnimation;
            int f = frame % new[]
            {
                1,
                4,
                12,
                8
            }[level], key = level * 100 + f + (hot ? 1000 : 0) + (taskDark ? 2000 : 0) + (heavy ? 4000 : 0);
            if (previous == key)
                return;
            previous = key;
            G.Icon icon;
            if (!icons.TryGetValue(key, out icon))
                icons[key] = icon = Fire(level, f, taskDark, hot, heavy);
            tray.Icon = icon;
        }

        public static G.Icon Fire(int tier, int frame, bool darkTask, bool hot, bool heavy)
        {
            using (var bmp = new G.Bitmap(64, 64))
            using (var g = G.Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                double angle = frame * 2 * Math.PI / new[]
                {
                    1,
                    4,
                    12,
                    8
                }[tier];
                float x = 32 + (float)Math.Sin(angle) * (tier + 1) * 1.35f, y = 4 + (float)Math.Cos(angle) * tier;
                if (heavy)
                {
                    g.TranslateTransform(-3, -4);
                    g.ScaleTransform(1.1f, 1.09f);
                }

                using (var path = new GraphicsPath())
                {
                    if (tier == 0)
                    {
                        path.AddBezier(32, 6, 27, 15, 13, 30, 13, 41);
                        path.AddBezier(13, 41, 13, 65, 51, 65, 51, 41);
                        path.AddBezier(51, 41, 51, 30, 37, 15, 32, 6);
                    }
                    else
                    {
                        path.AddBezier(x, y, 34, 18, 11, 25, 11, 41);
                        path.AddBezier(11, 41, 11, 65, 53, 65, 53, 39);
                        path.AddBezier(53, 39, 53, 31, 51, 26, 47, 21);
                        path.AddBezier(47, 21, 48, 28, 44, 31, 42, 32);
                        path.AddBezier(42, 32, 46, 22, x + 7, y + 4, x, y);
                    }

                    var color = tier == 0 ? (darkTask ? G.Color.Gainsboro : G.Color.DimGray) : tier == 1 ? G.Color.FromArgb(241, 156, 42) : tier == 2 ? G.Color.FromArgb(235, 95, 8) : G.Color.FromArgb(237, 54, 39);
                    using (var b = new G.SolidBrush(color))
                        g.FillPath(b, path);
                    using (var pen = new G.Pen(darkTask ? G.Color.White : G.Color.FromArgb(85, 48, 25), 2))
                        g.DrawPath(pen, path);
                    if (tier > 0)
                    {
                        using (var inner = new GraphicsPath())
                        {
                            inner.AddBezier(32, 29, 30, 35, 21, 41, 23, 49);
                            inner.AddBezier(23, 49, 24, 60, 43, 59, 42, 47);
                            inner.AddBezier(42, 47, 41, 41, 36, 34, 32, 29);
                            g.FillPath(G.Brushes.LemonChiffon, inner);
                        }
                    }

                    if (hot)
                        g.FillEllipse(G.Brushes.Red, 43, 3, 18, 18);
                }

                IntPtr h = bmp.GetHicon();
                try
                {
                    using (var tmp = G.Icon.FromHandle(h))
                        return (G.Icon)tmp.Clone();
                }
                finally
                {
                    DestroyIcon(h);
                }
            }
        }
    }
}
