using System;
using System.Collections.Generic;
using System.Linq;
using System.IO;
using System.Globalization;
using System.Text;
using System.Web.Script.Serialization;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using Obj = System.Collections.Generic.Dictionary<string, object>;

namespace BM
{
    static class J
    {
        public static JavaScriptSerializer Ser()
        {
            return new JavaScriptSerializer
            {
                MaxJsonLength = 16777216,
                RecursionLimit = 64
            };
        }

        public static Obj Parse(string s)
        {
            return Ser().DeserializeObject(s) as Obj;
        }

        public static object At(object x, string path)
        {
            foreach (string key in path.Split('.'))
            {
                var d = x as Obj;
                var a = x as object[];
                int n;
                if (d != null && d.TryGetValue(key, out x))
                    continue;
                if (a != null && int.TryParse(key, out n) && n >= 0 && n < a.Length)
                {
                    x = a[n];
                    continue;
                }

                return null;
            }

            return x;
        }

        public static string S(object o, string k)
        {
            return Convert.ToString(At(o, k), CultureInfo.InvariantCulture) ?? "";
        }

        public static double N(object o, string k, double def = -1)
        {
            double n;
            return double.TryParse(S(o, k), NumberStyles.Float, CultureInfo.InvariantCulture, out n) && !double.IsInfinity(n) && !double.IsNaN(n) ? n : def;
        }

        public static DateTime Time(string s)
        {
            DateTimeOffset dt;
            return DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out dt) ? dt.LocalDateTime : DateTime.MinValue;
        }

        public static string Home = Environment.GetEnvironmentVariable("USERPROFILE") ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        public static string Local = Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        public static string Dir = Path.Combine(Local, "BurnMeter");
        public static string CodexHome = Environment.GetEnvironmentVariable("CODEX_HOME") ?? Path.Combine(Home, ".codex");
        public static string Sessions = Path.Combine(CodexHome, "sessions");
        public static string Brain(int i)
        {
            return Path.Combine(Home, i == 1 ? @".gemini\antigravity\brain" : @".gemini\antigravity-cli\brain");
        }

        public static void Save(string file, object o)
        {
            Directory.CreateDirectory(Dir);
            string path = Path.Combine(Dir, file), tmp = path + "." + Guid.NewGuid().ToString("N");
            try
            {
                File.WriteAllText(tmp, Ser().Serialize(o), new UTF8Encoding(false));
                if (File.Exists(path))
                    File.Replace(tmp, path, null);
                else
                    File.Move(tmp, path);
            }
            finally
            {
                if (File.Exists(tmp))
                    File.Delete(tmp);
            }
        }

        public static string K(double n)
        {
            return n >= 1e9 ? (n / 1e9).ToString("0.#") + "B" : n >= 1e6 ? (n / 1e6).ToString("0.#") + "M" : n >= 1000 ? (n / 1000).ToString("0.#") + "k" : n.ToString("0");
        }

        public static string Money(double n)
        {
            return "$" + n.ToString("0.00");
        }
    }

    class Provider
    {
        public string Id = Guid.NewGuid().ToString("N"), Name = "", Url = "", Field = "total_balance", Unit = "CNY", Secret = "", Bin = "", Logs = "";
        public double Div = 1;
        public int Model, Period;
        public bool On = true;
        public const string Official = "https://api.deepseek.com/user/balance";
        public bool Remote
        {
            get
            {
                return Id != "ag" && Id != "cx";
            }
        }

        public bool Custom
        {
            get
            {
                return Remote && Id != "ds";
            }
        }

        public Provider Copy()
        {
            return (Provider)MemberwiseClone();
        }

        public Uri Endpoint()
        {
            Uri u;
            if (!Uri.TryCreate(Url, UriKind.Absolute, out u) || !u.IsWellFormedOriginalString() || Url.IndexOfAny(new[] { '?', '#', '@', '\\' }) >= 0 || u.UserInfo != "" || (u.Scheme != "https" && !(u.Scheme == "http" && (u.Host == "127.0.0.1" || u.Host == "localhost" || u.Host == "[::1]"))))
                throw new InvalidDataException("请用 HTTPS 或本机 HTTP，去掉账号、参数及片段");
            return u;
        }

        public void Check()
        {
            if (string.IsNullOrWhiteSpace(Name) || Name.Length > 48)
                throw new InvalidDataException("名称需为 1–48 个字符");
            if (!Remote)
            {
                if (Bin != "" && (!Path.IsPathRooted(Bin) || !File.Exists(Bin) || !Bin.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)))
                    throw new InvalidDataException("请选择已安装的 CLI 的 .exe 完整路径");
                if (Logs != "" && !Directory.Exists(Logs))
                    throw new InvalidDataException("会话目录不存在");
                return;
            }

            Endpoint();
            if (Custom && (!Regex.IsMatch(Field, @"^[a-zA-Z_][\w-]*(\.[\w-]+)*$") || Field.Length > 180 || Regex.IsMatch(Field, @"(?i)(password|secret|api_?key|bearer|sk-|\baccess_token\b)")))
                throw new InvalidDataException("请填写有效的余额字段路径");
            if (!(Div > 0) || double.IsInfinity(Div))
                throw new InvalidDataException("除数必须大于零");
        }

        byte[] Salt()
        {
            return Encoding.UTF8.GetBytes("BurnMeter/v1/" + Id + "/" + Endpoint().AbsoluteUri);
        }

        public void SetKey(string value)
        {
            Secret = value == "" ? "" : Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(value), Salt(), DataProtectionScope.CurrentUser));
        }

        public string Key()
        {
            if (Secret != "")
                return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(Secret), Salt(), DataProtectionScope.CurrentUser));
            return Id == "ds" && Url == Official ? (Environment.GetEnvironmentVariable("DEEPSEEK_API_KEY") ?? "") : "";
        }
    }

    class Preset
    {
        public int Budget = 5000000, Cruise = 15000, Boost = 60000, Heavy = 25000;
        public static Preset Default(bool total)
        {
            return total ? new Preset
            {
                Budget = 35000000,
                Cruise = 150000,
                Boost = 450000,
                Heavy = 250000
            }

            : new Preset();
        }
    }

    class Config
    {
        public bool Total, RateNotify, Notify = true, App = true, Cli = true;
        public int Display = 1, Theme, Source;
        public Preset Net = new Preset(), Throughput = Preset.Default(true);
        [ScriptIgnore]
        public Preset Active
        {
            get
            {
                return Total ? Throughput : Net;
            }
        }

        public List<Provider> Providers = new List<Provider>
        {
            new Provider
            {
                Id = "ag",
                Name = "Antigravity"
            },
            new Provider
            {
                Id = "cx",
                Name = "Codex"
            },
            new Provider
            {
                Id = "ds",
                Name = "DeepSeek",
                Url = Provider.Official
            }
        };
        public void Save()
        {
            J.Save("settings.json", this);
        }

        public static Config Load()
        {
            var p = Path.Combine(J.Dir, "settings.json");
            if (!File.Exists(p))
                return new Config();
            var c = J.Ser().Deserialize<Config>(File.ReadAllText(p));
            if (c == null || c.Providers == null || c.Providers.Any(x => x == null) || c.Active == null || c.Active.Budget <= 0 || c.Source < 0 || c.Source > 2 || c.Theme < 0 || c.Theme > 2)
                throw new InvalidDataException();
            return c;
        }
    }

    class Price
    {
        public double input, cacheRead, output;
        public Price()
        {
        }

        public Price(double i, double c, double o)
        {
            input = i;
            cacheRead = c;
            output = o;
        }
    }

    class Pricing
    {
        public static Dictionary<string, Price> Defaults = new Dictionary<string, Price>
        {
            {
                "gemini-pro-orchestrator-neon",
                new Price(3, .30, 15)
            },
            {
                "gemini-4-carbon",
                new Price(2.5, .25, 12)
            },
            {
                "gemini-4-neon",
                new Price(1.5, .15, 8)
            },
            {
                "gemini-4-hydrogen-tiered",
                new Price(1.25, .125, 6)
            },
            {
                "gemini-4-hydrogen",
                new Price(1, .1, 5)
            },
            {
                "gemini-helium",
                new Price(.5, .05, 2.5)
            },
            {
                "gemini-flash-worker",
                new Price(.3, .03, 1.5)
            },
            {
                "claude-opus-5-5",
                new Price(5, .5, 25)
            },
            {
                "claude-sonnet-5-5",
                new Price(3, .3, 15)
            }
        };
        public Dictionary<string, Price> Rates = new Dictionary<string, Price>(Defaults);
        public void Load()
        {
            string fn = Path.Combine(J.Dir, "pricing.json");
            if (!File.Exists(fn))
            {
                Save();
                return;
            }

            var all = J.Parse(File.ReadAllText(fn));
            var rows = J.At(all, "models") as Obj ?? all;
            var copy = new Dictionary<string, Price>(Defaults);
            foreach (var x in rows)
            {
                var p = new Price(J.N(x.Value, "input"), J.N(x.Value, "cacheRead", J.N(x.Value, "cache_read")), J.N(x.Value, "output"));
                if (x.Key.Trim() == "" || p.input < 0 || p.cacheRead < 0 || p.output < 0)
                    throw new InvalidDataException();
                copy[x.Key.ToLowerInvariant().Trim()] = p;
            }

            Rates = copy;
        }

        public void Save()
        {
            J.Save("pricing.json", new { models = Rates });
        }

        public Price Get(string m, out bool fallback)
        {
            string found = null;
            foreach (var key in Rates.Keys)
                if (m.StartsWith(key, StringComparison.OrdinalIgnoreCase) && (found == null || key.Length > found.Length))
                    found = key;
            fallback = found == null;
            return fallback ? new Price(2, .2, 10) : Rates[found];
        }

        public static string Label(string m)
        {
            string s = m.Replace("gemini-4-", "gemini-").Replace("5-5", "5.5").Replace("tiered-", "tiered ");
            s = Regex.Replace(s, "-(high|medium|low|xhigh|tiered .+)$", " · $1");
            return CultureInfo.InvariantCulture.TextInfo.ToTitleCase(s.Replace("-", " ")).Replace("Xhigh", "XHigh");
        }
    }

    class Turn
    {
        public int Source;
        public string Model;
        public DateTime At;
        public double In, Cache, Out;
        public double Tokens(bool total)
        {
            return In + Out + (total ? Cache : 0);
        }

        public static Turn Read(string line, int source)
        {
            if (!line.Contains("PLANNER_RESPONSE"))
                return null;
            var x = J.Parse(line);
            if (J.S(x, "type") != "PLANNER_RESPONSE" || J.S(x, "model") == "" || J.N(x, "step_index") < 0)
                return null;
            return new Turn
            {
                Source = source,
                Model = J.S(x, "model").Trim().ToLowerInvariant(),
                At = J.Time(J.S(x, "created_at")),
                In = Math.Max(0, J.N(x, "input_tokens")),
                Cache = Math.Max(0, J.N(x, "cache_read_tokens")),
                Out = Math.Max(0, J.N(x, "output_tokens"))
            };
        }
    }

    class Row
    {
        public string Model;
        public double Tokens, Cost;
        public bool Fallback;
    }

    class Stats
    {
        public double Rate, Avg, Hourly, Cost, Saved, Hit, Used, Ratio, Week, WeekCost, Today;
        public double[] Chart = new double[60];
        public int Tier;
        public List<Row> Rows;
        public DateTime Last;
        public double LastSize;
        public static Stats Make(IEnumerable<Turn> logs, Config c, string model, DateTime now, int demo = 0)
        {
            var s = new Stats();
            var rows = new Dictionary<string, Row>();
            double ins = 0, cache = 0, minute = 0;
            var p = c.Active;
            var start = now.AddTicks(-(now.Ticks % TimeSpan.TicksPerMinute)).AddMinutes(-59);
            foreach (var e in logs)
            {
                if (e.At > now || e.At <= now.AddDays(-7) || (demo == 0 && ((e.Source == 1 && !c.App) || (e.Source == 2 && !c.Cli) || (c.Source != 0 && e.Source != c.Source))))
                    continue;
                double t = e.Tokens(c.Total);
                bool fb;
                Price price = Catalog.Get(e.Model, out fb);
                double cost = (price.input * e.In + price.cacheRead * e.Cache + price.output * e.Out) / 1e6;
                s.Week += t;
                s.WeekCost += cost;
                if (e.At >= now.Date)
                {
                    s.Cost += cost;
                    s.Saved += Math.Max(0, price.input - price.cacheRead) * e.Cache / 1e6;
                    ins += e.In;
                    cache += e.Cache;
                    s.Today += t;
                    Row row;
                    if (!rows.TryGetValue(e.Model, out row))
                        rows[e.Model] = row = new Row
                        {
                            Model = e.Model,
                            Fallback = fb
                        };
                    row.Tokens += t;
                    row.Cost += cost;
                }

                if (e.At > now.AddHours(-5))
                    s.Used += t;
                if (e.At > now.AddMinutes(-5))
                {
                    s.Avg += t / 5;
                    s.Hourly += cost * 12;
                }

                if (e.At > now.AddMinutes(-1))
                    minute += t;
                if (e.At >= start && (model == null || model == e.Model))
                    s.Chart[(int)(e.At - start).TotalMinutes] += t;
                if (s.Last <= e.At)
                {
                    s.Last = e.At;
                    s.LastSize = t;
                }
            }

            s.Rows = rows.Values.OrderByDescending(x => x.Tokens).ToList();
            s.Ratio = s.Used / Math.Max(1, p.Budget);
            s.Hit = cache / Math.Max(1, ins + cache);
            if ((now - s.Last).TotalSeconds <= 120)
            {
                s.Rate = Math.Max(minute, s.Avg);
                s.Tier = s.Rate > p.Boost || s.Ratio >= .85 ? 3 : s.Rate >= p.Cruise ? 2 : 1;
            }
            else
                s.Hourly = 0;
            if (demo > 0)
                s.Tier = demo - 1;
            return s;
        }

        public static Pricing Catalog = new Pricing();
        public static IEnumerable<Turn> Demo(int mode, DateTime now, bool total)
        {
            var models = new[]
            {
                "gemini-4-hydrogen-tiered-high",
                "gemini-4-neon-xhigh",
                "claude-sonnet-5-5-medium",
                "gemini-helium-medium",
                "gemini-4-carbon-high"
            };
            double rate = new[]
            {
                0,
                2100,
                8100,
                37500,
                97000
            }[mode] * (total ? 8 : 1);
            for (int i = 0; i < 56; i++)
            {
                if (mode == 1 && i < 4)
                    continue;
                double v = rate * (i == 0 ? 1 : .76 + .13 * Math.Sin(i * .45) + .08 * Math.Cos(i * 1.73)) / (total ? 3.8 : 1);
                yield return new Turn
                {
                    At = now.AddMinutes(-i),
                    In = v * .8,
                    Cache = v * 2.8,
                    Out = v * .2,
                    Model = models[i % 5]
                };
            }
        }
    }

    // Only complete JSONL records advance the cursor. Hold token metadata, never prompt text.
    class Tail
    {
        public long Pos, Size = -1;
        public DateTime Birth, Edit;
        public List<Turn> Items = new List<Turn>();
        public Quota Snapshot;
        [DllImport("libzstd.dll", CallingConvention = CallingConvention.Cdecl)]
        static extern UIntPtr ZSTD_decompress(byte[] dest, UIntPtr capacity, byte[] src, UIntPtr size);
        [DllImport("libzstd.dll", CallingConvention = CallingConvention.Cdecl)]
        static extern ulong ZSTD_getFrameContentSize(byte[] src, UIntPtr size);
        static Stream Unpack(string path)
        {
            if (new FileInfo(path).Length > 67108864)
                throw new InvalidDataException();
            var src = File.ReadAllBytes(path);
            ulong n = ZSTD_getFrameContentSize(src, (UIntPtr)src.Length);
            if (n > 134217728)
                throw new InvalidDataException();
            byte[] buf = new byte[n];
            if (ZSTD_decompress(buf, (UIntPtr)n, src, (UIntPtr)src.Length).ToUInt64() != n)
                throw new InvalidDataException();
            return new MemoryStream(buf);
        }

        public void Read(FileInfo f, int kind)
        {
            bool z = f.Name.EndsWith(".zst");
            if (f.CreationTimeUtc == Birth && Edit == f.LastWriteTimeUtc && Size == f.Length)
                return;
            if (z || f.CreationTimeUtc != Birth || f.Length <= Pos)
            {
                Items.Clear();
                Snapshot = null;
                Pos = 0;
            }

            using (var fs = z ? Unpack(f.FullName) : new FileStream(f.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                fs.Position = Pos;
                var buf = new byte[65536];
                int n;
                var line = new MemoryStream();
                bool skip = false;
                while ((n = fs.Read(buf, 0, buf.Length)) > 0)
                {
                    int start = 0;
                    for (int i = 0; i <= n; i++)
                    {
                        if (i < n && buf[i] != 10)
                            continue;
                        if (line.Length + i - start > 16777216)
                            skip = true;
                        if (!skip)
                            line.Write(buf, start, i - start);
                        if (i == n)
                            break;
                        if (!skip && line.Length > 0)
                        {
                            var str = Encoding.UTF8.GetString(line.GetBuffer(), 0, (int)line.Length).TrimStart('\uFEFF');
                            try
                            {
                                if (kind == 0)
                                {
                                    if (str.Contains("\"token_count\""))
                                    {
                                        var q = Quota.Codex(str, false);
                                        if (q != null && (Snapshot == null || q.At >= Snapshot.At))
                                            Snapshot = q;
                                    }
                                }
                                else
                                {
                                    var t = Turn.Read(str, kind);
                                    if (t != null && t.At > DateTime.Now.AddDays(-7))
                                        Items.Add(t);
                                }
                            }
                            catch (ArgumentException)
                            {
                            }
                            catch (InvalidOperationException)
                            {
                            }
                            catch (FormatException)
                            {
                            }
                        }

                        skip = false;
                        line.SetLength(0);
                        start = i + 1;
                        Pos = fs.Position - n + start;
                    }
                }
            }

            Birth = f.CreationTimeUtc;
            Edit = f.LastWriteTimeUtc;
            Size = f.Length;
        }
    }

    class Scanner
    {
        Dictionary<string, Tail> files = new Dictionary<string, Tail>(StringComparer.OrdinalIgnoreCase);
        public int Errors;
        public int Count
        {
            get
            {
                return files.Count;
            }
        }

        public static IEnumerable<FileInfo> Paths(string root, int kind)
        {
            if (!Directory.Exists(root))
                yield break;
            if (kind != 0)
            {
                foreach (var dir in Directory.EnumerateDirectories(root))
                {
                    var f = new FileInfo(Path.Combine(dir, @".system_generated\logs\transcript.jsonl"));
                    if (f.Exists && f.LastWriteTime >= DateTime.Now.AddDays(-7))
                        yield return f;
                }
            }
            else
            {
                var stack = new Stack<string>();
                stack.Push(root);
                while (stack.Count > 0)
                {
                    var d = new DirectoryInfo(stack.Pop());
                    FileInfo[] fs;
                    try
                    {
                        fs = d.GetFiles("*.jsonl*");
                        foreach (var child in d.GetDirectories())
                            if ((child.Attributes & FileAttributes.ReparsePoint) == 0)
                                stack.Push(child.FullName);
                    }
                    catch (UnauthorizedAccessException)
                    {
                        continue;
                    }
                    catch (IOException)
                    {
                        continue;
                    }

                    foreach (var f in fs)
                        if (f.Name.EndsWith(".jsonl") || f.Name.EndsWith(".jsonl.zst"))
                            yield return f;
                }
            }
        }

        public void Scan(IEnumerable<FileInfo> paths, int source)
        {
            Errors = 0;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var f in paths)
            {
                seen.Add(f.FullName);
                Tail t;
                if (!files.TryGetValue(f.FullName, out t))
                    files[f.FullName] = t = new Tail();
                try
                {
                    t.Read(f, source);
                }
                catch (Exception)
                {
                    Errors++;
                }
            }

            foreach (var key in files.Keys.Where(k => !seen.Contains(k)).ToList())
                files.Remove(key);
        }

        public IEnumerable<Turn> Turns()
        {
            return files.Values.SelectMany(t => t.Items);
        }

        public Quota Latest(string root)
        {
            Scan(Paths(root, 0).OrderByDescending(x => x.LastWriteTimeUtc).Take(24), 0);
            return files.Values.Select(x => x.Snapshot).Where(q => q != null).OrderByDescending(q => q.At).FirstOrDefault();
        }
    }
}
