using System;
using System.Linq;
using System.IO;
using System.Globalization;
using System.Text;
using System.Diagnostics;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Generic;
using Obj = System.Collections.Generic.Dictionary<string, object>;

namespace BM
{
    class Slice
    {
        public double Left = -1;
        public DateTime Reset;
        public bool Expired
        {
            get
            {
                return Reset != DateTime.MinValue && Reset <= DateTime.Now;
            }
        }

        public string Label
        {
            get
            {
                return Expired ? "待更新" : Left < 0 ? "—" : Left == 0 ? "已用尽 0%" : Left < 1 ? "<1%" : Math.Round(Left, MidpointRounding.AwayFromZero) + "%";
            }
        }

        public string TimeLeft
        {
            get
            {
                var d = Reset - DateTime.Now;
                if (d.TotalSeconds <= 0)
                    return "";
                return d.TotalDays >= 1 ? d.Days + "天" + d.Hours + "小时" : d.TotalHours >= 1 ? d.Hours + "小时" + d.Minutes + "分" : Math.Max(1, d.Minutes) + "分";
            }
        }
    }

    class Amount
    {
        public string Unit;
        public double Value, Gift, Top;
        public string ValueLabel(double x)
        {
            return Unit == "CNY" ? "¥" + x.ToString("0.00") : Unit == "USD" ? J.Money(x) : x.ToString("0.####") + " " + Unit;
        }

        public string Estimate(Provider p, out string note)
        {
            var t = DateTime.UtcNow.AddHours(8);
            bool peak = p.Period == 2 || (p.Period == 0 && t.DayOfWeek != DayOfWeek.Saturday && t.DayOfWeek != DayOfWeek.Sunday && ((t.Hour >= 9 && t.Hour < 12) || (t.Hour >= 14 && t.Hour < 18)));
            double rate = Unit == "USD" ? (p.Model == 0 ? .1812 : .6688) : (p.Model == 0 ? 1.208 : 4.56);
            note = (p.Model == 0 ? "deepseek-flash" : "deepseek-v4-pro") + " · " + (peak ? "高峰" : "空闲") + " · 8:2 / 50% 缓存";
            return Unit == "USD" || Unit == "CNY" ? "~" + J.K(Math.Max(0, Value) * 1e6 / rate / (peak ? 2 : 1)) + " tokens" : "—";
        }
    }

    class Quota
    {
        public DateTime At = DateTime.Now;
        public string Plan = "", Extra = "—", Via = "";
        public Dictionary<string, Slice> Parts = new Dictionary<string, Slice>();
        public List<Amount> Money = new List<Amount>();
        public Slice Get(string k)
        {
            return Parts.ContainsKey(k) ? Parts[k] : new Slice();
        }

        public bool Expired
        {
            get
            {
                return Parts.Values.Any(x => x.Expired);
            }
        }

        public string Preview()
        {
            return Money.Count > 0 ? string.Join("  ", Money.Select(m => m.ValueLabel(m.Value))) : Plan + "  " + string.Join("  ", Parts.Select(x => x.Key.Replace("43200", "30 天").Replace("10080", "每周").Replace("300", "5h") + " " + x.Value.Label));
        }

        public static Quota AG(string raw)
        {
            var x = J.Parse(raw);
            var d = J.At(x, "command.data") ?? J.At(x, "data") ?? x;
            var q = new Quota
            {
                Plan = J.S(d, "plan_name"),
                Via = "agy"
            };
            foreach (var g in J.At(d, "groups") as object[] ?? new object[0])
                foreach (var b in J.At(g, "buckets") as object[] ?? new object[0])
                {
                    string id = J.S(b, "id"), w = J.S(b, "window");
                    if (!new[]
                    {
                        "gemini-weekly",
                        "gemini-5h",
                        "3p-weekly",
                        "3p-5h"
                    }.Contains(id) || (w != "" && !id.EndsWith("-" + w)))
                        continue;
                    double f = J.N(b, "remaining_fraction");
                    q.Parts[id] = new Slice
                    {
                        Left = f < 0 || f > 1 ? -1 : f * 100,
                        Reset = f == 1 && J.S(b, "reset_time").StartsWith("1970-01-01") ? DateTime.MinValue : J.Time(J.S(b, "reset_time"))
                    };
                }

            return q.Parts.Count == 0 ? null : q;
        }

        public static Quota Codex(string raw, bool live)
        {
            var x = J.Parse(raw);
            var q = new Quota
            {
                Via = live ? "app-server" : "本地日志"
            };
            object lim;
            if (live)
            {
                object d = J.At(x, "result") ?? x;
                lim = J.At(d, "rateLimitsByLimitId.codex") ?? J.At(d, "rateLimits");
                if (J.S(lim, "limitId") != "" && J.S(lim, "limitId") != "codex")
                    return null;
            }
            else
            {
                lim = J.At(x, "payload.rate_limits");
                q.At = J.Time(J.S(x, "timestamp"));
                if (J.S(x, "type") != "event_msg" || J.S(x, "payload.type") != "token_count" || J.S(lim, "limit_id") != "codex" || q.At == DateTime.MinValue)
                    return null;
            }

            q.Plan = CultureInfo.InvariantCulture.TextInfo.ToTitleCase(J.S(lim, live ? "planType" : "plan_type"));
            string credits = J.S(lim, "credits.balance");
            double money;
            if (object.Equals(J.At(lim, "credits.unlimited"), true))
                q.Extra = "不限";
            else if (double.TryParse(credits, NumberStyles.Float, CultureInfo.InvariantCulture, out money) && money >= 0 && !double.IsInfinity(money))
                q.Extra = J.Money(money);
            foreach (string key in new[]
            {
                "primary",
                "secondary"
            }

            )
            {
                var o = J.At(lim, key);
                double dur = J.N(o, live ? "windowDurationMins" : "window_minutes");
                if (dur != 300 && dur != 10080 && dur != 43200)
                    continue;
                double used = J.N(o, live ? "usedPercent" : "used_percent"), epoch = J.N(o, live ? "resetsAt" : "resets_at");
                q.Parts[dur.ToString("0")] = new Slice
                {
                    Left = used >= 0 && used <= 100 ? 100 - used : -1,
                    Reset = epoch >= 0 && epoch < 253402300799 ? DateTimeOffset.FromUnixTimeSeconds((long)epoch).LocalDateTime : DateTime.MinValue
                };
            }

            return q.Parts.Count == 0 ? null : q;
        }

        public static Quota Balance(string raw, Provider p)
        {
            var root = J.Parse(raw);
            var q = new Quota
            {
                Plan = "API",
                Via = "GET"
            };
            if (p.Custom)
            {
                double n = J.N(root, p.Field, double.NaN) / p.Div;
                if (double.IsNaN(n) || double.IsInfinity(n))
                    throw new InvalidDataException("余额字段不是数值，请核对 JSON 路径");
                q.Money.Add(new Amount { Unit = p.Unit, Value = n });
            }
            else
            {
                foreach (var row in J.At(root, "balance_infos") as object[] ?? new object[0])
                {
                    var unit = J.S(row, "currency");
                    double v = J.N(row, "total_balance", double.NaN);
                    if (unit.Length == 0 || double.IsNaN(v))
                        continue;
                    q.Money.Add(new Amount { Unit = unit, Value = v, Top = J.N(row, "topped_up_balance", 0), Gift = J.N(row, "granted_balance", 0) });
                }

                if (q.Money.Count == 0)
                    throw new InvalidDataException("未返回有效余额");
                if (q.Money.Any(a => a.Value != 0))
                    q.Money.RemoveAll(a => a.Value == 0);
            }

            return q;
        }
    }

    class QueryError : Exception
    {
        public int Code;
        public int Delay;
        public QueryError(string text, int code = 0, int delay = 0) : base(text)
        {
            Code = code;
            Delay = delay;
        }
    }

    static class Providers
    {
        public static string Binary(Provider a)
        {
            if (a.Bin != "")
                return File.Exists(a.Bin) ? a.Bin : null;
            bool cx = a.Id == "cx";
            string exe = cx ? "codex.exe" : "agy.exe";
            var candidates = new List<string>();
            if (cx)
            {
                candidates.Add(Environment.GetEnvironmentVariable("CODEX_BIN"));
                var bin = Path.Combine(J.Local, @"OpenAI\Codex\bin");
                if (Directory.Exists(bin))
                    candidates.AddRange(Directory.GetFiles(bin, exe, SearchOption.AllDirectories).OrderByDescending(File.GetLastWriteTimeUtc));
            }
            else
            {
                candidates.Add(Antigravity.Find());
                candidates.Add(Path.Combine(J.Local, @"Programs\antigravity\resources\bin\agy.exe"));
                candidates.Add(Path.Combine(J.Home, @".gemini\antigravity\bin\agy.exe"));
                candidates.Add(Path.Combine(J.Home, @".gemini\antigravity-cli\bin\agy.exe"));
            }

            var dirs = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';').Concat(new[] { Path.Combine(J.Home, @".local\bin"), Path.Combine(J.Home, @"AppData\Roaming\npm"), Path.Combine(J.Home, @".cargo\bin"), Path.Combine(J.Local, @"Microsoft\WinGet\Links") });
            foreach (var item in dirs)
            {
                string d = item.Trim().Trim('"');
                if (string.IsNullOrEmpty(d) || d.IndexOfAny(Path.GetInvalidPathChars()) >= 0 || !Path.IsPathRooted(d))
                    continue;
                candidates.Add(Path.Combine(d, exe));
                if (cx)
                    foreach (string mod in new[]
                    {
                        @"node_modules\@openai\codex",
                        @"node_modules\@openai\codex\node_modules\@openai\codex-win32-x64",
                        @"node_modules\@openai\codex-win32-x64"
                    }

                    )
                        candidates.Add(Path.Combine(d, mod, @"vendor\x86_64-pc-windows-msvc\codex\codex.exe"));
            }

            return candidates.FirstOrDefault(f => !string.IsNullOrEmpty(f) && File.Exists(f) && Path.IsPathRooted(f) && f.EndsWith(".exe", StringComparison.OrdinalIgnoreCase));
        }

        public static Quota Run(Provider a)
        {
            string path = Binary(a);
            bool cx = a.Id == "cx";
            if (path == null)
                throw new QueryError(cx ? "未找到 codex.exe，请在设置中指定" : "未找到 CLI，请检查下载目录");
            var start = new ProcessStartInfo(path, cx ? "app-server" : "usage --json")
            {
                CreateNoWindow = true,
                UseShellExecute = false,
                WorkingDirectory = Path.GetDirectoryName(path),
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8
            };
            if (cx)
                start.EnvironmentVariables["CODEX_HOME"] = J.CodexHome;
            start.EnvironmentVariables.Remove("DEEPSEEK_API_KEY");
            using (var proc = new Process
            {
                StartInfo = start
            }

            )
            {
                if (!cx) Antigravity.Prepare(start);
                using (cx ? null : Antigravity.Guard(path))
                    proc.Start();
                Task<string> agError = null;
                if (cx) proc.BeginErrorReadLine();
                else agError = proc.StandardError.ReadToEndAsync();
                try
                {
                    var result = Task.Run(delegate
                    {
                        if (!cx)
                        {
                            proc.StandardInput.Close();
                            string raw = proc.StandardOutput.ReadToEnd();
                            if (!string.IsNullOrWhiteSpace(raw))
                            {
                                try
                                {
                                    var quota = Quota.AG(raw.TrimStart('\uFEFF'));
                                    if (quota != null) return quota;
                                }
                                catch (ArgumentException) { }
                                catch (InvalidOperationException) { }
                            }
                            throw Antigravity.Explain(raw + "\n" + agError.Result);
                        }

                        var writer = new StreamWriter(proc.StandardInput.BaseStream, new UTF8Encoding(false))
                        {
                            AutoFlush = true,
                            NewLine = "\n"
                        };
                        writer.WriteLine("{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"BurnMeter\",\"version\":\"1.1.0\"}}}");
                        string line;
                        while ((line = proc.StandardOutput.ReadLine()) != null)
                        {
                            if (!line.StartsWith("{"))
                                continue;
                            var x = J.Parse(line);
                            if (J.At(x, "error") != null)
                                throw new QueryError("实时查询失败，请检查 CLI 登录和网络");
                            if (J.N(x, "id") == 1)
                            {
                                writer.WriteLine("{\"method\":\"initialized\",\"params\":{}}");
                                writer.WriteLine("{\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}");
                            }
                            else if (J.N(x, "id") == 2)
                                return Quota.Codex(line, true);
                        }

                        return null;
                    });
                    if (!result.Wait(cx ? 5000 : 18000))
                        throw new QueryError("CLI 读取超时，请检查登录和网络");
                    if (result.Result == null)
                        throw new QueryError(cx ? "未获取实时额度，请检查 Codex 登录和权限" : "未读取到额度，请检查 agy 登录及版本");
                    return result.Result;
                }
                catch (AggregateException ae)
                {
                    if (ae.GetBaseException() is QueryError)
                        throw ae.GetBaseException();
                    throw new QueryError("CLI 返回无效，请检查版本或登录状态");
                }
                finally
                {
                    try
                    {
                        proc.StandardInput.Close();
                    }
                    catch
                    {
                    }

                    try
                    {
                        if (!proc.WaitForExit(350))
                        {
                            proc.Kill();
                            proc.WaitForExit(500);
                        }
                    }
                    catch (InvalidOperationException)
                    {
                    }
                }
            }
        }

        static QueryError HttpError(HttpWebResponse res)
        {
            int code = (int)res.StatusCode;
            if (code >= 300 && code < 400)
                return new QueryError("已阻止接口重定向", code);
            if (code == 401 || code == 403)
                return new QueryError("鉴权失败，请检查 API Key", code);
            if (code == 429)
            {
                string val = res.Headers["Retry-After"];
                int seconds;
                DateTimeOffset dt;
                if (!int.TryParse(val, out seconds))
                    seconds = DateTimeOffset.TryParse(val, out dt) ? (int)Math.Ceiling((dt - DateTimeOffset.Now).TotalSeconds) : 120;
                return new QueryError("请求频繁，稍后重试", code, Math.Max(1, seconds));
            }

            return new QueryError("接口返回 HTTP " + code, code);
        }

        public static Quota Web(Provider p, string draft = null)
        {
            p.Check();
            var key = draft ?? p.Key();
            if (p.Id == "ds" && string.IsNullOrWhiteSpace(key))
                throw new QueryError("请在设置中配置 API Key", 401);
            if (key.Any(c => c < 33 || c > 126))
                throw new QueryError("请检查密钥格式");
            var u = p.Endpoint();
            var req = (HttpWebRequest)WebRequest.Create(u);
            if (u.IsLoopback)
                req.Proxy = null;
            req.Method = "GET";
            req.Accept = "application/json";
            req.AllowAutoRedirect = false;
            req.Timeout = 6500;
            req.ReadWriteTimeout = 5000;
            req.UseDefaultCredentials = false;
            if (key != "")
                req.Headers["Authorization"] = "Bearer " + key;
            using (var timeout = new Timer(_ => req.Abort(), null, 8500, Timeout.Infinite))
                try
                {
                    using (var res = (HttpWebResponse)req.GetResponse())
                    {
                        if ((int)res.StatusCode != 200)
                            throw HttpError(res);
                        using (var stream = res.GetResponseStream())
                        using (var buf = new MemoryStream())
                        {
                            byte[] b = new byte[8192];
                            int n;
                            while ((n = stream.Read(b, 0, b.Length)) > 0)
                            {
                                if (buf.Length + n > 1048576)
                                    throw new QueryError("接口响应过大");
                                buf.Write(b, 0, n);
                            }

                            return Quota.Balance(Encoding.UTF8.GetString(buf.ToArray()).TrimStart('\uFEFF'), p);
                        }
                    }
                }
                catch (WebException ex)
                {
                    using (var res = ex.Response as HttpWebResponse)
                    {
                        if (res != null)
                            throw HttpError(res);
                    }

                    if (ex.Status == WebExceptionStatus.Timeout || ex.Status == WebExceptionStatus.RequestCanceled)
                        throw new QueryError("连接超时，请稍后重试或检查代理");
                    if (ex.Status == WebExceptionStatus.NameResolutionFailure || ex.Status == WebExceptionStatus.ProxyNameResolutionFailure)
                        throw new QueryError("域名解析失败，请检查 DNS 或代理");
                    if (ex.Status == WebExceptionStatus.TrustFailure || ex.Status == WebExceptionStatus.SecureChannelFailure)
                        throw new QueryError("TLS 安全连接失败，请检查系统时间、证书及 .NET 配置");
                    throw new QueryError("连接失败（" + ex.Status + "），请检查网络或代理");
                }
        }

        public static string Error(Exception e)
        {
            e = e.GetBaseException();
            return e is QueryError || e is InvalidDataException ? e.Message : e is System.Security.Cryptography.CryptographicException ? "Windows 密钥保护不可用，请检查用户权限或重新输入" : e is UnauthorizedAccessException ? "访问被拒绝，请检查文件权限" : "读取失败，请检查数据格式及路径";
        }
    }
}
