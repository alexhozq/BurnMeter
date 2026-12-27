using System.Windows.Media.Imaging;
using System;
using System.Linq;
using System.Windows;
using System.Windows.Media;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Shapes;
using System.Windows.Threading;
using System.Collections.Generic;
using System.Windows.Media.Effects;

namespace BM
{
    partial class Meter
    {
        TextBlock T(string s, double size = 12, Brush color = null, bool bold = false)
        {
            return new TextBlock
            {
                Text = s,
                FontSize = size,
                Foreground = color ?? fg,
                FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
                VerticalAlignment = VerticalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis
            };
        }

        TextBlock Wrap(string s, Brush color = null, double size = 11.5)
        {
            var t = T(s, size, color ?? muted);
            t.TextWrapping = TextWrapping.Wrap;
            t.TextTrimming = TextTrimming.None;
            return t;
        }

        Button Btn(object content, Action act, Brush color = null, Brush back = null, double pad = 7)
        {
            var b = new Button
            {
                Content = content,
                Foreground = color ?? fg,
                FontWeight = FontWeights.SemiBold,
                FontSize = 12.5,
                Background = back ?? Brushes.Transparent,
                Padding = new Thickness(pad, 3, pad, 3),
                Template = (ControlTemplate)Resources["flat"],
                Cursor = Cursors.Hand,
                VerticalContentAlignment = VerticalAlignment.Center
            };
            b.Click += (o, e) =>
            {
                act();
                e.Handled = true;
            };
            return b;
        }

        Button Symbol(string glyph, string tip, Action act)
        {
            var b = Btn(glyph, act, muted, null, 5);
            b.FontFamily = new FontFamily("Segoe MDL2 Assets");
            b.FontSize = 14;
            b.Width = 28;
            b.Height = 28;
            b.ToolTip = tip;
            return b;
        }

        static U Gap<U>(U child, double top = 0, double bottom = 0, double left = 0, double right = 0)
            where U : FrameworkElement
        {
            child.Margin = new Thickness(left, top, right, bottom);
            return child;
        }

        Grid Row(FrameworkElement left, FrameworkElement right, double h = 26)
        {
            var row = new Grid
            {
                MinHeight = h
            };
            row.ColumnDefinitions.Add(new ColumnDefinition());
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(right, 1);
            row.Children.Add(left);
            row.Children.Add(right);
            return row;
        }

        StackPanel Horiz(params UIElement[] elements)
        {
            var s = new StackPanel
            {
                Orientation = Orientation.Horizontal
            };
            foreach (var e in elements)
                s.Children.Add(e);
            return s;
        }

        StackPanel Box(double top = 0, double bottom = 0)
        {
            var s = new StackPanel();
            body.Children.Add(Gap(new Border { Background = card, BorderBrush = dark ? B("#353535") : B("#E6E6E6"), BorderThickness = new Thickness(1), Padding = new Thickness(11, 8, 11, 9), CornerRadius = new CornerRadius(11), Child = s }, top, bottom));
            return s;
        }

        Border Rule(double y = 6)
        {
            return Gap(new Border { Height = 1, Background = line }, y, y);
        }

        void TitleRow(string title, string right = "")
        {
            body.Children.Add(Gap(Row(T(title, 12, muted, true), T(right, 12, muted), 23), 9, 1, 4, 4));
        }

        Grid Bar(double portion, Brush fill, double h = 4, bool mark = false)
        {
            var grid = new Grid
            {
                Height = h,
                Background = Brushes.Transparent
            };
            double r = Math.Max(0, Math.Min(1, portion));
            grid.Children.Add(new Border { Background = track, CornerRadius = new CornerRadius(h / 2) });
            var front = new Border
            {
                Background = fill,
                CornerRadius = new CornerRadius(h / 2),
                HorizontalAlignment = HorizontalAlignment.Left
            };
            grid.Children.Add(front);
            var pin = new Border
            {
                Width = 1,
                HorizontalAlignment = HorizontalAlignment.Left,
                Background = muted,
                Visibility = mark ? Visibility.Visible : Visibility.Collapsed
            };
            grid.Children.Add(pin);
            grid.SizeChanged += (o, e) =>
            {
                front.Width = r * grid.ActualWidth;
                if (mark)
                    pin.Margin = new Thickness(.85 * grid.ActualWidth, 0, 0, 0);
            };
            return grid;
        }

        Border Segments(string[] list, int index, Action<int> choose, double width)
        {
            var g = new UniformGrid
            {
                Columns = list.Length
            };
            for (int i = 0; i < list.Length; i++)
            {
                int j = i;
                var b = Btn(list[i], () => choose(j), fg, i == index ? sel : seg);
                b.FontSize = 12.5;
                g.Children.Add(b);
            }

            return new Border
            {
                Child = g,
                CornerRadius = new CornerRadius(6),
                Background = seg,
                Width = width,
                HorizontalAlignment = HorizontalAlignment.Left
            };
        }

        Button Picker(string[] labels, int index, Action<int> choose, string prefix = "", Brush color = null, Brush back = null)
        {
            var b = Btn(prefix + labels[index] + "  ⌄", () =>
            {
            }, color, back);
            b.Click += (o, e) =>
            {
                var menu = new ContextMenu
                {
                    PlacementTarget = b,
                    Placement = PlacementMode.Bottom,
                    Background = bg,
                    Foreground = fg,
                    FontFamily = FontFamily
                };
                hold++;
                menu.Closed += (s, a) => hold--;
                for (int i = 0; i < labels.Length; i++)
                {
                    int j = i;
                    var item = new MenuItem
                    {
                        Header = labels[i],
                        IsChecked = index == j,
                        Foreground = fg,
                        Background = bg
                    };
                    item.Click += (s, a) =>
                    {
                        b.Content = prefix + labels[j] + "  ⌄";
                        index = j;
                        choose(j);
                    };
                    menu.Items.Add(item);
                }

                menu.IsOpen = true;
            };
            return b;
        }

        bool painting;
        void Render()
        {
            if (painting)
                return;
            painting = true;
            try
            {
                header.Children.Clear();
                body.Children.Clear();
                footer.Children.Clear();
                if (page <= 1)
                {
                    var icon = new Image
                    {
                        Width = 14,
                        Height = 14
                    };
                    using (var f = Fire(level, 0, dark, stats.Ratio >= .85, false))
                    {
                        icon.Source = Imaging.CreateBitmapSourceFromHIcon(f.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
                    }

                    var title = Horiz(icon, Gap(T("BurnMeter", 15, fg, true), 0, 0, 4));
                    title.MouseLeftButtonDown += (o, e) =>
                    {
                        if (e.LeftButton == MouseButtonState.Pressed && IsVisible)
                            DragMove();
                    };
                    header.Children.Add(Row(title, Horiz(Symbol("\uE72C", "刷新  Ctrl+R", Refresh), Symbol("\uE713", "设置  Ctrl+,", () => Go(2))), 30));
                    header.Children.Add(Gap(Segments(new[] { "剩余额度", "消耗统计" }, page, Go, 146), 8, 3));
                    if (page == 0)
                        QuotaView();
                    else
                        StatsView();
                }
                else
                {
                    var bar = new Grid
                    {
                        Height = 32
                    };
                    var back = Btn("‹  返回", () => Go(page == 2 ? lastPage : 2), muted, null, 1);
                    back.HorizontalAlignment = HorizontalAlignment.Left;
                    bar.Children.Add(back);
                    var title = T(page == 2 ? "设置" : page == 4 ? "模型定价" : editingTitle, 14, fg, true);
                    title.HorizontalAlignment = HorizontalAlignment.Center;
                    title.MaxWidth = 184;
                    bar.Children.Add(title);
                    var close = Symbol("\uE711", "收起", () => Hide());
                    close.HorizontalAlignment = HorizontalAlignment.Right;
                    bar.Children.Add(close);
                    header.Children.Add(Gap(bar, 0, 5));
                    if (page == 2)
                        Settings();
                    else if (page == 3)
                        Details();
                    else
                        Prices();
                }

                if (warning != "" && page != 3)
                    footer.Children.Add(Gap(Wrap(warning, orange), 5));
                if (!smoke && IsVisible)
                {
                    var area = System.Windows.Forms.Screen.FromHandle(new WindowInteropHelper(this).Handle).WorkingArea;
                    var dpi = VisualTreeHelper.GetDpi(this);
                    double bottom = Top + ActualHeight;
                    UpdateLayout();
                    Top = Math.Max(area.Top / dpi.DpiScaleY + 6, Math.Min(area.Bottom / dpi.DpiScaleY - 8, bottom) - ActualHeight);
                }
            }
            finally
            {
                painting = false;
            }
        }

        void WindowLine(StackPanel box, Quota q, string key, string name)
        {
            var s = q.Get(key);
            Brush color = s.Expired || s.Left < 0 ? dim : s.Left == 0 ? red : s.Left < 20 ? orange : fg;
            var title = T(name, 12.5, fg, false);
            title.Width = 64;
            var row = Row(Horiz(title, T(s.TimeLeft, 12, muted)), T(s.Label, 13.5, color, true), 25);
            if (s.Reset != DateTime.MinValue)
                row.ToolTip = "重置时间  " + s.Reset.ToString("yyyy-MM-dd HH:mm:ss");
            box.Children.Add(row);
            box.Children.Add(Gap(Bar(s.Expired ? 0 : s.Left / 100, s.Left < 20 ? orange : ink), 0, 3));
        }

        void QuotaView()
        {
            foreach (var p in cfg.Providers.Where(a => a.On))
            {
                var s = StateOf(p);
                var q = s.Q;
                TitleRow(p.Name, q == null ? (p.Remote ? "API" : "") : q.Plan);
                var box = Box();
                if (q == null)
                {
                    var label = T(s.Busy ? "正在读取…" : s.Note == "" ? "等待更新" : s.Note, 12, muted);
                    label.ToolTip = label.Text;
                    box.Children.Add(Row(label, Btn("设置  ›", () => Edit(p), blue, null, 1)));
                    if (p.Id == "ag" && !s.Busy && s.Note != "" && Providers.Binary(p) != null)
                    {
                        label.TextWrapping = TextWrapping.Wrap;
                        label.TextTrimming = TextTrimming.None;
                        if (s.Note.Contains("登录") || loginBusy)
                            box.Children.Add(Gap(Btn(loginBusy ? "等待 Google 登录…" : "登录 Antigravity", () => LoginAg(p, null), blue, seg), 6));
                    }
                    if (s.Stale && !s.Busy)
                        box.Children.Add(Wrap("本地记录已过期，且早于最近一次登录文件更新。", dim, 11));
                }
                else
                {
                    if (p.Id == "ag")
                    {
                        box.Children.Add(T("Gemini Models", 13, fg, true));
                        WindowLine(box, q, "gemini-weekly", "每周");
                        WindowLine(box, q, "gemini-5h", "5 小时");
                        box.Children.Add(Rule());
                        box.Children.Add(T("Claude and GPT models", 13, fg, true));
                        WindowLine(box, q, "3p-weekly", "每周");
                        WindowLine(box, q, "3p-5h", "5 小时");
                    }
                    else if (p.Id == "cx")
                    {
                        if (!q.Parts.ContainsKey("43200") || q.Parts.ContainsKey("300"))
                            WindowLine(box, q, "300", "5 小时");
                        if (!q.Parts.ContainsKey("43200") || q.Parts.ContainsKey("10080"))
                            WindowLine(box, q, "10080", "每周");
                        if (q.Parts.ContainsKey("43200"))
                            WindowLine(box, q, "43200", "30 天");
                        box.Children.Add(Rule(5));
                        box.Children.Add(Row(T("额外额度", 12.5, fg, false), T(q.Extra, 13, muted), 20));
                    }
                    else
                    {
                        foreach (var a in q.Money)
                        {
                            if (a != q.Money[0])
                                box.Children.Add(Rule());
                            box.Children.Add(Row(T("可用余额", 12.5, fg, false), T(a.ValueLabel(a.Value), 14, a.Value <= 0 ? red : fg, true), 21));
                            if (!p.Custom)
                            {
                                box.Children.Add(T("充值 " + a.ValueLabel(a.Top) + " · 赠送 " + a.ValueLabel(a.Gift), 11.5, muted));
                                box.Children.Add(Rule());
                                string note;
                                string approx = a.Estimate(p, out note);
                                box.Children.Add(Row(T("约合可用", 12, muted), T(approx, 12, muted), 21));
                                box.Children.Add(T(note, 11, dim));
                            }
                        }
                    }

                    string stamp = (s.Note == "" ? "更新于 " : "上次记录 ") + q.At.ToString(q.At.Date == DateTime.Today ? "HH:mm" : "MM-dd HH:mm") + (s.Busy ? " · 刷新中" : s.Note != "" ? " · 离线" : "");
                    if (q.Expired && !s.Busy)
                        stamp += " · 窗口已过期";
                    var time = T(stamp, 11, dim);
                    time.ToolTip = q.Via + " · " + q.At.ToString("yyyy-MM-dd HH:mm:ss") + " " + s.Note;
                    body.Children.Add(Gap(time, 4, 0, 4));
                }
            }

            if (!cfg.Providers.Any(a => a.On))
                Box(12).Children.Add(Btn("所有渠道已关闭，前往设置  ›", () => Go(2), blue));
            body.Children.Add(new Border { Height = 5 });
        }

        void Demo(int value)
        {
            demo = value;
            filter = null;
            level = 0;
            seed = true;
            UpdateStats();
            Render();
        }

        void StatsView()
        {
            var s = stats;
            Brush hot = level == 3 ? red : level == 2 ? orange : fg;
            if (demo > 0)
                body.Children.Add(Gap(new Border { CornerRadius = new CornerRadius(9), Padding = new Thickness(12, 1, 8, 1), Background = card, Child = Row(T("模拟试烧 · " + modes[demo], 12.5, hot, true), Btn("退出", () => Demo(0), blue)) }, 9));
            var summary = Box(10);
            var l = new StackPanel();
            var rate = T(J.K(s.Rate), 27, fg, true);
            var unit = T("tok/min", 11.5, muted);
            unit.VerticalAlignment = VerticalAlignment.Bottom;
            l.Children.Add(Horiz(rate, Gap(unit, 0, 5, 4)));
            l.Children.Add(T("5m 均 " + J.K(s.Avg) + "/m · " + J.Money(s.Hourly) + "/hr", 11.8, muted));
            var r = new StackPanel
            {
                VerticalAlignment = VerticalAlignment.Bottom,
                HorizontalAlignment = HorizontalAlignment.Right
            };
            var text = T("今日预估", 11.5, muted);
            text.HorizontalAlignment = HorizontalAlignment.Right;
            r.Children.Add(text);
            r.Children.Add(T(J.Money(s.Cost), 17, fg, true));
            r.ToolTip = "按参考 API 单价估算，不代表实际扣费";
            summary.Children.Add(Row(l, r));
            summary.Children.Add(Rule(8));
            summary.Children.Add(Row(T(tiers[level] + " · " + (cfg.Total ? "总吞吐" : "净新增"), 11.4, muted, true), T("缓存命中 " + s.Hit.ToString("0%") + " · 省 " + J.Money(s.Saved), 11.4, muted), 16));
            var box = Box(11);
            var legend = T("峰值 " + J.K(s.Chart.Max()) + "/m", 11, dim);
            box.Children.Add(Row(T(filter == null ? "近 60 分钟燃速" : Pricing.Label(filter), 11.8, muted, true), legend, 20));
            var graph = new Canvas
            {
                Height = 76,
                Background = Brushes.Transparent,
                ClipToBounds = true
            };
            box.Children.Add(Gap(graph, 5, 0));
            var marker = new Line
            {
                Stroke = muted,
                Y1 = 0,
                Y2 = 76,
                Visibility = Visibility.Hidden
            };
            bool chartHover = false;
            graph.SizeChanged += (o, e) =>
            {
                double w = graph.ActualWidth, h = 73, max = Math.Max(1, s.Chart.Max());
                var pts = new PointCollection();
                for (int i = 0; i < 60; i++)
                    pts.Add(new Point(i * w / 59, h - s.Chart[i] / max * 70));
                graph.Children.Clear();
                var poly = new Polygon
                {
                    Points = pts.Clone(),
                    Fill = new LinearGradientBrush(((SolidColorBrush)ink).Color, Colors.Transparent, 90),
                    Opacity = .16
                };
                poly.Points.Add(new Point(w, h));
                poly.Points.Add(new Point(0, h));
                graph.Children.Add(poly);
                graph.Children.Add(new Line { X2 = w, Y1 = 38, Y2 = 38, Stroke = dim, StrokeDashArray = new DoubleCollection { 2, 3 } });
                graph.Children.Add(new Polyline { Stroke = ink, StrokeThickness = 1.7, Points = pts, StrokeLineJoin = PenLineJoin.Round });
                graph.Children.Add(marker);
            };
            graph.MouseMove += (o, e) =>
            {
                if (!chartHover)
                {
                    hold++;
                    chartHover = true;
                }

                int i = Math.Max(0, Math.Min(59, (int)Math.Round(e.GetPosition(graph).X * 59 / graph.ActualWidth)));
                marker.X1 = marker.X2 = i * graph.ActualWidth / 59;
                marker.Visibility = Visibility.Visible;
                legend.Text = DateTime.Now.AddMinutes(i - 59).ToString("HH:mm") + "  " + J.K(s.Chart[i]) + " tok";
            };
            graph.MouseLeave += (o, e) =>
            {
                if (chartHover)
                {
                    hold--;
                    chartHover = false;
                }

                marker.Visibility = Visibility.Hidden;
                legend.Text = "峰值 " + J.K(s.Chart.Max()) + "/m";
            };
            var axis = new Grid();
            foreach (var al in new[]
            {
                HorizontalAlignment.Left,
                HorizontalAlignment.Center,
                HorizontalAlignment.Right
            }

            )
            {
                var v = T(al == HorizontalAlignment.Left ? "−60m" : al == HorizontalAlignment.Center ? "−30m" : "现在", 10.5, dim);
                v.HorizontalAlignment = al;
                axis.Children.Add(v);
            }

            box.Children.Add(axis);
            box.Children.Add(Rule(7));
            box.Children.Add(Row(T("5h 窗口", 12, muted, true), T(s.Ratio.ToString("0%") + " · " + J.K(s.Used) + " / " + J.K(cfg.Active.Budget), 12, fg, true), 20));
            box.Children.Add(Gap(Bar(s.Ratio, s.Ratio >= 1 ? red : s.Ratio >= .8 ? orange : ink, 5, true), 3, 2));
            TitleRow("今日模型分布", "7d " + J.K(s.Week) + " · " + J.Money(s.WeekCost));
            var list = Box();
            if (s.Rows.Count == 0)
                list.Children.Add(Wrap(cfg.App || cfg.Cli ? "今天还没有 Antigravity 用量记录。" : "App 和 CLI 日志监听均已关闭。"));
            foreach (var m in s.Rows.Take(expanded ? s.Rows.Count : 4))
            {
                if (m != s.Rows.First())
                    list.Children.Add(Rule(3));
                double share = m.Tokens / Math.Max(1, s.Today);
                var sub = new StackPanel();
                var name = T(Pricing.Label(m.Model), 12.3, filter == m.Model ? blue : fg);
                var values = Horiz(T(J.K(m.Tokens), 11.7), Gap(T(J.Money(m.Cost), 11.6, muted), 0, 0, 14), Gap(T(share.ToString("0%"), 11.6, dim), 0, 0, 13));
                sub.Children.Add(Row(name, Gap(values, 0, 0, 8), 24));
                sub.Children.Add(Gap(Bar(share, filter == m.Model ? blue : ink, 2), 0, 3));
                var btn = Btn(sub, () =>
                {
                    filter = filter == m.Model ? null : m.Model;
                    UpdateStats();
                    Render();
                }, fg, null, 0);
                btn.Padding = new Thickness(0);
                btn.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                btn.ToolTip = m.Model + (m.Fallback ? " · 使用默认估价" : "") + " · 点击筛选趋势";
                list.Children.Add(btn);
            }

            if (s.Rows.Count > 4)
                list.Children.Add(Btn(expanded ? "收起  ▴" : "显示其余 " + (s.Rows.Count - 4) + " 个模型  ▾", () =>
                {
                    expanded = !expanded;
                    Render();
                }, muted));
            footer.Children.Add(Gap(Row(T(demo == 0 ? (s.Last == DateTime.MinValue ? "等待本地日志" : "最近 " + s.Last.ToString("MM-dd HH:mm")) : "Demo · " + modes[demo], 11, dim), T(demo > 0 ? "模拟数据" : logWarning != "" ? logWarning : "本地被动监听", 11, dim), 18), 8));
            footer.Children.Add(Row(Horiz(Picker(sources, cfg.Source, i =>
            {
                cfg.Source = i;
                filter = null;
                seed = true;
                Save();
                UpdateStats();
                Render();
            }, "来源: ", muted), Gap(Picker(modes, demo, Demo, "试烧: ", demo > 0 ? hot : muted), 0, 0, 6)), Symbol("\uE7E8", "退出  Ctrl+Q", Quit)));
        }
    }
}
