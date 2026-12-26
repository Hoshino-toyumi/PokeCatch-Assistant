using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("PokeCatch 挂机助手")]
[assembly: AssemblyProduct("PokeCatch 挂机助手")]
[assembly: AssemblyVersion("1.2.4.0")]
[assembly: AssemblyFileVersion("1.2.4.0")]

internal static class Launcher
{
    static readonly UTF8Encoding Utf8Bom = new UTF8Encoding(true, true);

    [STAThread]
    static int Main()
    {
        string logs = null;
        try {
            string exe = Application.ExecutablePath, dir = Path.GetDirectoryName(exe);
            string root = Environment.GetEnvironmentVariable("POKECATCH_DATA");
            if (String.IsNullOrEmpty(root)) root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PokeCatch");
            root = Path.GetFullPath(root);
            string data = Directory.CreateDirectory(Path.Combine(root, "PokeCatch-Data")).FullName;
            // Only a *sharing violation*, never the mere presence of this persistent file, indicates a live owner.
            if (WakeOwner(data)) return 0;
            logs = Directory.CreateDirectory(Path.Combine(data, "Logs")).FullName;
            using (AcquirePublishLock(Path.Combine(data, "launcher.lock"))) {
                if (WakeOwner(data)) return 0;
                string legacy = Path.Combine(dir, "PokeCatch-Data");
                string prefix = legacy.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
                if (!String.Equals(data, legacy, StringComparison.OrdinalIgnoreCase) && !data.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) && Directory.Exists(legacy))
                    MergeLegacy(legacy, data);
                string temp = Directory.CreateDirectory(Path.Combine(data, "Temp")).FullName;
                string app = Path.Combine(data, "app.ps1");
                PublishPayload(app);
                string log = Path.Combine(logs, "console_" + DateTime.Now.ToString("yyyyMMdd_HHmmss_fff") + "_" + Guid.NewGuid().ToString("N") + ".log");
                PruneLogs(logs);
                var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                    "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command \"& $env:POKECATCH_SCRIPT *> $env:POKECATCH_CONSOLE\"");
                start.CreateNoWindow = true; start.UseShellExecute = false; start.WindowStyle = ProcessWindowStyle.Hidden; start.WorkingDirectory = data;
                start.EnvironmentVariables["POKECATCH_SELF"] = exe; start.EnvironmentVariables["POKECATCH_DIR"] = dir;
                start.EnvironmentVariables["POKECATCH_DATA"] = root; start.EnvironmentVariables["POKECATCH_SCRIPT"] = app;
                start.EnvironmentVariables["POKECATCH_CONSOLE"] = log; start.EnvironmentVariables["TEMP"] = temp; start.EnvironmentVariables["TMP"] = temp;
                using (Process child = Process.Start(start)) { if (child == null) throw new IOException("未能启动 Windows PowerShell。"); }
            }
            return 0;
        } catch (Exception ex) {
            if (logs != null) try { File.AppendAllText(Path.Combine(logs, "launcher.log"), DateTime.Now + " " + ex + Environment.NewLine, Utf8Bom); } catch { }
            MessageBox.Show(ex.Message, "PokeCatch 挂机助手", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static bool IsSharingViolation(IOException ex) { int code = ex.HResult & 65535; return code == 32 || code == 33; }
    static bool WakeOwner(string data)
    {
        string path = Path.Combine(data, "instance.lock");
        try { using (File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) { } }
        catch (FileNotFoundException) { return false; }
        catch (IOException ex) {
            if (!IsSharingViolation(ex)) throw;
            using (File.Open(Path.Combine(data, "show.flag"), FileMode.OpenOrCreate, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete)) { }
            return true;
        }
        return false;
    }

    static FileStream AcquirePublishLock(string path)
    {
        Stopwatch timer = Stopwatch.StartNew();
        for (;;) {
            try { return File.Open(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
            catch (IOException ex) { if (!IsSharingViolation(ex) || timer.Elapsed.TotalSeconds > 60) throw; Thread.Sleep(50); }
        }
    }

    static void PublishPayload(string dest)
    {
        string script;
        using (var rd = new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.ps1"), Utf8Bom, true)) script = rd.ReadToEnd();
        byte[] text = Utf8Bom.GetBytes(script), bom = Utf8Bom.GetPreamble();
        byte[] bytes = new byte[bom.Length + text.Length]; Array.Copy(bom, bytes, bom.Length); Array.Copy(text, 0, bytes, bom.Length, text.Length);
        if (File.Exists(dest) && SameBytes(bytes, File.ReadAllBytes(dest))) return;
        string tmp = dest + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try {
            File.WriteAllBytes(tmp, bytes);
            if (File.Exists(dest)) File.Replace(tmp, dest, null); else File.Move(tmp, dest);
        } finally { if (File.Exists(tmp)) File.Delete(tmp); }
    }

    static bool SameBytes(byte[] a, byte[] b)
    {
        if (a.Length != b.Length) return false;
        for (int i = 0; i < a.Length; ++i) if (a[i] != b[i]) return false;
        return true;
    }

    // Keep an existing destination (and conflicting legacy copies) intact. Never follow directory links.
    static void MergeLegacy(string src, string dst)
    {
        if ((File.GetAttributes(src) & FileAttributes.ReparsePoint) != 0) return;
        Directory.CreateDirectory(dst);
        if ((File.GetAttributes(dst) & FileAttributes.ReparsePoint) != 0) return;
        foreach (string f in Directory.GetFiles(src)) {
            string name = Path.GetFileName(f), to = Path.Combine(dst, name);
            if (File.Exists(to) || (File.GetAttributes(f) & FileAttributes.ReparsePoint) != 0) continue;
            File.Move(f, to);
        }
        foreach (string sub in Directory.GetDirectories(src)) MergeLegacy(sub, Path.Combine(dst, Path.GetFileName(sub)));
        if (Directory.GetFileSystemEntries(src).Length == 0) Directory.Delete(src);
    }

    static void PruneLogs(string dir)
    {
        var files = new DirectoryInfo(dir).GetFiles("console_*.log");
        Array.Sort(files, delegate(FileInfo a, FileInfo b) { return b.LastWriteTimeUtc.CompareTo(a.LastWriteTimeUtc); });
        for (int i = 9; i < files.Length; i++) try { files[i].Delete(); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }
}
