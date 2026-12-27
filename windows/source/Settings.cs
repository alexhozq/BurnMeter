using System;
using System.IO;
using System.Linq;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;
using System.Diagnostics;
using System.Collections.Generic;
using Microsoft.Win32;

namespace BM
{
    partial class Meter
    {
        Provider editing;
        string editingTitle;
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        bool Save()
        {
            if (smoke)
                return true;
            try
            {
                cfg.Save();
                return true;
            }
            catch
            {
                MessageBox.Show("无法保存，请检查应用数据目录的访问权限。", "BurnMeter");
                return false;
            }
        }

        void ReloadPrices()
        {
            try
            {
                Stats.Catalog.Load();
                warning = "";
            }
            catch
            {
                warning = "定价文件有误，保留之前的价格";
            }

            Render();
        }

        TextBox Input(string value, string tip = "")
        {
            var t = new TextBox
            {
                Text = value,
                Foreground = fg,
                Background = field,
                BorderThickness = new Thickness(0),
                CaretBrush = fg,
                VerticalContentAlignment = VerticalAlignment.Center,
                Padding = new Thickness(3, 0, 3, 0),
                FontSize = 12.5,
                MinWidth = 32,
                Height = 24,
                MaxLength = 1024
            };
            if (tip != "")
                t.ToolTip = tip;
            return t;
        }

        Border WrapInput(Control c)
        {
            var host = new Grid();
            host.Children.Add(c);
            if (c.Tag is string)
            {
                var label = Gap(T((string)c.Tag, 12, dim), 0, 0, 4);
                label.IsHitTestVisible = false;
                host.Children.Add(label);
                Action toggle = () =>
                {
                    bool blank = c is TextBox ? ((TextBox)c).Text.Length == 0 : ((PasswordBox)c).SecurePassword.Length == 0;
                    label.Visibility = blank && !c.IsKeyboardFocused ? Visibility.Visible : Visibility.Collapsed;
                };
                c.GotKeyboardFocus += (o, e) => toggle();
                c.LostKeyboardFocus += (o, e) => toggle();
                if (c is TextBox)
                    ((TextBox)c).TextChanged += (o, e) => toggle();
                else
                    ((PasswordBox)c).PasswordChanged += (o, e) => toggle();
                toggle();
            }

            return new Border
            {
                Background = field,
                BorderBrush = line,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(5),
                Padding = new Thickness(3, 0, 3, 0),
                Child = host
            };
        }

        CheckBox Check(string label, bool value, Action<bool> act)
        {
            var ch = new CheckBox
            {
                Content = label,
                IsChecked = value,
                Foreground = fg,
                FontSize = 12.5,
                MinHeight = 24,
                VerticalContentAlignment = VerticalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Padding = new Thickness(3, 0, 1, 0)
            };
            ch.Click += (o, e) => act(ch.IsChecked == true);
            return ch;
        }

        void Settings()
        {
            TitleRow("通用与显示");
            var box = Box();
            box.Children.Add(Row(T("托盘悬停显示", 12.5), Picker(new[] { "极简", "燃速与费用", "燃速、费用与预算" }, cfg.Display, i =>
            {
                cfg.Display = i;
                Save();
            }, "", fg, seg), 29));
            box.Children.Add(Row(T("外观", 12.5), Picker(new[] { "跟随系统", "浅色", "深色" }, cfg.Theme, i =>
            {
                cfg.Theme = i;
                Save();
                Palette();
                Render();
            }, "", fg, seg), 30));
            box.Children.Add(Rule(4));
            bool startup = Registry.GetValue(@"HKEY_CURRENT_USER\" + RunKey, "BurnMeter", null) != null;
            box.Children.Add(Check("开机自动启动", startup, v =>
            {
                try
                {
                    using (var rk = Registry.CurrentUser.CreateSubKey(RunKey))
                    {
                        if (v)
                            rk.SetValue("BurnMeter", "\"" + Process.GetCurrentProcess().MainModule.FileName + "\" --silent");
                        else
                            rk.DeleteValue("BurnMeter", false);
                    }
                }
                catch
                {
                    warning = "无法修改开机启动项";
                    Render();
                }
            }));
            box.Children.Add(Row(Check("5h 预算越线通知", cfg.Notify, v =>
            {
                cfg.Notify = v;
                Save();
            }), Btn("测试通知", () => Balloon("测试通知 · 预算已使用 " + stats.Ratio.ToString("0%")), blue)));
            box.Children.Add(Check("持续高燃速通知", cfg.RateNotify, v =>
            {
                cfg.RateNotify = v;
                if (v)
                    cfg.Notify = true;
                Save();
                Render();
            }));
            body.Children.Add(Gap(Row(T("口径与阈值", 12, muted, true), Btn("重置当前预设", () =>
            {
                if (cfg.Total)
                    cfg.Throughput = Preset.Default(true);
                else
                    cfg.Net = Preset.Default(false);
                seed = true;
                Save();
                Render();
            }, muted, null, 2)), 10, 1, 4, 4));
            box = Box();
            var p = cfg.Active;
            box.Children.Add(Segments(new[] { "净新增 (Net)", "总吞吐 (Total)" }, cfg.Total ? 1 : 0, i =>
            {
                cfg.Total = i == 1;
                seed = true;
                Save();
                UpdateStats();
                Render();
            }, 205));
            var budget = Input(p.Budget.ToString("N0"));
            budget.TextAlignment = TextAlignment.Right;
            budget.Width = 110;
            box.Children.Add(Gap(Row(T("5h 预算", 12.5, fg, true), WrapInput(budget)), 8));
            var presets = Horiz();
            foreach (int num in cfg.Total ? new[]
            {
                15,
                35,
                50
            }

            : new[]
            {
                2,
                5,
                10
            }

            )
                presets.Children.Add(Gap(Btn(num + "M", () =>
                {
                    budget.Text = (num * 1000000).ToString("N0");
                }, fg, seg), 0, 0, 5));
            box.Children.Add(Gap(Row(T("快捷预设", 11, dim), presets), 4));
            box.Children.Add(Rule());
            var grid = new UniformGrid
            {
                Columns = 3
            };
            var boxes = new[]
            {
                budget,
                Input(p.Cruise.ToString("N0")),
                Input(p.Boost.ToString("N0")),
                Input(p.Heavy.ToString("N0"))
            };
            for (int i = 1; i < 4; i++)
            {
                var st = new StackPanel();
                st.Children.Add(Gap(T(new[] { "", "Cruise 上限", "Boost 上限", "Heavy Turn" }[i], 11, muted), 0, 3));
                boxes[i].TextAlignment = TextAlignment.Right;
                st.Children.Add(WrapInput(boxes[i]));
                grid.Children.Add(Gap(st, 0, 0, i == 1 ? 0 : 4, i == 3 ? 0 : 4));
            }

            box.Children.Add(grid);
            var hint = Wrap(cfg.Total ? "总吞吐包括缓存读取，阈值单独保存。" : "净新增仅计 input + output，阈值单独保存。", dim, 11);
            box.Children.Add(Gap(hint, 6));
            foreach (var t in boxes)
                t.TextChanged += (o, e) =>
                {
                    int[] vals = new int[4];
                    for (int j = 0; j < 4; j++)
                    {
                        if (!int.TryParse(boxes[j].Text.Replace(",", "").Trim(), out vals[j]) || vals[j] < 1)
                        {
                            hint.Text = "请输入正整数，当前改动未保存";
                            hint.Foreground = orange;
                            return;
                        }
                    }

                    if (vals[2] <= vals[1])
                    {
                        hint.Text = "Boost 上限需高于 Cruise 上限";
                        hint.Foreground = orange;
                        return;
                    }

                    p.Budget = vals[0];
                    p.Cruise = vals[1];
                    p.Boost = vals[2];
                    p.Heavy = vals[3];
                    seed = true;
                    if (Save())
                    {
                        hint.Text = "阈值已保存";
                        hint.Foreground = dim;
                    }
                };
            TitleRow("数据源与定价");
            box = Box();
            box.Children.Add(Horiz(Check("App 日志", cfg.App, v =>
            {
                cfg.App = v;
                SourceChanged();
            }), Gap(Check("CLI 日志", cfg.Cli, v =>
            {
                cfg.Cli = v;
                SourceChanged();
            }), 0, 0, 16)));
            box.Children.Add(Rule(4));
            box.Children.Add(Row(Horiz(Btn("编辑模型定价…", () => Go(4), fg, seg), Gap(Btn("打开 pricing.json", () =>
            {
                try
                {
                    Process.Start(Path.Combine(Environment.SystemDirectory, "notepad.exe"), "\"" + Path.Combine(J.Dir, "pricing.json") + "\"");
                }
                catch
                {
                    warning = "无法打开记事本";
                    Render();
                }
            }, fg, seg), 0, 0, 5)), Symbol("\uE72C", "重新加载定价", ReloadPrices)));
            TitleRow("额度与余额接口");
            box = Box();
            foreach (var prov in cfg.Providers)
            {
                string summary = !prov.On ? "已停用" : prov.Id == "ag" ? (prov.Bin == "" ? (Antigravity.Find() != null ? "已找到 CLI" : "CLI 自动探测") : "自定义路径") : prov.Id == "cx" ? "app-server 实时" : prov.Secret != "" ? "密钥已加密" : prov.Custom ? prov.Unit : prov.Url == Provider.Official && !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("DEEPSEEK_API_KEY")) ? "环境变量" : "未配置密钥";
                var row = Row(T(prov.Name, 13, fg, true), T(summary + "    ›", 12, muted), 23);
                var b = Btn(row, () => Edit(prov), fg, null, 0);
                b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                box.Children.Add(b);
                box.Children.Add(Rule(2));
            }

            var add = Btn("＋  添加自定义接口…", () => Edit(null), blue, null, 1);
            add.HorizontalAlignment = HorizontalAlignment.Left;
            box.Children.Add(add);
            body.Children.Add(Gap(Row(T("BurnMeter  1.1.2  ·  Windows", 11, dim), Btn("退出 BurnMeter", Quit, muted)), 9, 1, 4));
        }

        void SourceChanged()
        {
            Save();
            Watch();
            dirty = true;
            seed = true;
            filter = null;
            Scan();
        }

        void Edit(Provider p)
        {
            editing = p;
            editingTitle = p == null ? "添加自定义接口" : p.Name;
            Go(3);
        }

        void Details()
        {
            var original = editing;
            var p = original == null ? new Provider() : original.Copy();
            var box = Box(3);
            var result = Wrap("", muted);
            var enabled = Check("启用", p.On, x => p.On = x);
            box.Children.Add(enabled);
            TextBox name = Input(p.Name), url = Input(p.Url), path = Input(p.Bin), logs = Input(p.Logs), json = Input(p.Field), div = Input(p.Div.ToString("G"));
            var key = new PasswordBox
            {
                Foreground = fg,
                CaretBrush = fg,
                Background = field,
                BorderThickness = new Thickness(0),
                Height = 24,
                VerticalContentAlignment = VerticalAlignment.Center,
                Padding = new Thickness(3, 0, 3, 0),
                MaxLength = 4096
            };
            name.Tag = "例如 Moonshot";
            url.Tag = "https://example.com/api/balance";
            key.Tag = p.Secret != "" ? "已保存，留空保留原密钥" : p.Custom ? "Bearer Token（可留空）" : "输入 API Key";
            path.Tag = "自动探测";
            logs.Tag = J.Sessions;
            var confirm = Check("确认使用目标地址", false, v =>
            {
            });
            confirm.Visibility = Visibility.Collapsed;
            Action<StackPanel, string, Control> input = (panel, label, ctrl) =>
            {
                panel.Children.Add(Gap(T(label, 12, fg, true), 7, 4));
                panel.Children.Add(WrapInput(ctrl));
            };
            int revision = 0;
            Action invalidate = () =>
            {
                revision++;
                result.Text = "";
            };
            bool clearKey = false;
            if (!p.Remote)
            {
                string auto = "";
                try
                {
                    auto = Providers.Binary(new Provider { Id = p.Id }) ?? "未找到 CLI";
                }
                catch
                {
                }

                input(box, p.Id == "cx" ? "codex.exe 路径" : "CLI 路径（可留空）", path);
                box.Children.Add(Gap(Wrap("留空自动探测 · " + auto, dim, 11), 4));
                box.Children.Add(Btn("选择可执行文件…", () =>
                {
                    var dlg = new OpenFileDialog
                    {
                        Filter = "Windows 应用程序|*.exe",
                        CheckFileExists = true
                    };
                    if (dlg.ShowDialog(this) == true)
                        path.Text = dlg.FileName;
                }, blue));
                if (p.Id == "cx")
                {
                    box = Box(12);
                    input(box, "会话日志目录", logs);
                    box.Children.Add(Gap(Wrap("默认 " + J.Sessions, dim), 4));
                    box.Children.Add(Btn("选择文件夹…", () =>
                    {
                        using (var dlg = new System.Windows.Forms.FolderBrowserDialog())
                        {
                            if (dlg.ShowDialog() == System.Windows.Forms.DialogResult.OK)
                                logs.Text = dlg.SelectedPath;
                        }
                    }, blue));
                    box.Children.Add(Wrap("优先读取实时限额。短连接结束后关闭进程，也可读取本地 JSONL 和 Zstandard 压缩日志。"));
                }
                else
                    {
                    box.Children.Add(Gap(Wrap("自动识别下载目录里的官方 CLI 1.6.4。路径留空即可，无需改名。首次使用可能需要登录 Google AI 订阅账号。"), 4));
                    box.Children.Add(Gap(Btn("登录 Antigravity 并读取额度", () =>
                    {
                        var account = p.Copy();
                        account.Bin = path.Text.Trim().Trim('"');
                        try { account.Check(); LoginAg(account, result); }
                        catch (Exception ex) { result.Foreground = red; result.Text = Providers.Error(ex); }
                    }, blue, seg), 9));
                }
            }
            else
            {
                if (p.Custom)
                    input(box, "名称", name);
                input(box, "余额接口 URL (GET)", url);
                url.ToolTip = "https://example.com/api/balance";
                box.Children.Add(Gap(Wrap("仅限 HTTPS 或本机 HTTP。地址中不能包含密钥、查询参数或片段。", dim, 11), 5));
                box.Children.Add(confirm);
                box = Box(12);
                input(box, p.Custom ? "鉴权 Key（可选）" : "API Key", key);
                var keyTip = Wrap(p.Secret != "" ? "已加密保存，留空保留原密钥。" : p.Custom ? "使用 Bearer 认证。无鉴权的接口可留空。" : "仅官方地址可使用环境变量 DEEPSEEK_API_KEY。", dim, 11);
                box.Children.Add(Gap(keyTip, 5));
                if (p.Secret != "")
                    box.Children.Add(Btn("清除已存密钥", () =>
                    {
                        clearKey = true;
                        key.Clear();
                        keyTip.Text = "保存后清除旧密钥";
                        invalidate();
                    }, red));
                url.TextChanged += (o, e) =>
                {
                    key.Clear();
                    confirm.IsChecked = false;
                    bool changed = url.Text.Trim() != (original == null ? "" : original.Url);
                    confirm.Visibility = changed ? Visibility.Visible : Visibility.Collapsed;
                    Uri addr;
                    if (Uri.TryCreate(url.Text.Trim(), UriKind.Absolute, out addr))
                        confirm.Content = Wrap("确认使用 " + addr.Scheme + "://" + addr.Authority, fg);
                    keyTip.Text = changed ? "原密钥不会发送至此地址。需要鉴权时请重新输入。" : p.Secret != "" ? "已加密保存，留空保留原密钥。" : "密钥仅供当前 Windows 用户使用。";
                };
                key.PasswordChanged += (o, e) => invalidate();
                box = Box(12);
                if (p.Custom)
                {
                    input(box, "余额字段路径", json);
                    box.Children.Add(Gap(T("例如 data.available_balance", 11, dim), 4));
                    box.Children.Add(Rule());
                    string[] units =
                    {
                        "CNY",
                        "USD",
                        "Credits",
                        "Tokens"
                    };
                    box.Children.Add(Row(T("币种 / 单位"), Picker(units, Math.Max(0, Array.IndexOf(units, p.Unit)), i =>
                    {
                        p.Unit = units[i];
                        invalidate();
                    }, "", fg, seg), 30));
                    div.Width = 100;
                    div.TextAlignment = TextAlignment.Right;
                    box.Children.Add(Gap(Row(T("除以系数"), WrapInput(div)), 5));
                    box.Children.Add(Gap(Wrap("默认 1。接口返回分或微美元时，可填 100 或 1000000。", dim, 11), 5));
                }
                else
                {
                    box.Children.Add(Row(T("参考折算模型"), Picker(new[] { "deepseek-flash", "deepseek-v4-pro" }, p.Model, i =>
                    {
                        p.Model = i;
                        invalidate();
                    }, "", fg, seg), 32));
                    box.Children.Add(Row(T("折算时段"), Picker(new[] { "自动峰谷", "空闲", "高峰" }, p.Period, i =>
                    {
                        p.Period = i;
                        invalidate();
                    }, "", fg, seg), 32));
                    box.Children.Add(Gap(Wrap("按北京时间、输入输出 8:2 和 50% 缓存命中估算。", dim, 11), 4));
                }
            }

            foreach (var edit in new[]
            {
                name,
                url,
                path,
                logs,
                json,
                div
            }

            )
                edit.TextChanged += (o, e) => invalidate();
            Func<Provider> read = () =>
            {
                var q = p.Copy();
                q.Bin = path.Text.Trim().Trim('"');
                q.Logs = logs.Text.Trim().Trim('"');
                q.Name = name.Text.Trim();
                q.Url = url.Text.Trim();
                q.Field = json.Text.Trim();
                if (!double.TryParse(div.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out q.Div))
                    throw new InvalidDataException("请输入有效除数");
                q.Check();
                if (q.Remote)
                {
                    bool changed = q.Url != p.Url;
                    if (changed && confirm.IsChecked != true)
                        throw new InvalidDataException("请先确认目标地址");
                    if (changed || clearKey)
                        q.Secret = "";
                    if (changed && key.Password.Trim() == "" && !clearKey && (p.Secret != "" || q.Id == "ds"))
                        throw new InvalidDataException("请重新输入目标地址对应的密钥");
                    if (key.Password.Trim() != "")
                        q.SetKey(key.Password.Trim());
                }

                return q;
            };
            Button test = null;
            test = Btn(p.Remote ? "测试连接" : "测试读取", async () =>
            {
                int version = revision;
                try
                {
                    var q = read();
                    test.IsEnabled = false;
                    result.Foreground = muted;
                    result.Text = "正在读取…";
                    var data = await System.Threading.Tasks.Task.Run(() =>
                    {
                        if (q.Remote)
                            return Providers.Web(q);
                        try
                        {
                            return Providers.Run(q);
                        }
                        catch
                        {
                            if (q.Id != "cx")
                                throw;
                            var local = new Scanner().Latest(q.Logs == "" ? J.Sessions : q.Logs);
                            if (local == null)
                                throw;
                            if (local.At.ToUniversalTime() < File.GetLastWriteTimeUtc(Path.Combine(J.CodexHome, "auth.json")))
                                throw new InvalidDataException("实时查询失败。历史日志早于登录文件更新，已隐藏。");
                            local.Via = "实时查询失败，使用本地日志";
                            return local;
                        }
                    });
                    if (version == revision)
                    {
                        result.Text = data.Via + " · " + data.At.ToString("MM-dd HH:mm") + "\n" + data.Preview();
                        result.Foreground = fg;
                    }
                }
                catch (Exception ex)
                {
                    if (version == revision)
                    {
                        result.Text = Providers.Error(ex);
                        result.Foreground = red;
                    }
                }
                finally
                {
                    test.IsEnabled = true;
                }
            }, blue, seg);
            var save = Btn("保存", () =>
            {
                try
                {
                    var q = read();
                    int i = cfg.Providers.IndexOf(original);
                    if (i < 0)
                        cfg.Providers.Add(q);
                    else
                        cfg.Providers[i] = q;
                    if (!Save())
                    {
                        if (i < 0)
                            cfg.Providers.Remove(q);
                        else
                            cfg.Providers[i] = original;
                        return;
                    }

                    states.Remove(q.Id);
                    key.Clear();
                    Go(2);
                }
                catch (Exception ex)
                {
                    result.Text = Providers.Error(ex);
                    result.Foreground = red;
                }
            }, blue, seg);
            test.HorizontalAlignment = HorizontalAlignment.Left;
            body.Children.Add(Gap(Row(test, save), 12));
            body.Children.Add(Gap(result, 7, 0, 3, 3));
            if (original != null && p.Custom)
                body.Children.Add(Gap(Btn("删除此接口", () =>
                {
                    if (MessageBox.Show(this, "删除此接口和已保存的密钥？", "BurnMeter", MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes)
                        return;
                    int i = cfg.Providers.IndexOf(original);
                    cfg.Providers.RemoveAt(i);
                    if (!Save())
                    {
                        cfg.Providers.Insert(i, original);
                        return;
                    }

                    states.Remove(p.Id);
                    Go(2);
                }, red), 10));
        }

        void Prices()
        {
            body.Children.Add(Gap(Wrap("每百万 Token 的美元参考价。模型名按最长前缀匹配，未匹配时使用 2 / 0.2 / 10。"), 6));
            var rows = new List<TextBox[]>();
            var panel = new StackPanel();
            body.Children.Add(panel);
            Action<string, Price> add = (m, p) =>
            {
                var inner = new StackPanel();
                panel.Children.Add(Gap(new Border { Background = card, CornerRadius = new CornerRadius(9), Padding = new Thickness(9), Child = inner }, 9));
                var row = new[]
                {
                    Input(m),
                    Input(p.input.ToString()),
                    Input(p.cacheRead.ToString()),
                    Input(p.output.ToString())
                };
                rows.Add(row);
                inner.Children.Add(Row(WrapInput(row[0]), Btn("移除", () =>
                {
                    rows.Remove(row);
                    panel.Children.Remove((Border)inner.Parent);
                }, muted)));
                var grid = new UniformGrid
                {
                    Columns = 3
                };
                for (int i = 1; i <= 3; i++)
                {
                    var col = new StackPanel();
                    col.Children.Add(Gap(T(new[] { "", "输入", "缓存读取", "输出" }[i], 11, muted), 4, 3));
                    col.Children.Add(WrapInput(row[i]));
                    grid.Children.Add(Gap(col, 0, 0, 1, 2));
                }

                inner.Children.Add(grid);
            };
            foreach (var kv in Stats.Catalog.Rates.OrderBy(x => x.Key))
                add(kv.Key, kv.Value);
            var note = Wrap("", orange);
            footer.Children.Add(note);
            footer.Children.Add(Gap(Row(Btn("＋ 添加模型", () =>
            {
                add("", new Price());
                scroll.ScrollToEnd();
            }, blue), Btn("保存定价", () =>
            {
                var pricing = new Pricing();
                pricing.Rates.Clear();
                foreach (var row in rows)
                {
                    string model = row[0].Text.Trim().ToLowerInvariant();
                    double[] n = new double[3];
                    if (model == "" || pricing.Rates.ContainsKey(model))
                    {
                        note.Text = "模型名不能为空或重复";
                        return;
                    }

                    for (int i = 0; i < 3; i++)
                        if (!double.TryParse(row[i + 1].Text, NumberStyles.Float, CultureInfo.InvariantCulture, out n[i]) || n[i] < 0 || double.IsNaN(n[i]) || double.IsInfinity(n[i]))
                        {
                            note.Text = "单价须为非负数字";
                            return;
                        }

                    pricing.Rates[model] = new Price(n[0], n[1], n[2]);
                }

                try
                {
                    pricing.Save();
                    Stats.Catalog.Load();
                    warning = "";
                    Go(2);
                }
                catch
                {
                    note.Text = "保存失败，请检查目录权限";
                }
            }, blue, seg)), 6));
        }
    }
}
