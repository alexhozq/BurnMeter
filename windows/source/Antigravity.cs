using System;
using System.Diagnostics;
using System.Security.Cryptography;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Controls;
using System.Linq;

namespace BM
{
    static class Antigravity
    {
        // Exact official Google Windows x64 release, independently matched against the
        // ScoopInstaller/Main manifest and verified with Windows Authenticode before pinning.
        const string Expected = "23A63AC81EAC53B55B62F41638B684A38C80A961A875999E71A14279E6E338582264A270C1FA09871006522839C3AF8DD1E22A980F14E6E6728C90FCED14BB2C";
        internal const string DownloadName = "cli_windows_x64.exe";
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        static extern int SHGetKnownFolderPath(ref Guid folder, uint flags, IntPtr token, out IntPtr result);

        internal static string Downloads()
        {
            var id = new Guid("374DE290-123F-4565-9164-39C4925E467B");
            IntPtr ptr;
            if (SHGetKnownFolderPath(ref id, 0, IntPtr.Zero, out ptr) == 0)
            {
                try { return Marshal.PtrToStringUni(ptr); }
                finally { Marshal.FreeCoTaskMem(ptr); }
            }
            return Path.Combine(J.Home, "Downloads");
        }

        internal static string Find()
        {
            // Do not search the entire download history or run a fuzzy name match.
            var standard = Path.Combine(J.Local, @"agy\bin\agy.exe");
            if (File.Exists(standard)) return standard;
            foreach (var dir in new[] { Downloads(), Path.Combine(J.Home, "Downloads") }.Distinct(StringComparer.OrdinalIgnoreCase))
            {
                if (string.IsNullOrWhiteSpace(dir) || dir.StartsWith(@"\\")) continue;
                var path = Path.Combine(dir, DownloadName);
                if (File.Exists(path)) return path;
            }
            return null;
        }

        internal static bool IsDownload(string path)
        {
            return string.Equals(Path.GetFileName(path), DownloadName, StringComparison.OrdinalIgnoreCase);
        }

        // Keep the verified file open until Windows has created the child process.
        internal static FileStream Guard(string path)
        {
            if (!IsDownload(path)) return null;
            var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 131072, FileOptions.SequentialScan);
            try
            {
                if (file.Length == 335365632)
                {
                    using (var sha = SHA512.Create())
                    {
                        string digest = BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "");
                        if (digest == Expected) return file;
                    }
                }
                throw new QueryError("下载文件与已验证的 1.6.4 不符，已停止运行");
            }
            catch { file.Dispose(); throw; }
        }

        internal static void Prepare(ProcessStartInfo info)
        {
            // Avoid inheriting a paid API-key session instead of subscription auth.
            foreach (string key in new[] { "GEMINI_API_KEY", "GOOGLE_API_KEY", "DEEPSEEK_API_KEY", "OPENAI_API_KEY" })
                info.EnvironmentVariables.Remove(key);
            info.WorkingDirectory = Directory.Exists(J.Dir) ? J.Dir : J.Home;
        }

        internal static QueryError Explain(string message)
        {
            string error = (message ?? "").ToLowerInvariant();
            if (error.Contains("access is denied") || error.Contains("permission denied") || error.Contains("拒绝访问"))
                return new QueryError("CLI 无权访问用户目录，请从 Windows 桌面启动");
            if (error.Contains("unauthenticated") || error.Contains("not logged") || error.Contains("sign in") ||
                error.Contains("log in") || error.Contains("login") || error.Contains("not authenticated") || error.Contains("no credentials"))
                return new QueryError("请先登录 Antigravity CLI", 401);
            if (error.Contains("deadline exceeded") || error.Contains("connect") || error.Contains("timeout") || error.Contains("dns"))
                return new QueryError("连接失败，请检查网络后重试");
            return new QueryError("未收到额度，请检查登录或网络");
        }

        internal static void Login(Provider p)
        {
            var path = Providers.Binary(p);
            if (path == null) throw new QueryError("未找到官方 CLI，请检查下载文件");
            var start = new ProcessStartInfo(path, "login") { UseShellExecute = false, CreateNoWindow = false };
            Prepare(start);
            using (Guard(path))
            using (var process = Process.Start(start))
            {
                if (process == null) throw new QueryError("无法打开登录窗口");
                process.WaitForExit();
                if (process.ExitCode != 0) throw new QueryError("登录未完成，请重试");
            }
        }
    }

    partial class Meter
    {
        bool loginBusy;
        async void LoginAg(Provider p, TextBlock result)
        {
            if (loginBusy) return;
            loginBusy = true;
            var state = StateOf(p);
            try
            {
                if (result != null) { result.Foreground = muted; result.Text = "请在 Google 页面完成登录，随后自动读取额度。"; }
                if (page == 0) Render();
                await Task.Run(() => Antigravity.Login(p));
                state.Q = null;
                state.Note = "";
                state.Blocked = false;
                state.Tried = DateTime.MinValue;
                if (disposed) return;
                if (result != null)
                {
                    result.Text = "登录完成，正在查询…";
                    var q = await Task.Run(() => Providers.Run(p));
                    result.Text = q.Preview();
                }
                else
                {
                    if (!IsVisible) Open();
                    else if (page == 0) Poll(true);
                }
            }
            catch (Exception e)
            {
                if (result != null) { result.Foreground = red; result.Text = Providers.Error(e); }
                else state.Note = Providers.Error(e);
            }
            finally
            {
                loginBusy = false;
                if (!disposed && IsVisible && page == 0) Render();
            }
        }
    }
}