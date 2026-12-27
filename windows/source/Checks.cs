using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Collections.Generic;
using System.Text;
using System.Net;
using System.Net.Sockets;
using System.Threading.Tasks;
using System.Windows.Threading;

namespace BM
{
    static class Checks
    {
        public static int Smoke(Application app)
        {
            J.Dir = Path.Combine(Environment.CurrentDirectory, "checks");
            Directory.CreateDirectory(J.Dir);
            var cfg = new Config();
            foreach (var p in cfg.Providers)
                p.On = false;
            var w = new Meter(cfg);
            int step = 0;
            var t = new DispatcherTimer
            {
                Interval = TimeSpan.FromMilliseconds(240)
            };
            var f = Path.Combine(J.Dir, "smoke.txt");
            File.WriteAllText(f, "");
            app.DispatcherUnhandledException += (o, e) =>
            {
                File.AppendAllText(f, e.Exception.ToString());
                e.Handled = true;
                app.Shutdown(1);
            };
            t.Tick += (o, e) =>
            {
                File.AppendAllText(f, w.SmokeStep(step++) + "\n");
            };
            w.Start(false);
            t.Start();
            return app.Run();
        }

        static List<string> log = new List<string>();
        static void Assert(bool ok, string label)
        {
            if (!ok)
                throw new Exception(label);
            log.Add("PASS " + label);
        }

        static void Server(int code, Provider p)
        {
            var tcp = new TcpListener(IPAddress.Loopback, 0);
            tcp.Start();
            p.Url = "http://127.0.0.1:" + ((IPEndPoint)tcp.LocalEndpoint).Port + "/balance";
            try
            {
                var server = Task.Run(() =>
                {
                    using (var client = tcp.AcceptTcpClient())
                    using (var conn = client.GetStream())
                    {
                        var br = new StreamReader(conn);
                        bool auth = false;
                        string h;
                        while (!string.IsNullOrEmpty(h = br.ReadLine()))
                            if (h == "Authorization: Bearer fixture")
                                auth = true;
                        string body = "{\"data\":{\"amount\":\"7320\"}}";
                        var response = Encoding.ASCII.GetBytes("HTTP/1.1 " + code + " Test\r\nConnection: close\r\nLocation: http://127.0.0.1:1/\r\nRetry-After: 17\r\nContent-Type: application/json\r\nContent-Length: " + body.Length + "\r\n\r\n" + body);
                        conn.Write(response, 0, response.Length);
                        return auth;
                    }
                });
                try
                {
                    var q = Providers.Web(p, "fixture");
                    Assert(code == 200 && q.Money[0].Value == 73.2, "GET + JSON field + divisor");
                }
                catch (QueryError err)
                {
                    Assert(err.Code == code && (code != 429 || err.Delay == 17), "HTTP " + code);
                }

                Assert(server.Wait(2000) && server.Result, "mock bearer header");
            }
            finally
            {
                tcp.Stop();
            }
        }

        public const string AG = @"{""command"":{""data"":{""plan_name"":""Pro"",""groups"":[{""buckets"":[{""id"":""gemini-weekly"",""remaining_fraction"":0.78},{""id"":""gemini-5h"",""remaining_fraction"":0.62},{""id"":""3p-weekly"",""remaining_fraction"":0.45},{""id"":""3p-5h"",""remaining_fraction"":0.14}]}]}}}";
        public const string CX = @"{""result"":{""rateLimitsByLimitId"":{""codex"":{""planType"":""plus"",""primary"":{""windowDurationMins"":300,""usedPercent"":12},""secondary"":{""windowDurationMins"":10080,""usedPercent"":36},""credits"":{""balance"":0}}}}}";
        public const string DS = @"{""balance_infos"":[{""currency"":""CNY"",""total_balance"":""254.14"",""granted_balance"":""10.00"",""topped_up_balance"":""244.14""}]}";
        public static int Run(string[] args)
        {
            J.Dir = Path.Combine(Environment.CurrentDirectory, "checks");
            Directory.CreateDirectory(J.Dir);
            string file = Path.Combine(J.Dir, "test.txt");
            try
            {
                bool legacyTls, weakCrypto;
                Assert(AppContext.TryGetSwitch("Switch.System.Net.DontEnableSystemDefaultTlsVersions", out legacyTls) && !legacyTls,
                    "system default TLS enabled");
                Assert(AppContext.TryGetSwitch("Switch.System.Net.DontEnableSchUseStrongCrypto", out weakCrypto) && !weakCrypto,
                    "strong TLS enabled");
                Assert(ServicePointManager.SecurityProtocol == SecurityProtocolType.SystemDefault,
                    "TLS follows OS policy");
                var c = new Config();
                c.Save();
                c = Config.Load();
                Assert(c.Providers.Count == 3 && c.Active.Budget == 5000000, "config reload");
                var ag = Quota.AG(AG);
                var unused = Quota.AG(AG.Replace("0.78", "1.0, \"reset_time\":\"1970-01-01T00:00:00Z\""));
                Assert(unused.Get("gemini-weekly").Label == "100%", "unused full window");
                Assert(Antigravity.Explain("Please sign in").Code == 401, "sign in prompt");
                Assert(Antigravity.Explain("Access is denied").Code != 401, "permission failure distinct from login");
                string temp = Path.Combine(J.Dir,"wrong-download");
                Directory.CreateDirectory(temp);
                string wrong = Path.Combine(temp,Antigravity.DownloadName);
                File.WriteAllText(wrong,"invalid");
                bool rejected = false;
                try { using (Antigravity.Guard(wrong)) {} } catch(QueryError) { rejected=true; }
                Assert(rejected, "reject untrusted download before launch");
                var cx = Quota.Codex(CX, true);
                var ds = Quota.Balance(DS, c.Providers[2]);
                Assert(ag.Parts.Count == 4 && ag.Get("3p-5h").Label == "14%", "agy 4 windows");
                Assert(cx.Get("300").Left == 88 && cx.Get("10080").Left == 64 && cx.Extra == "$0.00", "Codex live and zero credits");
                Assert(Quota.Codex(CX.Replace("\"balance\":0", ""), true).Extra == "—", "missing credits");
                Assert(new Slice { Reset = DateTime.Now.AddMinutes(-2), Left = 0 }.Label == "待更新", "expired window");
                string note;
                Assert(ds.Money[0].Estimate(new Provider { Period = 1 }, out note).Contains("210.4M"), "DeepSeek blended price");
                var p = new Provider
                {
                    Name = "Test",
                    Url = "https://example.org/read",
                    Field = "data.amount",
                    Div = 100
                };
                foreach (string url in new[]
                {
                    "http://example.com",
                    "https://u:p@example.com",
                    "https://example.com/?q=1",
                    "https://example.com/#fragment"
                }

                )
                {
                    var tmp = p.Copy();
                    tmp.Url = url;
                    bool bad = false;
                    try
                    {
                        tmp.Check();
                    }
                    catch (InvalidDataException)
                    {
                        bad = true;
                    }

                    Assert(bad, "reject unsafe URL");
                }

                try
                {
                    p.SetKey("fixture-only");
                    var q = J.Ser().Deserialize<Provider>(J.Ser().Serialize(p));
                    Assert(q.Key() == "fixture-only" && !J.Ser().Serialize(p).Contains("fixture-only"), "DPAPI roundtrip");
                    q.Url += "/new";
                    bool blocked = false;
                    try
                    {
                        q.Key();
                    }
                    catch (System.Security.Cryptography.CryptographicException)
                    {
                        blocked = true;
                    }

                    Assert(blocked, "isolate changed endpoint");
                }
                catch (System.Security.Cryptography.CryptographicException)
                {
                    log.Add("SKIP DPAPI not available in this account");
                }

                try
                {
                    foreach (var code in new[]
                    {
                        200,
                        302,
                        401,
                        429
                    }

                    )
                        Server(code, p);
                }
                catch (SocketException)
                {
                    log.Add("SKIP local HTTP server denied");
                }

                var now = DateTime.Now;
                var record = new
                {
                    type = "PLANNER_RESPONSE",
                    model = "gemini-helium-medium",
                    input_tokens = 1000,
                    cache_read_tokens = 3000,
                    output_tokens = 500,
                    step_index = 1,
                    created_at = now.ToString("o")
                };
                var line = J.Ser().Serialize(record);
                string fn = Path.Combine(J.Dir, "transcript.jsonl");
                File.WriteAllText(fn, line + "\n" + line.Substring(0, 36));
                var tail = new Tail();
                tail.Read(new FileInfo(fn), 1);
                Assert(tail.Items.Count == 1, "skip unfinished line");
                File.AppendAllText(fn, line.Substring(36) + "\n");
                tail.Read(new FileInfo(fn), 1);
                tail.Read(new FileInfo(fn), 1);
                Assert(tail.Items.Count == 2, "append once");
                File.WriteAllText(fn, line + "\n");
                tail.Read(new FileInfo(fn), 1);
                Assert(tail.Items.Count == 1, "truncate and rescan");
                var stats = Stats.Make(tail.Items, c, null, now);
                Assert(stats.Rate == 1500 && stats.Hit == .75 && stats.Chart[59] == 1500 && Math.Abs(stats.Cost - .0019) < 1e-8, "net rate, hit, chart and cost");
                c.Total = true;
                Assert(Stats.Make(tail.Items, c, null, now).Used == 4500, "total throughput");
                c.Source = 2;
                Assert(Stats.Make(tail.Items, c, null, now).Used == 0, "CLI filter");
                c.Total = false;
                c.Source = 0;
                Assert(Stats.Make(tail.Items, c, null, now.AddSeconds(121)).Rate == 0, "idle timeout");
                File.WriteAllText(fn, @"{""type"":""event_msg"",""timestamp"":""2026-12-01T12:00:00Z"",""payload"":{""type"":""token_count"",""rate_limits"":{""limit_id"":""codex"",""primary"":{""window_minutes"":300,""used_percent"":90}}}}" + "\n");
                var scan = new Scanner();
                Assert(scan.Latest(J.Dir).Get("300").Left == 10, "Codex JSONL");
                Stats.Catalog.Save();
                Stats.Catalog.Load();
                Assert(Stats.Catalog.Rates.Count == 9, "pricing roundtrip");
                if (args.Contains("--fixture"))
                {
                    var bin = Path.Combine(J.Dir, "Fixture.exe");
                    Assert(Providers.Run(new Provider { Id = "ag", Bin = bin }).Get("gemini-5h").Label == "37%", "agy subprocess protocol");
                    Assert(Providers.Run(new Provider { Id = "cx", Bin = bin }).Get("300").Left == 72, "Codex app-server handshake and RPC");
                }

                if (args.Contains("--local"))
                {
                    var found = Providers.Binary(c.Providers.First(x=>x.Id=="ag"));
                    if (found != null && Antigravity.IsDownload(found))
                        using (Antigravity.Guard(found)) { log.Add("PASS automatic Downloads detection and verified CLI 1.6.4"); }
                    var sc = new Scanner();
                    sc.Scan(Scanner.Paths(J.Brain(1), 1), 1);
                    log.Add("Local AG files=" + sc.Count + " turns=" + sc.Turns().Count() + " errors=" + sc.Errors);
                    var q = sc.Latest(J.Sessions);
                    log.Add("Local Codex files=" + sc.Count + " parsed=" + (q != null) + " errors=" + sc.Errors);
                    foreach (var prov in c.Providers.Take(2))
                    {
                        log.Add(prov.Name + " exe=" + (Providers.Binary(prov) != null));
                        try
                        {
                            log.Add("live " + Providers.Run(prov).Parts.Count);
                        }
                        catch (Exception e)
                        {
                            log.Add("live " + Providers.Error(e));
                        }
                    }
                }

                using (var icon = Meter.Fire(2, 0, false, false, false))
                using (var stream = File.Create(Path.Combine(J.Dir, "BurnMeter.ico")))
                    icon.Save(stream);
                new Meter(c, true).Pictures(ag, cx, ds);
                log.Add("PASS rendered WPF views");
                File.WriteAllLines(file, log);
                return 0;
            }
            catch (Exception e)
            {
                log.Add("FAIL " + e);
                File.WriteAllLines(file, log);
                return 1;
            }
        }
    }

    partial class Meter
    {
        public string SmokeStep(int step)
        {
            if (step == 0)
            {
                if (tray == null || tray.Icon == null || !tray.Visible)
                    throw new Exception("tray");
                Go(1);
            }

            if (step >= 1 && step <= 4)
                Demo(step);
            if (step == 5)
            {
                Demo(0);
                Go(2);
            }

            if (step == 6)
                Edit(cfg.Providers[1]);
            if (step == 7)
            {
                Go(2);
                Go(4);
            }

            if (step == 8)
            {
                Go(2);
                Go(lastPage);
                Hide();
            }

            if (step == 9)
                Open();
            if (step == 10)
            {
                Quit();
                return "PASS tray lifecycle";
            }

            return step + " page=" + page + " level=" + level + " visible=" + IsVisible;
        }

        RenderTargetBitmap firstPanel;
        void Shot(string name)
        {
            Render();
            UpdateLayout();
            Dispatcher.Invoke(DispatcherPriority.ApplicationIdle, new Action(() =>
            {
            }));
            UpdateLayout();
            var image = new RenderTargetBitmap((int)ActualWidth * 2, (int)ActualHeight * 2, 192, 192, PixelFormats.Pbgra32);
            image.Render(root);
            if (name == "quota")
                firstPanel = image;
            if (name == "dark")
            {
                var canvas = new DrawingVisual();
                int w = firstPanel.PixelWidth + image.PixelWidth + 112, h = Math.Max(firstPanel.PixelHeight, image.PixelHeight) + 80;
                using (var dc = canvas.RenderOpen())
                {
                    dc.DrawRectangle(B("#E7E8EA"), null, new Rect(0, 0, w, h));
                    dc.DrawImage(firstPanel, new Rect(40, (h - firstPanel.PixelHeight) / 2, firstPanel.PixelWidth, firstPanel.PixelHeight));
                    dc.DrawImage(image, new Rect(firstPanel.PixelWidth + 72, (h - image.PixelHeight) / 2, image.PixelWidth, image.PixelHeight));
                }

                var preview = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
                preview.Render(canvas);
                var png = new PngBitmapEncoder();
                png.Frames.Add(BitmapFrame.Create(preview));
                using (var file = File.Create(Path.Combine(J.Dir, "BurnMeter-Preview.png")))
                    png.Save(file);
            }

            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(image));
            using (var file = File.Create(Path.Combine(J.Dir, name + ".png")))
                encoder.Save(file);
        }

        public void Pictures(Quota ag, Quota cx, Quota ds)
        {
            Left = -5000;
            Top = -5000;
            ShowActivated = false;
            Topmost = false;
            int i = 0;
            foreach (var s in ag.Parts.Values.Concat(cx.Parts.Values))
                s.Reset = DateTime.Now.AddMinutes(new[] { 5701, 197, 4261, 102, 249, 7141 }[i++]);
            i = 0;
            foreach (var p in cfg.Providers)
                StateOf(p).Q = new[]
                {
                    ag,
                    cx,
                    ds
                }[i++];
            cfg.Theme = 1;
            Palette();
            Show();
            Shot("quota");
            var agState = StateOf(cfg.Providers[0]);
            agState.Q = null;
            agState.Note = "请先登录 Antigravity CLI";
            Shot("ag-signin");
            agState.Note = "";
            agState.Q = ag;
            Edit(cfg.Providers[0]);
            Shot("ag-config");
            page = 1;
            demo = 3;
            UpdateStats();
            Shot("stats");
            cfg.Theme = 2;
            Palette();
            Shot("dark");
            page = 2;
            Shot("settings");
            Edit(null);
            Shot("custom");
            Edit(cfg.Providers[2]);
            Shot("deepseek");
            page = 4;
            Shot("pricing");
            Hide();
        }
    }
}
