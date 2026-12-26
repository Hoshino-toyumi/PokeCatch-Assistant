# =====================================================================
#  PokeCatch 挂机助手（单文件）
#  - 内置独立 Chrome 内核（首次运行自动下载到 PokeCatch-Data\Kernel）
#  - 使用独立配置目录，完全不影响系统里的 Edge / Chrome 和默认浏览器
#  - 可以用 Google 账号正常登录
#  - 最小化后收进系统托盘，继续后台挂机
#  - 定时备份游戏缓存，可一键恢复
# =====================================================================

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------
#  0. 定位自己，准备目录
# ---------------------------------------------------------------
$SelfPath = $env:POKECATCH_SELF
if ([string]::IsNullOrEmpty($SelfPath)) { $SelfPath = $PSCommandPath }
if ([string]::IsNullOrEmpty($SelfPath)) {
    try { $SelfPath = $MyInvocation.MyCommand.Path } catch { }
}
$SelfDir = $env:POKECATCH_DIR
if ([string]::IsNullOrEmpty($SelfDir) -and -not [string]::IsNullOrEmpty($SelfPath)) {
    $SelfDir = Split-Path -Parent $SelfPath
}
if ([string]::IsNullOrEmpty($SelfDir)) { $SelfDir = (Get-Location).Path }
if ($SelfDir.Length -gt 3) { $SelfDir = $SelfDir.TrimEnd('\') }
# app.ps1 存放在数据目录里，若从那里启动就退回上一级，避免出现 PokeCatch-Data\PokeCatch-Data
if ([IO.Path]::GetFileName($SelfDir) -ieq 'PokeCatch-Data') {
    $parentDir = Split-Path -Parent $SelfDir
    if (-not [string]::IsNullOrEmpty($parentDir)) { $SelfDir = $parentDir }
}

# 数据目录：新版启动器用 POKECATCH_DATA 指向 %LOCALAPPDATA%\PokeCatch，
# 这样 exe 放在任何地方都不会在自己旁边生成文件
$BaseDir = $env:POKECATCH_DATA
if ([string]::IsNullOrEmpty($BaseDir)) { $BaseDir = $SelfDir }
if ($BaseDir.Length -gt 3) { $BaseDir = $BaseDir.TrimEnd('\') }

$DataDir    = Join-Path $BaseDir 'PokeCatch-Data'
$LogDir     = Join-Path $DataDir 'Logs'
$BackupDir  = Join-Path $DataDir 'Backups'
$ProfileDir = Join-Path $DataDir 'BrowserProfile'
$KernelDir  = Join-Path $DataDir 'Kernel'
$KernelHome = Join-Path $KernelDir 'chrome'
$KernelLegacy = Join-Path $KernelDir 'chrome-win64\chrome.exe'
$KernelExe  = $KernelLegacy
$ConfigPath = Join-Path $DataDir 'config.json'
$RuntimePath= Join-Path $DataDir 'runtime.json'
$ShowFlag   = Join-Path $DataDir 'show.flag'
$ToggleFlag = Join-Path $DataDir 'toggle.flag'
$BackupFlag = Join-Path $DataDir 'backup.flag'
$QuitFlag   = Join-Path $DataDir 'quit.flag'
$UpgradeFlag = Join-Path $DataDir 'upgrade.flag'
$ResetSizeFlag = Join-Path $DataDir 'reset-size.flag'
$SetUrlFlag    = Join-Path $DataDir 'set-url.flag'
$LogPath    = Join-Path $LogDir  'app.log'
$BootLog    = Join-Path $LogDir  'boot.log'
$BrowserErrPath = Join-Path $LogDir 'browser.err.log'
$global:ActiveProfile = $ProfileDir

# 在加载 WinForms、检查浏览器或读写配置之前判定单实例。旧版也认识 show.flag。
[void][IO.Directory]::CreateDirectory($DataDir)
$LockPath = Join-Path $DataDir 'instance.lock'
try {
    $global:LockStream = [IO.File]::Open($LockPath, 'OpenOrCreate', 'ReadWrite', 'None')
} catch [IO.IOException] {
    if (($_.Exception.HResult -band 0xffff) -notin 32, 33) { throw }
    # 只检查标记是否存在，因此并发点击无需写内容或持有独占写锁。
    $wake = [IO.File]::Open($ShowFlag, 'OpenOrCreate', 'ReadWrite', ([IO.FileShare]'ReadWrite, Delete'))
    $wake.Dispose()
    exit 0
}

# 把临时目录指到数据目录里：本机 C:\Users\...\Temp 被安全软件/策略拦截，
# 导致 Add-Type 编译时报「对路径 ...\aua5u23r.tmp 的访问被拒绝」。放到工作目录内既能编译，
# 也不会往系统临时目录里写东西。
$TempDir = Join-Path $DataDir 'Temp'
try {
    if (-not (Test-Path -LiteralPath $TempDir)) { New-Item -ItemType Directory -Path $TempDir -Force | Out-Null }
    $env:TEMP = $TempDir
    $env:TMP = $TempDir
} catch { }

foreach ($d in @($DataDir, $LogDir, $BackupDir)) {
    if (-not (Test-Path -LiteralPath $d)) {
        try { New-Item -ItemType Directory -Force -Path $d | Out-Null } catch { }
    }
}

function Write-Boot {
    param([string]$Message)
    try {
        $line = ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message)
        [IO.File]::AppendAllText($BootLog, $line + "`r`n", [Text.Encoding]::UTF8)
    } catch { }
}

function Write-Log {
    param([string]$Message)
    try {
        if ((Test-Path -LiteralPath $LogPath) -and ((Get-Item -LiteralPath $LogPath).Length -gt 4MB)) {
            $old = Join-Path $LogDir 'app.1.log'
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
            Move-Item -LiteralPath $LogPath -Destination $old -Force -ErrorAction SilentlyContinue
        }
        $line = ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message)
        [IO.File]::AppendAllText($LogPath, $line + "`r`n", [Text.Encoding]::UTF8)
    } catch { }
}

Write-Boot '--- start ---'
Write-Boot ('self=' + $SelfPath)

# ---------------------------------------------------------------
#  1. 配置
# ---------------------------------------------------------------
function New-DefaultConfig {
    [pscustomobject]@{
        Url                = 'https://pokecatch-online.app/'
        Browser            = 'kernel'
        MinimizeToTray     = $true
        StartMinimized     = $false
        AutoBackupMinutes  = 10
        BackupKeep         = 8
        AutoRelaunch       = $false
        WindowWidth        = 1280
        WindowHeight       = 860
        ExtraArgs          = ''
        KernelArgs         = ''
        HotkeyEnabled      = $true
        UserWidth          = 0              # 上次退出时记住的窗口宽度（0=用 WindowWidth）
        UserHeight         = 0              # 上次退出时记住的窗口高度（0=用 WindowHeight）
        LowModeMinutes     = 5              # 隐藏多少分钟后进入低占用模式
        LowModeTrimMinutes = 10             # 低占用模式下每隔多少分钟再回收一次内存
    }
}

function Load-Config {
    $def = New-DefaultConfig
    $cfg = $null
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
        } catch {
            Write-Log ('config.json 解析失败，使用默认配置: ' + $_.Exception.Message)
            $cfg = $null
        }
    }
    if ($null -eq $cfg) { $cfg = $def }
    foreach ($name in $def.PSObject.Properties.Name) {
        if (-not ($cfg.PSObject.Properties.Name -contains $name)) {
            $cfg | Add-Member -NotePropertyName $name -NotePropertyValue $def.$name -Force
        }
    }
    return $cfg
}

function Save-Config {
    param($cfg)
    try {
        $cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
    } catch {
        Write-Log ('保存配置失败: ' + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------
#  2. Win32 辅助（枚举窗口、显隐、枚举进程内窗口）
# ---------------------------------------------------------------
$win32Source = @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

[StructLayout(LayoutKind.Sequential)]
public struct RECT
{
    public int Left;
    public int Top;
    public int Right;
    public int Bottom;
}

public static class PCWin
{
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr hWnd);

    // 窗口内容区尺寸（chrome 的 --window-size 记录的就是内容区，回放用它才一致）
    public static int ClientW(IntPtr h)
    {
        RECT r;
        if (GetClientRect(h, out r)) return r.Right - r.Left;
        return 0;
    }
    public static int ClientH(IntPtr h)
    {
        RECT r;
        if (GetClientRect(h, out r)) return r.Bottom - r.Top;
        return 0;
    }
    // 这台机器的显示缩放（125% → 1.25）：chrome 的 --window-size 用的是 DIP，
    // 而 GetWindowRect 返回的是物理像素，两者必须换算，否则每次启动都会按缩放比例放大。
    public static double ScaleOf(IntPtr h)
    {
        try
        {
            uint dpi = GetDpiForWindow(h);
            if (dpi >= 48 && dpi <= 480) return dpi / 96.0;
        }
        catch { }
        return 1.0;
    }
    // 只改尺寸、不动位置/层级/焦点：SWP_NOMOVE|SWP_NOZORDER|SWP_NOACTIVATE
    public static bool Resize(IntPtr h, int w, int ht)
    {
        return SetWindowPos(h, IntPtr.Zero, 0, 0, w, ht, 0x0001 | 0x0004 | 0x0010);
    }

    public static int OuterW(IntPtr h)
    {
        RECT r;
        if (GetWindowRect(h, out r)) return r.Right - r.Left;
        return 0;
    }
    public static int OuterH(IntPtr h)
    {
        RECT r;
        if (GetWindowRect(h, out r)) return r.Bottom - r.Top;
        return 0;
    }

    // 控制窗口是否出现在任务栏：on=true 时窗口在任务栏有独立按钮（前台可见时用），
    // on=false 时摘掉任务栏按钮（隐藏到托盘时用）。只动当前这个游戏窗口，
    // 不会影响用户自己的 Edge/Chrome 图标。
    public static bool SetTaskbar(IntPtr h, bool on)
    {
        try
        {
            const int GWL_EXSTYLE = -20;
            const int WS_EX_TOOLWINDOW = 0x80;
            const int WS_EX_APPWINDOW = 0x40000;
            const uint SWP_NOSIZE = 0x1, SWP_NOMOVE = 0x2, SWP_NOZORDER = 0x4, SWP_NOACTIVATE = 0x10, SWP_FRAMECHANGED = 0x20;
            int ex = GetWindowLong(h, GWL_EXSTYLE);
            if (on) { ex = (ex & ~WS_EX_TOOLWINDOW) | WS_EX_APPWINDOW; }
            else { ex = (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW; }
            SetWindowLong(h, GWL_EXSTYLE, ex);
            SetWindowPos(h, IntPtr.Zero, 0, 0, 0, 0, SWP_NOSIZE | SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
            try
            {
                ITaskbarList tl = (ITaskbarList)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("56FDF344-FD6D-11d0-958A-006097C9A090")));
                tl.HrInit();
                if (on) { tl.AddTab(h); } else { tl.DeleteTab(h); }
            }
            catch { }
            return true;
        }
        catch { return false; }
    }

    public static string Title(IntPtr h)
    {
        StringBuilder sb = new StringBuilder(512);
        GetWindowText(h, sb, 512);
        return sb.ToString();
    }

    public static string ClassOf(IntPtr h)
    {
        StringBuilder sb = new StringBuilder(256);
        GetClassName(h, sb, 256);
        return sb.ToString();
    }

    public static uint PidOf(IntPtr h)
    {
        uint p;
        GetWindowThreadProcessId(h, out p);
        return p;
    }

    public static IntPtr[] FindWindows(uint[] pids, string classPart)
    {
        List<IntPtr> list = new List<IntPtr>();
        EnumProc cb = delegate(IntPtr h, IntPtr l)
        {
            if (!IsWindowVisible(h)) return true;
            if (Title(h).Length == 0) return true;
            if (classPart != null && classPart.Length > 0)
            {
                if (ClassOf(h).IndexOf(classPart, StringComparison.OrdinalIgnoreCase) < 0) return true;
            }
            if (pids != null && pids.Length > 0)
            {
                uint p = PidOf(h);
                bool ok = false;
                for (int i = 0; i < pids.Length; i++) { if (pids[i] == p) { ok = true; break; } }
                if (!ok) return true;
            }
            list.Add(h);
            return true;
        };
        EnumWindows(cb, IntPtr.Zero);
        return list.ToArray();
    }
}

[ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ITaskbarList
{
    void HrInit();
    void AddTab(IntPtr hWnd);
    void DeleteTab(IntPtr hWnd);
    void ActivateTab(IntPtr hWnd);
    void SetActiveAlt(IntPtr hWnd);
}

// 进程树操作：低占用模式用（降优先级 + 回收工作集）
public static class PCProc
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct PROCESSENTRY32
    {
        public int dwSize;
        public int cntUsage;
        public int th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public int th32ModuleID;
        public int cntThreads;
        public int th32ParentProcessID;
        public int pcPriClassBase;
        public int dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
    }

    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(int flags, int pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Process32First(IntPtr snap, ref PROCESSENTRY32 pe);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Process32Next(IntPtr snap, ref PROCESSENTRY32 pe);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetPriorityClass(IntPtr h, int cls);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetProcessWorkingSetSize(IntPtr h, IntPtr min, IntPtr max);

    const int PROCESS_SET_QUOTA = 0x0100;
    const int PROCESS_SET_INFORMATION = 0x0200;
    const int PROCESS_QUERY_INFORMATION = 0x0400;
    const int ACCESS = PROCESS_SET_QUOTA | PROCESS_SET_INFORMATION | PROCESS_QUERY_INFORMATION;

    // 返回 rootPid 及其所有子孙进程
    public static int[] Tree(int rootPid)
    {
        List<int> pids = new List<int>();
        List<int> parents = new List<int>();
        IntPtr snap = CreateToolhelp32Snapshot(0x2, 0);
        if (snap == IntPtr.Zero) return new int[0];
        try
        {
            PROCESSENTRY32 pe = new PROCESSENTRY32();
            pe.dwSize = Marshal.SizeOf(typeof(PROCESSENTRY32));
            if (Process32First(snap, ref pe))
            {
                do
                {
                    pids.Add(pe.th32ProcessID);
                    parents.Add(pe.th32ParentProcessID);
                }
                while (Process32Next(snap, ref pe));
            }
        }
        finally { CloseHandle(snap); }

        List<int> result = new List<int>();
        result.Add(rootPid);
        bool added = true;
        while (added)
        {
            added = false;
            for (int i = 0; i < pids.Count; i++)
            {
                if (result.Contains(pids[i])) continue;
                if (result.Contains(parents[i])) { result.Add(pids[i]); added = true; }
            }
        }
        return result.ToArray();
    }

    // 0=成功 其它=Win32 错误码
    public static int SetPriority(int pid, int cls)
    {
        IntPtr h = OpenProcess(ACCESS, false, pid);
        if (h == IntPtr.Zero) return Marshal.GetLastWin32Error();
        try { return SetPriorityClass(h, cls) ? 0 : Marshal.GetLastWin32Error(); }
        finally { CloseHandle(h); }
    }

    public static int Trim(int pid)
    {
        IntPtr h = OpenProcess(ACCESS, false, pid);
        if (h == IntPtr.Zero) return Marshal.GetLastWin32Error();
        try { return SetProcessWorkingSetSize(h, new IntPtr(-1), new IntPtr(-1)) ? 0 : Marshal.GetLastWin32Error(); }
        finally { CloseHandle(h); }
    }
}

[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct TrayIconData
{
    public int cbSize;
    public IntPtr hWnd;
    public uint uID;
    public uint uFlags;
    public uint uCallbackMessage;
    public IntPtr hIcon;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szTip;
    public uint dwState;
    public uint dwStateMask;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string szInfo;
    public uint uVersion;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string szInfoTitle;
    public uint dwInfoFlags;
    public Guid guidItem;
    public IntPtr hBalloonIcon;
}

public static class TrayProbe
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Shell_NotifyIcon(uint msg, ref TrayIconData data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowEx(uint exStyle, string cls, string name, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr proc, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true, EntryPoint = "GetTokenInformation")] static extern bool GetTokenInformation2(IntPtr token, int cls, IntPtr buf, int len, out int ret);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthority(IntPtr sid, uint idx);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthorityCount(IntPtr sid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    public static string MyIL()
    {
        IntPtr t;
        if (!OpenProcessToken(GetCurrentProcess(), 0x0008, out t)) return "il-openfail=" + Marshal.GetLastWin32Error();
        int ret = 0;
        IntPtr buf = Marshal.AllocHGlobal(256);
        string res;
        if (GetTokenInformation2(t, 25, buf, 256, out ret))
        {
            IntPtr sid = Marshal.ReadIntPtr(buf, 0);
            int n = Marshal.ReadByte(GetSidSubAuthorityCount(sid)) - 1;
            int v = Marshal.ReadInt32(GetSidSubAuthority(sid, (uint)n));
            res = v == 0x1000 ? "Low" : v == 0x2000 ? "Medium" : v == 0x3000 ? "High" : ("0x" + v.ToString("X"));
        }
        else res = "il-fail=" + Marshal.GetLastWin32Error();
        Marshal.FreeHGlobal(buf);
        CloseHandle(t);
        return res;
    }

    public static string Probe()
    {
        IntPtr hwnd = IntPtr.Zero;
        try
        {
            hwnd = CreateWindowEx(0x00000080, "STATIC", "PokeTrayProbe", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
            if (hwnd == IntPtr.Zero) return "no-window err=" + Marshal.GetLastWin32Error();
            TrayIconData nd = new TrayIconData();
            nd.cbSize = Marshal.SizeOf(typeof(TrayIconData));
            nd.hWnd = hwnd;
            nd.uID = 4321;
            nd.uFlags = 0x1 | 0x40;
            nd.szTip = "PokeTrayProbe";
            nd.uVersion = 4;
            bool ok = Shell_NotifyIcon(0, ref nd);
            int err = Marshal.GetLastWin32Error();
            if (ok) { nd.uFlags = 0; Shell_NotifyIcon(2, ref nd); }
            return "ok=" + ok + " err=" + err;
        }
        catch (Exception ex) { return "exception=" + ex.Message; }
        finally { if (hwnd != IntPtr.Zero) DestroyWindow(hwnd); }
    }
}
'@

Write-Boot 'compile win32'
$global:Sw = [System.Diagnostics.Stopwatch]::StartNew()
# 把 C# 窗口控制模块编译结果缓存成 dll：Windows PowerShell 首次 Add-Type 要 1~3 秒，
# 缓存后只做一次程序集加载，后续启动明显更快。源码变了（哈希变化）会自动重新编译。
$CacheDir = Join-Path $DataDir 'Cache'
$win32Hash = ''
try { [void][System.IO.Directory]::CreateDirectory($CacheDir) } catch { }
try {
    $sha1 = [System.Security.Cryptography.SHA1]::Create()
    $win32Hash = -join ($sha1.ComputeHash([Text.Encoding]::UTF8.GetBytes($win32Source)) | ForEach-Object { $_.ToString('x2') })
    $sha1.Dispose()
} catch { $win32Hash = '' }
$win32Dll = ''
if ($win32Hash.Length -ge 16) { $win32Dll = Join-Path $CacheDir ('PCWin_' + $win32Hash.Substring(0, 16) + '.dll') }
# 某些盘符（比如映射盘/被安全策略标记的卷）上 Add-Type -Path 加载 dll 会报
# 「不支持操作 HRESULT 0x80131515」。这种情况记一个标记，之后启动直接内存编译，避免每次白试。
$noDllCache = Test-Path -LiteralPath (Join-Path $CacheDir 'no-dll-cache')
if ($noDllCache) { $win32Dll = '' }
$win32Ok = $false
if ($win32Dll -ne '' -and (Test-Path -LiteralPath $win32Dll)) {
    try {
        Add-Type -Path $win32Dll -ErrorAction Stop | Out-Null
        $win32Ok = $true
        Write-Boot ('win32 ok (cached, ' + $global:Sw.ElapsedMilliseconds + 'ms)')
    } catch {
        Write-Boot ('win32 缓存加载失败: ' + $_.Exception.Message)
        $win32Ok = $false
    }
}
if (-not $win32Ok -and $win32Dll -ne '') {
    $saved = $false
    try {
        Add-Type -TypeDefinition $win32Source -Language CSharp -OutputAssembly $win32Dll -ErrorAction Stop | Out-Null
        $saved = $true
    } catch { $saved = $false }
    if ($saved) {
        try {
            Add-Type -Path $win32Dll -ErrorAction Stop | Out-Null
            $win32Ok = $true
            Write-Boot ('win32 ok (compiled+saved, ' + $global:Sw.ElapsedMilliseconds + 'ms)')
            try {
                Get-ChildItem -LiteralPath $CacheDir -Filter 'PCWin_*.dll' -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -ne $win32Dll } | Remove-Item -Force -ErrorAction SilentlyContinue
            } catch { }
        } catch {
            Write-Boot ('win32 缓存 dll 无法加载，后续改用内存编译: ' + $_.Exception.Message)
            try { [IO.File]::WriteAllText((Join-Path $CacheDir 'no-dll-cache'), '1', [Text.Encoding]::UTF8) } catch { }
            $win32Ok = $false
        }
    }
}
if (-not $win32Ok) {
    try {
        Add-Type -TypeDefinition $win32Source -Language CSharp -ErrorAction Stop | Out-Null
        Write-Boot ('win32 ok (compiled, ' + $global:Sw.ElapsedMilliseconds + 'ms)')
    } catch {
        $msg = $_.Exception.Message
        Write-Boot ('win32 编译失败: ' + $msg)
        Write-Boot ('TEMP=' + $env:TEMP)
        try { [System.IO.File]::AppendAllText($BootLog, ('[' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '] ' + $_.ScriptStackTrace + "`r`n"), [Text.Encoding]::UTF8) } catch { }
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [void][System.Windows.Forms.MessageBox]::Show(
                ("启动失败：程序无法编译窗口控制模块。" + "`r`n`r`n" + $msg + "`r`n`r`n临时目录：" + $env:TEMP + "`r`n日志：" + $BootLog),
                'PokeCatch 挂机助手', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        } catch { }
        exit 1
    }
}
try { Write-Boot ('托盘探测: ' + [TrayProbe]::Probe() + ' IL=' + [TrayProbe]::MyIL()) } catch { Write-Boot ('托盘探测失败: ' + $_.Exception.Message) }

# ---------------------------------------------------------------
#  3. 浏览器启动 / 窗口管理
# ---------------------------------------------------------------
$global:AppProc = $null
$global:AppHwnd = [IntPtr]::Zero
$global:Config  = $null
$global:Notify  = $null
$global:WantExit = $false
$global:WantShow = $false
$global:WantHide = $false
$global:WantBackup = $false
$global:WantRestore = $false
$global:WantOpen = ''
$global:WantStartup = $false
$global:WantRelaunch = $false
$global:TrayHidden = $false
$global:HideHintShown = $false
$global:HotkeyDown = $false
$global:WantToggle = $false
$global:WantResetSize = $false
$global:WantSetUrl = $false
$global:TickCount = 0
$global:LowMode = $false
$global:LowLastTrim = Get-Date
$global:HiddenSince = $null
$global:LastSizeSave = Get-Date

$ChromeSetupUrl = 'https://dl.google.com/chrome/install/ChromeStandaloneSetup64.exe'

function Find-Node {
    $list = @()
    if ($env:ProgramFiles) { $list += (Join-Path $env:ProgramFiles 'nodejs\node.exe') }
    $pf86 = ${env:ProgramFiles(x86)}
    if ($pf86) { $list += (Join-Path $pf86 'nodejs\node.exe') }
    if ($env:LOCALAPPDATA) { $list += (Join-Path $env:LOCALAPPDATA 'Programs\nodejs\node.exe') }
    foreach ($p in $list) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    try {
        $g = Get-Command node.exe -ErrorAction SilentlyContinue
        if ($g -and $g.Source) { return $g.Source }
    } catch { }
    return $null
}

function Find-Tar {
    $cands = @()
    if ($env:WINDIR) { $cands += (Join-Path $env:WINDIR 'system32\tar.exe') }
    $cands += 'C:\Windows\System32\tar.exe'
    foreach ($p in $cands) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    try {
        $g = Get-Command tar.exe -ErrorAction SilentlyContinue
        if ($g -and $g.Source) { return $g.Source }
    } catch { }
    return $null
}

function Find-KernelExe {
    # 返回内置内核 chrome.exe 的路径；没有返回 $null
    try {
        if ($KernelHome -and (Test-Path -LiteralPath $KernelHome)) {
            $hit = Get-ChildItem -LiteralPath $KernelHome -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending |
                ForEach-Object { Join-Path $_.FullName 'chrome.exe' } |
                Where-Object { Test-Path -LiteralPath $_ } |
                Select-Object -First 1
            if ($hit) { return $hit }
        }
    } catch { }
    if ($KernelLegacy -and (Test-Path -LiteralPath $KernelLegacy)) { return $KernelLegacy }
    return $null
}

function Split-SevenZipTail {
    # 把「7z 自解压 exe」里 7z 数据之后的部分原样切出来，得到可以直接解压的 .7z
    param([string]$Source, [string]$Dest)
    $fs = $null
    try {
        $fs = [IO.File]::OpenRead($Source)
        $chunk = 8388608
        $buf = New-Object byte[] $chunk
        $pos = 0
        $found = -1
        while ($true) {
            $n = $fs.Read($buf, 0, $chunk)
            if ($n -lt 6) { break }
            $limit = $n - 6
            $idx = 0
            while ($true) {
                $i = [Array]::IndexOf($buf, [byte]0x37, $idx)
                if ($i -lt 0 -or $i -gt $limit) { break }
                if ($buf[$i + 1] -eq 0x7A -and $buf[$i + 2] -eq 0xBC -and $buf[$i + 3] -eq 0xAF -and $buf[$i + 4] -eq 0x27 -and $buf[$i + 5] -eq 0x1C) {
                    $found = $pos + $i
                    break
                }
                $idx = $i + 1
            }
            if ($found -ge 0) { break }
            $pos += $n
            [void]$fs.Seek(($pos - 5), [IO.SeekOrigin]::Begin)
            $pos -= 5
        }
        $fs.Close()
        $fs = $null
        if ($found -lt 0) {
            Write-Log ('文件里没有找到 7z 数据：' + $Source)
            return $false
        }
        $fs = [IO.File]::OpenRead($Source)
        [void]$fs.Seek($found, [IO.SeekOrigin]::Begin)
        $out = [IO.File]::Create($Dest)
        $fs.CopyTo($out)
        $out.Close()
        $fs.Close()
        $fs = $null
        Write-Log ('已切出 7z 数据：偏移=' + $found + ' → ' + (Split-Path -Leaf $Dest) + ' ' + [math]::Round(((Get-Item -LiteralPath $Dest).Length / 1MB), 1) + 'MB')
        return $true
    } catch {
        Write-Log ('切出 7z 数据失败：' + $_.Exception.Message)
        if ($fs) { try { $fs.Close() } catch { } }
        return $false
    }
}

function Expand-WithTar {
    param([string]$TarPath, [string]$Archive, [string]$Dest)
    if (-not (Test-Path -LiteralPath $Dest)) { New-Item -ItemType Directory -Force -Path $Dest | Out-Null }
    try {
        $p = Start-Process -FilePath $TarPath -ArgumentList @('-xf', ('"' + $Archive + '"'), '-C', ('"' + $Dest + '"')) -WindowStyle Hidden -PassThru -Wait
        if ($p.ExitCode -ne 0) {
            Write-Log ('解压失败，tar 退出码=' + $p.ExitCode + '，文件=' + (Split-Path -Leaf $Archive))
            return $false
        }
        return $true
    } catch {
        Write-Log ('解压异常：' + $_.Exception.Message)
        return $false
    }
}

function Get-RemoteFile {
    # 依次尝试 .NET / curl.exe / node.exe 下载；成功返回 $true
    param([string]$Url, [string]$Dest, [long]$MinBytes = 1048576)
    $dir = Split-Path -Parent $Dest
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
    try {
        $wc = New-Object System.Net.WebClient
        try { $wc.Headers.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)') } catch { }
        $wc.DownloadFile($Url, $Dest)
        $wc.Dispose()
        if ((Test-Path -LiteralPath $Dest) -and ((Get-Item -LiteralPath $Dest).Length -ge $MinBytes)) { return $true }
        Write-Log '.NET 下载结果异常（大小不对），换用其它方式'
    } catch {
        Write-Log ('.NET 下载失败：' + $_.Exception.Message)
    }
    try {
        $curl = Join-Path $env:WINDIR 'system32\curl.exe'
        if (Test-Path -LiteralPath $curl) {
            & $curl '-L' '--fail' '--silent' '--show-error' '-A' 'Mozilla/5.0' '-o' $Dest $Url
            if ((Test-Path -LiteralPath $Dest) -and ((Get-Item -LiteralPath $Dest).Length -ge $MinBytes)) { return $true }
            Write-Log 'curl 下载结果异常（大小不对）'
        }
    } catch {
        Write-Log ('curl 下载失败：' + $_.Exception.Message)
    }
    try {
        $node = Find-Node
        if (-not $node) {
            Write-Log '系统里没有 node.exe，无法用 node 下载'
            return $false
        }
        $jsPath = Join-Path $KernelDir 'dl.js'
        $js = @'
const https = require('https');
const fs = require('fs');
const out = process.argv[2];
const url = process.argv[3];
function get(u, n) {
  return new Promise((res, rej) => {
    if (n > 6) return rej(new Error('too many redirects'));
    https.get(u, { headers: { 'User-Agent': 'Mozilla/5.0' } }, (r) => {
      if (r.statusCode >= 300 && r.statusCode < 400 && r.headers.location) {
        r.resume();
        return res(get(r.headers.location, n + 1));
      }
      if (r.statusCode !== 200) { r.resume(); return rej(new Error('HTTP ' + r.statusCode)); }
      res(r);
    }).on('error', rej);
  });
}
(async () => {
  const r = await get(url, 0);
  const ws = fs.createWriteStream(out);
  r.pipe(ws);
  ws.on('finish', () => process.exit(0));
  ws.on('error', (e) => { console.log(e.message); process.exit(1); });
})().catch((e) => { console.log(e.message); process.exit(1); });
'@
        [IO.File]::WriteAllText($jsPath, $js, (New-Object System.Text.UTF8Encoding($false)))
        $proc = Start-Process -FilePath $node -ArgumentList ('"' + $jsPath + '" "' + $Dest + '" "' + $Url + '"') -WindowStyle Hidden -PassThru
        $proc.WaitForExit(3600000) | Out-Null
        if ((Test-Path -LiteralPath $Dest) -and ((Get-Item -LiteralPath $Dest).Length -ge $MinBytes)) { return $true }
    } catch {
        Write-Log ('node 下载失败：' + $_.Exception.Message)
    }
    return $false
}

function Prepare-Kernel {
    # 返回内置 Chrome 内核的 chrome.exe 路径；失败返回 $null
    $have = Find-KernelExe
    if ($have) { $script:KernelExe = $have; return $have }
    Write-Log '没有找到内置 Chrome 内核，开始准备（首次会下载并解压约 175MB，只会做一次）'
    try {
        if (-not (Test-Path -LiteralPath $KernelDir)) { New-Item -ItemType Directory -Force -Path $KernelDir | Out-Null }
    } catch { }
    $tar = Find-Tar
    if (-not $tar) {
        Write-Log '系统里没有 tar.exe（需要 Windows 10 1803 或更新），无法解压内核'
        return $null
    }
    $work = Join-Path $KernelDir 'setup'
    try {
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $work | Out-Null
    } catch { }
    $sfx = Join-Path $work 'setup64.exe'
    Write-Log ('开始下载 Chrome 安装包：' + $ChromeSetupUrl)
    if (-not ((Test-Path -LiteralPath $sfx) -and ((Get-Item -LiteralPath $sfx).Length -ge 100MB))) {
        if (-not (Get-RemoteFile -Url $ChromeSetupUrl -Dest $sfx -MinBytes 104857600)) {
            Write-Log '内核下载失败（网络问题？），本次没有可用的浏览器'
            return $null
        }
    }
    Write-Log ('下载完成：' + [math]::Round(((Get-Item -LiteralPath $sfx).Length / 1MB), 1) + 'MB，开始解压（约 1-3 分钟，请不要关闭）')
    $p1 = Join-Path $work 'p1.7z'
    if (-not (Split-SevenZipTail -Source $sfx -Dest $p1)) { return $null }
    $s1 = Join-Path $work 's1'
    if (-not (Expand-WithTar -TarPath $tar -Archive $p1 -Dest $s1)) { return $null }
    $upd = Join-Path $s1 'updater.7z'
    if (-not (Test-Path -LiteralPath $upd)) {
        Write-Log '安装包里没有 updater.7z，结构不符合预期'
        return $null
    }
    $s2 = Join-Path $work 's2'
    if (-not (Expand-WithTar -TarPath $tar -Archive $upd -Dest $s2)) { return $null }
    $ins = Get-ChildItem -LiteralPath $s2 -Recurse -Filter '*_chrome_installer.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $ins) {
        Write-Log '安装包里没有找到 chrome 安装文件'
        return $null
    }
    $p2 = Join-Path $work 'p2.7z'
    if (-not (Split-SevenZipTail -Source $ins.FullName -Dest $p2)) { return $null }
    $s3 = Join-Path $work 's3'
    if (-not (Expand-WithTar -TarPath $tar -Archive $p2 -Dest $s3)) { return $null }
    $inner = Get-ChildItem -LiteralPath $s3 -Recurse -Filter 'chrome.7z' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $inner) {
        Write-Log '安装包里没有找到 chrome.7z'
        return $null
    }
    $s4 = Join-Path $work 's4'
    if (-not (Expand-WithTar -TarPath $tar -Archive $inner.FullName -Dest $s4)) { return $null }
    $bin = Get-ChildItem -LiteralPath $s4 -Recurse -Directory -Filter 'Chrome-bin' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $bin) {
        Write-Log '解压结果里没有 Chrome-bin 目录'
        return $null
    }
    $verDir = Get-ChildItem -LiteralPath $bin.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    $rootExe = Join-Path $bin.FullName 'chrome.exe'
    if (-not $verDir -or -not (Test-Path -LiteralPath $rootExe)) {
        Write-Log 'Chrome-bin 结构不符合预期'
        return $null
    }
    Write-Log ('准备安装 Chrome ' + $verDir.Name + ' 到内置内核目录')
    try {
        if (-not (Test-Path -LiteralPath $KernelHome)) { New-Item -ItemType Directory -Force -Path $KernelHome | Out-Null }
        $target = Join-Path $KernelHome $verDir.Name
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue }
        Move-Item -LiteralPath $verDir.FullName -Destination $target -Force
        foreach ($nm in @('chrome.exe', 'chrome_proxy.exe')) {
            $src = Join-Path $bin.FullName $nm
            if (Test-Path -LiteralPath $src) {
                try { Move-Item -LiteralPath $src -Destination (Join-Path $target $nm) -Force } catch { }
            }
        }
        $exe = Join-Path $target 'chrome.exe'
        if (-not (Test-Path -LiteralPath $exe)) {
            Write-Log '安装到内核目录后没有找到 chrome.exe'
            return $null
        }
        try { Unblock-File -LiteralPath $exe -ErrorAction SilentlyContinue } catch { }
        $script:KernelExe = $exe
        Write-Log ('内置内核已就绪：' + $exe)
        try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        return $exe
    } catch {
        Write-Log ('安装内核失败：' + $_.Exception.Message)
        return $null
    }
}

function Resolve-Browser {
    param($cfg)
    $custom = [string]$cfg.Browser
    if ($custom -and $custom -ne 'auto' -and $custom -ne 'kernel' -and (Test-Path -LiteralPath $custom)) {
        return $custom
    }
    $k = Prepare-Kernel
    if ($k) { return $k }
    $cands = @()
    $cands += 'C:\Program Files\Google\Chrome\Application\chrome.exe'
    $cands += 'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe'
    $cands += 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
    $cands += 'C:\Program Files\Microsoft\Edge\Application\msedge.exe'
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

# 返回按优先级排列的浏览器候选。
# 默认只用内置内核；系统浏览器只有在 config.json 的 Browser 里显式写 edge / chrome / system
# 或具体路径时才会被使用 —— 避免碰到用户自己的 Edge/Chrome 及扩展。
function Get-BrowserCandidates {
    param($cfg)
    $list = New-Object System.Collections.ArrayList
    $want = ''
    if ($cfg.Browser) { $want = [string]$cfg.Browser }
    if ($want -and -not ($want -in @('auto', 'kernel', 'system', 'chrome', 'edge'))) {
        if (Test-Path -LiteralPath $want) {
            [void]$list.Add($want)
            return $list
        }
    }
    $mode = $want
    if (-not $mode -or $mode -eq 'auto') { $mode = 'kernel' }
    if ($mode -eq 'kernel') {
        $k = Find-KernelExe
        if (-not $k) { $k = Prepare-Kernel }
        if ($k) { [void]$list.Add($k) }
    }
    if ($mode -eq 'system' -or $mode -eq 'chrome' -or $mode -eq 'edge') {
        $sys = @()
        if ($mode -eq 'chrome' -or $mode -eq 'system') {
            $sys += @(
                (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
                (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
            )
        }
        if ($mode -eq 'edge' -or $mode -eq 'system') {
            $sys += @(
                (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
                (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
            )
        }
        foreach ($c in $sys) {
            if ($c -and (Test-Path -LiteralPath $c) -and -not $list.Contains($c)) { [void]$list.Add($c) }
        }
    }
    return $list
}

# ---------------------------------------------------------------
# 窗口尺寸：优先用「上次退出时记住的尺寸」，没有就用配置默认值
# ---------------------------------------------------------------
function Get-EffWidth {
    param($cfg)
    $w = 0
    try { $w = [int]$cfg.UserWidth } catch { $w = 0 }
    if ($w -lt 200) { try { $w = [int]$cfg.WindowWidth } catch { $w = 1280 } }
    if ($w -lt 200) { $w = 1280 }
    return $w
}

function Get-EffHeight {
    param($cfg)
    $h = 0
    try { $h = [int]$cfg.UserHeight } catch { $h = 0 }
    if ($h -lt 200) { try { $h = [int]$cfg.WindowHeight } catch { $h = 860 } }
    if ($h -lt 200) { $h = 860 }
    return $h
}

# 把当前游戏窗口的内容区尺寸写进 config（下次启动按这个尺寸开窗）
function Save-UserWindowSize {
    param($cfg)
    if ($null -eq $cfg) { $cfg = $global:Config }
    if ($null -eq $cfg) { return }
    if ($global:AppHwnd -eq [IntPtr]::Zero) { return }
    if (-not [PCWin]::IsWindow($global:AppHwnd)) { return }
    if ([PCWin]::IsIconic($global:AppHwnd)) { return }
    # 最大化时外框=整屏，记下来会让下次开窗铺满屏幕（用户反馈「越开越大」的根源之一）
    if ([PCWin]::IsZoomed($global:AppHwnd)) { return }
    if (-not [PCWin]::IsWindowVisible($global:AppHwnd)) { return }
    # 记「窗口外框」的 DIP 尺寸（= chrome --window-size 的单位），回放才不会随缩放比例放大
    $scale = 1.0
    try { $scale = [PCWin]::ScaleOf($global:AppHwnd) } catch { $scale = 1.0 }
    if ($scale -lt 0.5 -or $scale -gt 4.0) { $scale = 1.0 }
    $pw = 0; $ph = 0
    try { $pw = [PCWin]::OuterW($global:AppHwnd); $ph = [PCWin]::OuterH($global:AppHwnd) } catch { return }
    if ($pw -lt 200 -or $ph -lt 200) { return }
    $w = [int][Math]::Round($pw / $scale)
    $h = [int][Math]::Round($ph / $scale)
    if ($w -lt 200 -or $h -lt 200) { return }
    if ([int]$cfg.UserWidth -eq $w -and [int]$cfg.UserHeight -eq $h) { return }
    $cfg.UserWidth = $w
    $cfg.UserHeight = $h
    Save-Config $cfg
    Write-Log ('已记住窗口分辨率: ' + $w + 'x' + $h + '（物理 ' + $pw + 'x' + $ph + '，缩放 ' + [int][Math]::Round($scale*100) + '%）')
}


# ---------------------------------------------------------------
# 低占用模式：隐藏一段时间后，把内置 Chrome 整棵进程树降到「低」优先级
# 并回收工作集；用户唤回窗口时恢复。
# ---------------------------------------------------------------
function Get-AppProcessIds {
    $ids = @()
    if ($null -eq $global:AppProc) { return $ids }
    $root = 0
    try { $global:AppProc.Refresh(); $root = [int]$global:AppProc.Id } catch { return $ids }
    if ($root -le 0) { return $ids }
    try {
        $tree = [PCProc]::Tree($root)
        if ($tree -and $tree.Length -gt 0) { $ids = @($tree) } else { $ids = @($root) }
    } catch { $ids = @($root) }
    return $ids
}

function Set-AppPriority {
    param([int]$Class)
    $ids = Get-AppProcessIds
    $ok = 0; $fail = 0
    foreach ($pid2 in $ids) {
        try {
            $rc = [PCProc]::SetPriority([int]$pid2, $Class)
            if ($rc -eq 0) { $ok++ } else { $fail++ }
        } catch { $fail++ }
    }
    return (New-Object psobject -Property @{ ok = $ok; fail = $fail; total = $ids.Count })
}

function Trim-AppMemory {
    $ids = Get-AppProcessIds
    $ok = 0
    foreach ($pid2 in $ids) {
        try { if ([PCProc]::Trim([int]$pid2) -eq 0) { $ok++ } } catch { }
    }
    return $ok
}

function Enter-LowPower {
    # IDLE_PRIORITY_CLASS = 0x40
    $r = Set-AppPriority 0x40
    $trimmed = Trim-AppMemory
    $global:LowMode = $true
    $global:LowLastTrim = Get-Date
    Write-Log ('进入低占用模式：优先级已降低 ' + $r.ok + '/' + $r.total + ' 个进程，回收内存 ' + $trimmed + ' 个进程（唤回窗口会自动恢复）')
}

function Exit-LowPower {
    if (-not $global:LowMode) { return }
    $global:LowMode = $false
    # NORMAL_PRIORITY_CLASS = 0x20
    $r = Set-AppPriority 0x20
    Write-Log ('退出低占用模式：恢复优先级 ' + $r.ok + '/' + $r.total + ' 个进程')
}

function Build-BrowserArgs {
    param($cfg)
    $parts = New-Object System.Collections.ArrayList
    [void]$parts.Add('--app=' + $cfg.Url)
    $prof = $global:ActiveProfile
    if ([string]::IsNullOrEmpty($prof)) { $prof = $ProfileDir }
    [void]$parts.Add('--user-data-dir="' + $prof + '"')
    [void]$parts.Add(('--window-size={0},{1}' -f (Get-EffWidth $cfg), (Get-EffHeight $cfg)))
    [void]$parts.Add('--no-first-run')
    [void]$parts.Add('--no-default-browser-check')
    [void]$parts.Add('--disable-session-crashed-bubble')
    [void]$parts.Add('--hide-crash-restore-bubble')
    [void]$parts.Add('--disable-features=CalculateNativeWinOcclusion,IntensiveWakeUpThrottling')
    [void]$parts.Add('--disable-background-timer-throttling')
    [void]$parts.Add('--disable-backgrounding-occluded-windows')
    [void]$parts.Add('--disable-renderer-backgrounding')
    if ($cfg.ExtraArgs) { [void]$parts.Add($cfg.ExtraArgs) }
    if ($global:ForceArgs) { [void]$parts.Add($global:ForceArgs) }
    return ($parts -join ' ')
}

function Start-App {
    param($cfg, [string]$exe)
    $argLine = Build-BrowserArgs $cfg
    Write-Log ('启动浏览器: ' + $exe)
    Write-Log ('参数: ' + $argLine)
    try { if (Test-Path -LiteralPath $BrowserErrPath) { Remove-Item -LiteralPath $BrowserErrPath -Force -ErrorAction SilentlyContinue } } catch { }
    # 用文件重定向抓浏览器 stderr：管道会被崩溃处理器子进程继承导致永远读不到 EOF
    $p = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = $argLine
        $psi.UseShellExecute = $false
        $psi.RedirectStandardError = $true
        try { $psi.WorkingDirectory = Split-Path -Parent $exe } catch { }
        $p = [System.Diagnostics.Process]::Start($psi)
        # 后台线程把浏览器 stderr 边读边写文件（进程退出/管道被孙进程占着也不影响）
        try {
            if (-not ('PCPump' -as [type])) {
                Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
public static class PCPump {
    public static void Start(StreamReader reader, string path) {
        var t = new System.Threading.Thread(delegate() {
            try {
                using (var w = new StreamWriter(path, false, new UTF8Encoding(false))) {
                    var buf = new char[4096];
                    while (true) {
                        int n = reader.Read(buf, 0, buf.Length);
                        if (n <= 0) { break; }
                        w.Write(buf, 0, n);
                        w.Flush();
                    }
                }
            } catch { }
        });
        t.IsBackground = true;
        t.Start();
    }
}
'@
            }
            [PCPump]::Start($p.StandardError, $BrowserErrPath)
        } catch { }
    } catch {
        Write-Log ('CreateProcess 失败: ' + $_.Exception.Message)
        $psi2 = New-Object System.Diagnostics.ProcessStartInfo
        $psi2.FileName = $exe
        $psi2.Arguments = $argLine
        $psi2.UseShellExecute = $false
        try { $psi2.WorkingDirectory = Split-Path -Parent $exe } catch { }
        $p = [System.Diagnostics.Process]::Start($psi2)
    }
    $global:AppProc = $p
    Write-Log ('浏览器进程 PID=' + $p.Id)
    try {
        [pscustomobject]@{ pid = $p.Id; started = (Get-Date -Format 's'); exe = $exe } |
            ConvertTo-Json | Set-Content -LiteralPath $RuntimePath -Encoding UTF8
    } catch { }
}

function Write-BrowserError {
    param([string]$why = '')
    try {
        if (-not (Test-Path -LiteralPath $BrowserErrPath)) { return }
        $txt = ''
        try {
            $fs = New-Object System.IO.FileStream($BrowserErrPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs, [Text.Encoding]::UTF8)
            $txt = $sr.ReadToEnd()
            $sr.Dispose()
        } catch {
            try { $txt = [IO.File]::ReadAllText($BrowserErrPath, [Text.Encoding]::UTF8) } catch { $txt = '' }
        }
        if ($txt -and $txt.Trim()) {
            Write-Log ('浏览器错误输出' + $(if ($why) { '(' + $why + ')' } else { '' }) + '：')
            $lines = @($txt -split "`r?`n" | Where-Object { $_.Trim() })
            if ($lines.Count -gt 40) { $lines = $lines[($lines.Count - 40)..($lines.Count - 1)] }
            foreach ($ln in $lines) { Write-Log ('  ' + $ln.Trim()) }
        } else {
            Write-Log ('浏览器没有输出错误信息' + $(if ($why) { '(' + $why + ')' } else { '' }))
        }
    } catch { }
}

# 启动浏览器并等待窗口：内置内核可能被杀毒软件/系统策略拦下，失败后依次追加兼容参数再试。
function Start-And-Wait {
    param($cfg, [string]$exe)
    $global:LastGoodArgs = $null
    $variants = @('')
    if ($exe -eq $KernelExe) {
        # 内置内核默认参数在部分机器上会被安全软件拦下（退出码 0x80000003），
        # 加 --no-sandbox 可绕过；--test-type 用来消掉「不受支持的命令行标记」提示条。
        $variants = @()
        if ($cfg.KernelArgs) { $variants += [string]$cfg.KernelArgs }
        $variants += @('--no-sandbox --test-type', '--no-sandbox', '--disable-breakpad --no-sandbox --test-type', '--disable-gpu --no-sandbox --test-type', '')
        $variants = @($variants | Where-Object { $null -ne $_ } | Select-Object -Unique)
    }
    $h = [IntPtr]::Zero
    foreach ($v in $variants) {
        # 启动期间也要响应「退出」请求（否则要等 6 轮重试跑完才退出）
        if (Test-Path -LiteralPath $QuitFlag) { Write-Log '启动阶段收到退出请求，停止尝试'; return [IntPtr]::Zero }
        $global:ForceArgs = $v
        if ($v) { Write-Log ('兼容参数重试: ' + $v) }
        try {
            Start-App $cfg $exe
            $h = Wait-AppWindow 20000
        } catch {
            Write-Log ('启动浏览器失败: ' + $_.Exception.Message)
            $h = [IntPtr]::Zero
        }
        if ($h -ne [IntPtr]::Zero) {
            $global:LastGoodArgs = $v
            $global:ForceArgs = ''
            return $h
        }
        $ec = 'n/a'
        try { if ($null -ne $global:AppProc) { $global:AppProc.Refresh(); if ($global:AppProc.HasExited) { $ec = $global:AppProc.ExitCode } } } catch { }
        Write-Log ('没有找到窗口，浏览器进程退出码=' + $ec)
        Write-BrowserError ('启动失败 ' + [IO.Path]::GetFileName($exe) + $(if ($v) { ' 参数:' + $v } else { '' }))
        Stop-App
        Start-Sleep -Milliseconds 500
    }
    $global:ForceArgs = ''
    return $h
}

function Wait-AppWindow {
    param([int]$timeoutMs = 25000)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $timeoutMs) {
        $ids = @()
        if ($null -ne $global:AppProc) {
            try { $global:AppProc.Refresh() } catch { }
            $alive = $false
            try { $alive = -not $global:AppProc.HasExited } catch { }
            if ($alive) { $ids += [uint32]$global:AppProc.Id }
        }
        if ($ids.Count -eq 0) {
            # 启动进程已退出，可能是交接给了子进程：用 runtime.json 里记录的 PID 兜底
            if (Test-Path -LiteralPath $RuntimePath) {
                try {
                    $rt = Get-Content -LiteralPath $RuntimePath -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($rt.pid) { $ids += [uint32]$rt.pid }
                } catch { }
            }
        }
        foreach ($id in $ids) {
            try {
                $w = [PCWin]::FindWindows([uint32[]]@($id), 'Chrome_WidgetWin')
                if ($w -and $w.Length -gt 0) { return $w[0] }
            } catch { }
        }
        # 启动进程已经退出且没有任何窗口 → 不必等满超时，尽快换下一个候选
        if ($null -ne $global:AppProc -and $sw.ElapsedMilliseconds -gt 1500) {
            $gone = $false
            try { $global:AppProc.Refresh(); $gone = $global:AppProc.HasExited } catch { $gone = $true }
            if ($gone) { return [IntPtr]::Zero }
        }
        Start-Sleep -Milliseconds 100
    }
    return [IntPtr]::Zero
}

function Show-App {
    if ($global:AppHwnd -ne [IntPtr]::Zero -and [PCWin]::IsWindow($global:AppHwnd)) {
        if ([PCWin]::IsIconic($global:AppHwnd)) { [void][PCWin]::ShowWindow($global:AppHwnd, 9) }
        [void][PCWin]::ShowWindow($global:AppHwnd, 5)
        [void][PCWin]::SetTaskbar($global:AppHwnd, $true)
        [void][PCWin]::SetForegroundWindow($global:AppHwnd)
        $global:TrayHidden = $false
        $global:HiddenSince = $null
        Exit-LowPower
        Write-Log '显示游戏窗口'
    } else {
        Write-Log '显示失败：窗口不存在'
    }
}

function Hide-App {
    if ($global:AppHwnd -ne [IntPtr]::Zero -and [PCWin]::IsWindow($global:AppHwnd)) {
        if (-not [PCWin]::IsWindowVisible($global:AppHwnd)) {
            # 已经是隐藏状态，不要重复调用（否则日志会被刷爆，窗口也会反复抖）
            $global:TrayHidden = $true
            return
        }
        Save-UserWindowSize $global:Config
        [void][PCWin]::SetTaskbar($global:AppHwnd, $false)
        [void][PCWin]::ShowWindow($global:AppHwnd, 0)
        $global:TrayHidden = $true
        if ($null -eq $global:HiddenSince) { $global:HiddenSince = Get-Date }
        $vis = 'unknown'
        if ($global:Notify) { try { $vis = [string]$global:Notify.Visible } catch { } }
        Write-Log ('隐藏游戏窗口 hwnd=' + $global:AppHwnd.ToString() + '  托盘可见=' + $vis)
        # 第一次隐藏时提示一次怎么找回窗口（Win11 可能把图标收进 ^ 溢出区）
        if (-not $global:HideHintShown) {
            $global:HideHintShown = $true
            if ($global:Notify) {
                try {
                    $global:Notify.BalloonTipTitle = 'PokeCatch 挂机助手'
                    $global:Notify.BalloonTipText = '已隐藏到托盘继续挂机。若看不到图标，点任务栏的 ^ 就能找到；按 Ctrl+Alt+P 也可以直接唤回窗口。'
                    $global:Notify.ShowBalloonTip(5000)
                } catch { }
            }
        }
    }
}

function Stop-App {
    param([int]$graceMs = 2500)
    $h = $global:AppHwnd
    if ($h -ne [IntPtr]::Zero -and [PCWin]::IsWindow($h)) {
        [void][PCWin]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
    }
    if ($null -ne $global:AppProc) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt $graceMs) {
            try { $global:AppProc.Refresh(); if ($global:AppProc.HasExited) { break } } catch { break }
            Start-Sleep -Milliseconds 100
        }
        if (-not $global:AppProc.HasExited) {
            try {
                & taskkill.exe /PID $global:AppProc.Id /T /F 2>&1 | Out-Null
                Write-Log ('已强制结束浏览器 PID=' + $global:AppProc.Id)
            } catch { }
        }
    }
    $global:AppHwnd = [IntPtr]::Zero
    try { Remove-Item -LiteralPath $RuntimePath -Force -ErrorAction SilentlyContinue } catch { }
}

# ---------------------------------------------------------------
#  4. 备份 / 恢复
# ---------------------------------------------------------------
$BackupItems = @(
    'Local Storage',
    'Session Storage',
    'IndexedDB',
    'Network',
    'Preferences',
    'Local State',
    'Local Extension Settings',
    'Extension State'
)

function Copy-FileShared {
    param([string]$Src, [string]$Dst)
    $dir = Split-Path -Parent $Dst
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $inS = $null; $outS = $null
    try {
        $inS = [IO.File]::Open($Src, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $outS = [IO.File]::Open($Dst, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $inS.CopyTo($outS)
    } finally {
        if ($outS) { $outS.Dispose() }
        if ($inS) { $inS.Dispose() }
    }
}

function Copy-TreeShared {
    param([string]$SrcRoot, [string]$DstRoot, [string]$Rel)
    $src = Join-Path $SrcRoot $Rel
    if (-not (Test-Path -LiteralPath $src)) { return 0 }
    $n = 0
    $item = Get-Item -LiteralPath $src -Force
    if ($item -is [IO.DirectoryInfo]) {
        $files = @(Get-ChildItem -LiteralPath $src -Recurse -Force -File -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($SrcRoot.Length).TrimStart('\')
            try { Copy-FileShared $f.FullName (Join-Path $DstRoot $rel); $n++ } catch { }
        }
    } else {
        try { Copy-FileShared $src (Join-Path $DstRoot $Rel); $n++ } catch { }
    }
    return $n
}

function Prune-Backups {
    param([int]$Keep)
    try {
        $all = @(Get-ChildItem -LiteralPath $BackupDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        if ($all.Count -gt $Keep) {
            for ($i = $Keep; $i -lt $all.Count; $i++) {
                Remove-Item -LiteralPath $all[$i].FullName -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
}

function Invoke-Backup {
    param($cfg, [switch]$Quiet)
    try {
        $prof = $global:ActiveProfile
        if ([string]::IsNullOrEmpty($prof)) { $prof = $ProfileDir }
        if (-not (Test-Path -LiteralPath $prof)) {
            if (-not $Quiet) { Write-Log '备份跳过：配置目录还不存在' }
            return $null
        }
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $dst = Join-Path $BackupDir ('snap_' + $stamp)
        $total = 0
        foreach ($it in $BackupItems) { $total += (Copy-TreeShared $prof $dst $it) }
        if ($total -eq 0) {
            Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction SilentlyContinue
            if (-not $Quiet) { Write-Log '备份跳过：没有可复制的缓存文件' }
            return $null
        }
        $info = @()
        $info += ('time=' + $stamp)
        $info += ('url=' + $cfg.Url)
        $info += ('files=' + $total)
        Set-Content -LiteralPath (Join-Path $dst 'backup-info.txt') -Value $info -Encoding UTF8
        Prune-Backups ([int]$cfg.BackupKeep)
        Write-Log ('缓存已备份: ' + $dst + '（' + $total + ' 个文件）')
        return $dst
    } catch {
        Write-Log ('备份失败: ' + $_.Exception.Message)
        return $null
    }
}

function Restore-Latest {
    param($cfg)
    $snaps = @(Get-ChildItem -LiteralPath $BackupDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    if ($snaps.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('还没有任何备份快照。', 'PokeCatch 挂机助手', 'OK', 'Information')
        return
    }
    $src = $snaps[0].FullName
    $r = [System.Windows.Forms.MessageBox]::Show(
        ('将用备份恢复到游戏配置目录：' + "`n" + $snaps[0].Name + "`n`n恢复前会自动关闭游戏窗口，是否继续？"),
        'PokeCatch 挂机助手', 'YesNo', 'Question')
    if ($r -ne 'Yes') { return }
    Write-Log ('开始恢复: ' + $src)
    $hadWindow = ($global:AppHwnd -ne [IntPtr]::Zero)
    Stop-App
    $n = 0
    try {
        $files = @(Get-ChildItem -LiteralPath $src -Recurse -Force -File -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($src.Length).TrimStart('\')
            if ($rel -ieq 'backup-info.txt') { continue }
            try {
                $prof = $global:ActiveProfile
                if ([string]::IsNullOrEmpty($prof)) { $prof = $ProfileDir }
                $target = Join-Path $prof $rel
                $t = Split-Path -Parent $target
                if (-not (Test-Path -LiteralPath $t)) { New-Item -ItemType Directory -Force -Path $t | Out-Null }
                Copy-Item -LiteralPath $f.FullName -Destination $target -Force
                $n++
            } catch { }
        }
        Write-Log ('恢复完成，共 ' + $n + ' 个文件')
    } catch {
        Write-Log ('恢复失败: ' + $_.Exception.Message)
    }
    [void][System.Windows.Forms.MessageBox]::Show(('已恢复 ' + $n + ' 个文件，现在重新打开游戏窗口。'), 'PokeCatch 挂机助手', 'OK', 'Information')
    Relaunch-App $global:Config $global:ActiveExe
}

function Relaunch-App {
    param($cfg, [string]$exe)
    Stop-App
    Start-Sleep -Milliseconds 700
    if ($null -eq $cfg) { $cfg = $global:Config }
    $list = @($global:CandList)
    if ($list.Count -eq 0) { $list = @($global:ActiveExe) }
    $base = [int]$global:CandIdx
    if ($base -lt 0 -or $base -ge $list.Count) { $base = 0 }
    for ($i = 0; $i -lt $list.Count; $i++) {
        $idx = ($base + $i) % $list.Count
        $cand = $list[$idx]
        if (-not $cand) { continue }
        if ($cand -eq $KernelExe) { $global:ActiveProfile = $ProfileDir }
        else { $global:ActiveProfile = Join-Path $DataDir ('Profile-' + [IO.Path]::GetFileNameWithoutExtension($cand)) }
        Write-Log ('重新打开窗口，尝试: ' + $cand)
        $h = [IntPtr]::Zero
        try {
            $h = Start-And-Wait $cfg $cand
        } catch {
            Write-Log ('重新启动失败: ' + $_.Exception.Message)
            $h = [IntPtr]::Zero
        }
        if ($h -ne [IntPtr]::Zero) {
            $global:AppHwnd = $h
            $global:ActiveExe = $cand
            $global:CandIdx = $idx
            Write-Log ('窗口已就绪 hwnd=' + $h.ToString())
            if ($cand -eq $KernelExe -and $null -ne $global:LastGoodArgs -and [string]$cfg.KernelArgs -ne [string]$global:LastGoodArgs) {
                $cfg.KernelArgs = [string]$global:LastGoodArgs
                Save-Config $cfg
                Write-Log ('已记住内核启动参数: [' + $cfg.KernelArgs + ']')
            }
            [void][PCWin]::SetTaskbar($h, $true)
                if ($cfg.StartMinimized) { Hide-App } else { Show-App }
            return
        }
        Write-Log '这次没有出现窗口，换下一个候选'
    }
    Write-Log '警告：重新打开窗口失败，所有候选浏览器都没有出现窗口'
}

# ---------------------------------------------------------------
#  5. 托盘
# ---------------------------------------------------------------
function New-PokeIcon {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $rect = New-Object System.Drawing.Rectangle 2, 2, 28, 28
    $red = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 214, 40, 40))
    $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $g.FillPie($red, $rect, 180, 180)
    $g.FillPie($white, $rect, 0, 180)
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 30, 30, 30)), 2
    $g.DrawEllipse($pen, $rect)
    $g.DrawLine($pen, 3, 16, 29, 16)
    $black = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::Black)
    $g.FillEllipse($black, 11, 11, 10, 10)
    $g.FillEllipse($white, 13.5, 13.5, 5, 5)
    $g.Dispose()
    $h = $bmp.GetHicon()
    return [System.Drawing.Icon]::FromHandle($h)
}

# ---------------------------------------------------------------
# 让 Win11 记住「这个托盘图标要显示在任务栏上」
# Win11 把新图标的显示状态存在 HKCU\Control Panel\NotifyIconSettings\<hash>
# 其中 IsPromoted=1 表示「显示在任务栏上」，0 表示收进 ^ 溢出区。
# 程序自己改不了 shell 的实时状态，但可以在启动时把这台机器上已有的
# 对应条目置 1，下次 Explorer 重启 / 重新登录后就会稳定显示。
# ---------------------------------------------------------------
function Promote-TrayIcon {
    try {
        $base = 'HKCU:\Control Panel\NotifyIconSettings'
        if (-not (Test-Path -LiteralPath $base)) { return }
        $want = "Poke'Catch 挂机中"
        $changed = 0
        foreach ($k in Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue) {
            $p = $null
            try { $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop } catch { continue }
            if ($null -eq $p) { continue }
            if ([string]$p.InitialTooltip -ne $want) { continue }
            $cur = 0
            try { $cur = [int]$p.IsPromoted } catch { $cur = 0 }
            if ($cur -eq 1) { continue }
            try {
                Set-ItemProperty -LiteralPath $k.PSPath -Name 'IsPromoted' -Value 1 -Type DWord -ErrorAction Stop
                $changed++
            } catch { }
        }
        if ($changed -gt 0) { Write-Log ('已把托盘图标设为始终显示（' + $changed + ' 项，需重启资源管理器或重新登录后生效）') }
    } catch { }
}

# 每次只运行一项后台维护。只加载指定函数，不执行启动器，也不跨线程访问托盘控件。
function Start-TrayMaintenance {
    param([ValidateSet('Backup','Promote')][string]$Kind, [bool]$NotifyUser = $false)
    $worker = [PowerShell]::Create()
    try {
        $names = if ($Kind -eq 'Backup') { 'Copy-FileShared','Copy-TreeShared','Prune-Backups','Invoke-Backup' } else { 'Promote-TrayIcon' }
        $body = foreach ($name in (@('Write-Log') + @($names))) {
            'function ' + $name + ' {' + (Get-Item "function:$name").Definition + "`n}"
        }
        $command = if ($Kind -eq 'Backup') { 'Invoke-Backup $cfg -Quiet:(-not $notifyUser)' } else { 'Promote-TrayIcon' }
        $source = 'param($ProfileDir,$BackupDir,$BackupItems,$LogPath,$LogDir,$cfg,$notifyUser)' + "`n" +
            '$ErrorActionPreference="Stop"; $global:ActiveProfile=$ProfileDir' + "`n" + ($body -join "`n") + "`n" + $command
        [void]$worker.AddScript($source).AddArgument($global:ActiveProfile).AddArgument($BackupDir).AddArgument($BackupItems).AddArgument($LogPath).AddArgument($LogDir).AddArgument(@{ Url=$cfg.Url; BackupKeep=$cfg.BackupKeep }).AddArgument($NotifyUser)
        $async = $worker.BeginInvoke()
        $script:Maintenance = @{ Worker=$worker; Async=$async; Kind=$Kind; Notify=$NotifyUser }
    } catch { $worker.Dispose(); Write-Log ('启动后台维护失败: ' + $_.Exception.Message) }
}

function Complete-TrayMaintenance {
    param([switch]$Wait)
    $job = $script:Maintenance
    if (-not $job -or (-not $Wait -and -not $job.Async.IsCompleted)) { return }
    try {
        $result = $job.Worker.EndInvoke($job.Async)
        if ($job.Kind -eq 'Backup' -and $job.Notify -and $result -and -not $Wait -and $global:Notify) {
            $global:Notify.BalloonTipTitle = 'PokeCatch 挂机助手'
            $global:Notify.BalloonTipText = '缓存已备份'
            $global:Notify.ShowBalloonTip(2500)
        }
    } catch { Write-Log ('后台维护失败: ' + $_.Exception.Message) }
    finally { $job.Worker.Dispose(); $script:Maintenance = $null }
}

# ---------------------------------------------------------------
# 全局热键检测（Ctrl+Alt+P）：轮询 GetAsyncKeyState，不需要窗口消息
# ---------------------------------------------------------------
function Get-KeyDown {
    param([int]$vk)
    try { return (([PCWin]::GetAsyncKeyState($vk) -band 0x8000) -ne 0) } catch { return $false }
}

function Add-Tray {
    param($cfg)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $notify = New-Object System.Windows.Forms.NotifyIcon
    $notify.Icon = New-PokeIcon
    $notify.Text = "Poke'Catch 挂机中"
    $notify.Visible = $true

    $menu = New-Object System.Windows.Forms.ContextMenuStrip

    $miShow = New-Object System.Windows.Forms.ToolStripMenuItem '显示游戏窗口'
    $miShow.add_Click({ $global:WantShow = $true })
    [void]$menu.Items.Add($miShow)

    $miHide = New-Object System.Windows.Forms.ToolStripMenuItem '隐藏到托盘'
    $miHide.add_Click({ $global:WantHide = $true })
    [void]$menu.Items.Add($miHide)

    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miBackup = New-Object System.Windows.Forms.ToolStripMenuItem '立即备份缓存'
    $miBackup.add_Click({ $global:WantBackup = $true })
    [void]$menu.Items.Add($miBackup)

    $miRestore = New-Object System.Windows.Forms.ToolStripMenuItem '恢复最近备份'
    $miRestore.add_Click({ $global:WantRestore = $true })
    [void]$menu.Items.Add($miRestore)

    $miOpenBak = New-Object System.Windows.Forms.ToolStripMenuItem '打开备份文件夹'
    $miOpenBak.add_Click({ $global:WantOpen = 'backup' })
    [void]$menu.Items.Add($miOpenBak)

    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miRelaunch = New-Object System.Windows.Forms.ToolStripMenuItem '重新打开游戏窗口'
    $miRelaunch.add_Click({ $global:WantRelaunch = $true })
    [void]$menu.Items.Add($miRelaunch)

    $winW = 1280; $winH = 860
    try { $winW = Get-EffWidth $global:Config; $winH = Get-EffHeight $global:Config } catch { }
    $miResetSize = New-Object System.Windows.Forms.ToolStripMenuItem ('重置分辨率（恢复 {0}×{1}）' -f [int]$global:Config.WindowWidth, [int]$global:Config.WindowHeight)
    $miResetSize.add_Click({ $global:WantResetSize = $true })
    [void]$menu.Items.Add($miResetSize)

    $miSetUrl = New-Object System.Windows.Forms.ToolStripMenuItem '更新网址（手动输入）'
    $miSetUrl.add_Click({ $global:WantSetUrl = $true })
    [void]$menu.Items.Add($miSetUrl)

    $miOpenData = New-Object System.Windows.Forms.ToolStripMenuItem '打开数据文件夹'
    $miOpenData.add_Click({ $global:WantOpen = 'data' })
    [void]$menu.Items.Add($miOpenData)

    $miOpenLog = New-Object System.Windows.Forms.ToolStripMenuItem '查看运行日志'
    $miOpenLog.add_Click({ $global:WantOpen = 'log' })
    [void]$menu.Items.Add($miOpenLog)

    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'PokeCatch挂机.lnk'
    $miStartup = New-Object System.Windows.Forms.ToolStripMenuItem '开机自动挂机'
    $miStartup.CheckOnClick = $false
    $miStartup.Checked = (Test-Path -LiteralPath $startupLnk)
    $miStartup.add_Click({ $global:WantStartup = $true })
    [void]$menu.Items.Add($miStartup)

    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miExit = New-Object System.Windows.Forms.ToolStripMenuItem '退出（停止挂机）'
    $miExit.add_Click({ $global:WantExit = $true })
    [void]$menu.Items.Add($miExit)

    $notify.ContextMenuStrip = $menu
    $notify.add_MouseClick({ param($sender, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { $global:WantShow = $true }
    })

    $global:Notify = $notify
    $global:Menu = $menu
    $global:MiStartup = $miStartup
    $global:StartupLnk = $startupLnk

    Write-Log '托盘图标已创建'
}

function Set-Startup {
    param([bool]$Enable)
    try {
        $lnk = $global:StartupLnk
        if ($Enable) {
            $ws = New-Object -ComObject WScript.Shell
            $sc = $ws.CreateShortcut($lnk)
            $sc.TargetPath = $SelfPath
            $sc.WorkingDirectory = $SelfDir
            $sc.WindowStyle = 7
            $sc.Description = 'PokeCatch 挂机助手'
            $sc.Save()
            Write-Log '已设置开机自启'
        } else {
            if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force }
            Write-Log '已取消开机自启'
        }
        $global:MiStartup.Checked = (Test-Path -LiteralPath $lnk)
    } catch {
        Write-Log ('设置开机自启失败: ' + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------
#  6. 主流程
# ---------------------------------------------------------------
$cfg = Load-Config
$global:Config = $cfg
if (-not (Test-Path -LiteralPath $ConfigPath)) { Save-Config $cfg }

Write-Boot ('config=' + $ConfigPath)
Write-Log ('配置: ' + ($cfg | ConvertTo-Json -Compress))

$isAdmin = $false
try { $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { }
Write-Log ('运行身份: 管理员=' + $isAdmin + ' 用户=' + $env:USERNAME + ' 工作目录=' + $SelfDir)

$kernelNow = Find-KernelExe
if ($kernelNow) { $KernelExe = $kernelNow }

$cands = @(Get-BrowserCandidates $cfg)
if ($cands.Count -eq 0) {
    Write-Log '找不到可用的浏览器：内置内核没准备好。把 PokeCatch-Data 里的 Kernel 目录删掉再运行一次会自动重新下载；也可以在 config.json 的 Browser 里填浏览器完整路径。'
    exit 2
}
Write-Log ('浏览器候选: ' + ($cands -join ' | '))

$exe = $cands[0]
$startWarn = $true
$h = [IntPtr]::Zero
foreach ($cand in $cands) {
    $exe = $cand
    # 不同浏览器用各自的配置目录，避免互相占用/冲突
    if ($exe -eq $KernelExe) {
        $global:ActiveProfile = $ProfileDir
    } else {
        $global:ActiveProfile = Join-Path $DataDir ('Profile-' + [IO.Path]::GetFileNameWithoutExtension($exe))
    }
    Write-Log ('尝试启动: ' + $exe + '  配置目录=' + $global:ActiveProfile)
    $h = Start-And-Wait $cfg $exe
    if ($h -ne [IntPtr]::Zero) {
        $global:AppHwnd = $h
        $startWarn = $false
        if ($exe -eq $KernelExe -and $null -ne $global:LastGoodArgs -and [string]$cfg.KernelArgs -ne [string]$global:LastGoodArgs) {
            $cfg.KernelArgs = [string]$global:LastGoodArgs
            Save-Config $cfg
            Write-Log ('已记住内核启动参数: [' + $cfg.KernelArgs + ']')
        }
        Write-Log ('找到游戏窗口 hwnd=' + $h.ToString() + ' 标题=' + [PCWin]::Title($h))
        Write-Log ('耗时: 窗口就绪 ' + $global:Sw.ElapsedMilliseconds + ' ms')
        break
    }
}

$global:CandList = $cands
$global:ActiveExe = $exe
$global:CandIdx = [array]::IndexOf($cands, [string]$exe)
if ($global:CandIdx -lt 0) { $global:CandIdx = 0 }
Write-Log ('当前使用浏览器: ' + $exe + '（候选序号 ' + $global:CandIdx + '）')

if ($startWarn) {
    Write-Log '警告：所有候选浏览器都没有出现游戏窗口。常见原因：① 杀毒软件拦截内置内核；② 残留浏览器进程占着配置目录；③ 内核文件不完整（删掉 PokeCatch-Data\Kernel 重新运行）。把 PokeCatch-Data\Logs\app.log 发给我可以精确定位。'
}

$script:InitialHideAt = [DateTime]::MaxValue
if ($global:AppHwnd -ne [IntPtr]::Zero) {
    # 先完成一次性的 shell 初始化，避免显示出尚不能响应右键的图标。
    $swTb = [System.Diagnostics.Stopwatch]::StartNew()
    try { [void][PCWin]::SetTaskbar($global:AppHwnd, $true) } catch { Write-Log ('设置任务栏按钮失败: ' + $_.Exception.Message) }
    Write-Log ('任务栏按钮已启用 耗时=' + $swTb.ElapsedMilliseconds + ' ms')
    if ($cfg.StartMinimized) {
        $script:InitialHideAt = [DateTime]::UtcNow.AddSeconds(4)
    }
}
Add-Tray $cfg
Write-Log ('耗时: 托盘就绪 ' + $global:Sw.ElapsedMilliseconds + ' ms')
if ($startWarn -and $global:Notify) {
    try {
        $global:Notify.BalloonTipTitle = 'PokeCatch 挂机助手'
        $global:Notify.BalloonTipText = '没有找到游戏窗口，右键托盘图标 → 重新打开窗口'
        $global:Notify.ShowBalloonTip(5000)
    } catch { }
}

$script:NextBackup = [DateTime]::MaxValue
if ($cfg.AutoBackupMinutes -gt 0) { $script:NextBackup = (Get-Date).AddMinutes([double]$cfg.AutoBackupMinutes) }
$script:Maintenance = $null
$script:PromoteDue = $true

function Invoke-TrayTick {
    if ($global:WantExit) { return }
    Complete-TrayMaintenance

    # 外部请求：显示 / 备份 / 退出
    if ([IO.File]::Exists($ShowFlag)) {
        Remove-Item -LiteralPath $ShowFlag -Force -ErrorAction SilentlyContinue
        $global:WantShow = $true
    }
    if ([IO.File]::Exists($ToggleFlag)) {
        Remove-Item -LiteralPath $ToggleFlag -Force -ErrorAction SilentlyContinue
        $global:WantToggle = $true
    }
    if ([IO.File]::Exists($ResetSizeFlag)) {
        Remove-Item -LiteralPath $ResetSizeFlag -Force -ErrorAction SilentlyContinue
        $global:WantResetSize = $true
    }
    # 备用入口：把新网址写进 set-url.flag（UTF-8 纯文本），程序读后按新网址重开窗口
    if ([IO.File]::Exists($SetUrlFlag)) {
        $u = ''
        try { $u = ([IO.File]::ReadAllText($SetUrlFlag, [Text.Encoding]::UTF8)).Trim() } catch { $u = '' }
        Remove-Item -LiteralPath $SetUrlFlag -Force -ErrorAction SilentlyContinue
        if (-not [string]::IsNullOrEmpty($u)) {
            if ($u -notmatch '^(?i)https?://') { $u = 'https://' + $u }
            $u = $u.TrimEnd('/')
            if ($u -match '^(?i)https?://[^/\s]+\.[^/\s]+') {
                $cfg.Url = $u
                Save-Config $cfg
                Write-Log ('已更新网址(set-url.flag): ' + $u)
                $global:WantRelaunch = $true
            } else {
                Write-Log ('set-url.flag 里的网址格式不正确，已忽略: ' + $u)
            }
        }
    }
    if ([IO.File]::Exists($BackupFlag)) {
        Remove-Item -LiteralPath $BackupFlag -Force -ErrorAction SilentlyContinue
        $global:WantBackup = $true
    }
    if ([IO.File]::Exists($UpgradeFlag)) {
        Remove-Item -LiteralPath $UpgradeFlag -Force -ErrorAction SilentlyContinue
        # 旧版启动器可能仍发送接管请求；运行中的游戏不应因此退出。
        $global:WantShow = $true
    }
    if ([IO.File]::Exists($QuitFlag)) {
        Remove-Item -LiteralPath $QuitFlag -Force -ErrorAction SilentlyContinue
        $global:WantExit = $true
        return
    }

    if ($global:WantShow -or $global:WantHide -or $global:WantToggle) { $script:InitialHideAt = [DateTime]::MaxValue }
    if ([DateTime]::UtcNow -ge $script:InitialHideAt) {
        $script:InitialHideAt = [DateTime]::MaxValue
        Hide-App
    }
    if ($global:WantShow) {
        $global:WantShow = $false
        if ($global:AppHwnd -eq [IntPtr]::Zero -or -not [PCWin]::IsWindow($global:AppHwnd)) { $global:WantRelaunch = $true }
        else { Show-App }
    }
    if ($global:WantHide) { $global:WantHide = $false; Hide-App }
    if ($global:WantBackup -and -not $script:Maintenance) {
        $global:WantBackup = $false
        Start-TrayMaintenance Backup $true
    }
    if ($global:WantRestore -and -not $script:Maintenance) { $global:WantRestore = $false; Restore-Latest $cfg }
    if ($global:WantRelaunch) { $global:WantRelaunch = $false; Relaunch-App $cfg $exe }
    if ($global:WantResetSize) {
        $global:WantResetSize = $false
        Save-UserWindowSize $cfg
        $cfg.UserWidth = 0
        $cfg.UserHeight = 0
        Save-Config $cfg
        Write-Log ('已重置分辨率：下次启动恢复 ' + [int]$cfg.WindowWidth + 'x' + [int]$cfg.WindowHeight)
        $global:WantRelaunch = $true
    }
    if ($global:WantStartup) {
        $global:WantStartup = $false
        Set-Startup (-not $global:MiStartup.Checked)
    }
    if ($global:WantOpen) {
        $what = $global:WantOpen
        $global:WantOpen = ''
        switch ($what) {
            'backup' { Start-Process explorer.exe $BackupDir | Out-Null }
            'data'   { Start-Process explorer.exe $DataDir | Out-Null }
            'log'    { if (Test-Path -LiteralPath $LogPath) { Start-Process notepad.exe $LogPath | Out-Null } }
        }
    }

    # 窗口状态巡检
    if ($global:AppHwnd -ne [IntPtr]::Zero -and -not [PCWin]::IsWindow($global:AppHwnd)) {
        $st = 'AppProc=null'
        $procAlive = $false
        if ($null -ne $global:AppProc) {
            try { $global:AppProc.Refresh(); $st = 'pid=' + $global:AppProc.Id + ' exited=' + $global:AppProc.HasExited; $procAlive = -not $global:AppProc.HasExited } catch { $st = 'refresh-fail' }
        }
        Write-Log ('游戏窗口已消失 hwnd=' + $global:AppHwnd.ToString() + ' ' + $st)
        Write-BrowserError '游戏窗口消失'
        Save-UserWindowSize $cfg
        $global:AppHwnd = [IntPtr]::Zero
        $global:TrayHidden = $false
        $global:HiddenSince = $null
        Exit-LowPower
        if ($global:AppProc -ne $null) {
            try { $global:AppProc.Refresh(); if ($global:AppProc.HasExited) { $global:AppProc = $null } } catch { $global:AppProc = $null }
        }
        if ($global:Notify) {
            $global:Notify.BalloonTipTitle = 'PokeCatch 挂机助手'
            $global:Notify.BalloonTipText = '游戏窗口已关闭，双击 exe 或按 Ctrl+Alt+P 可重新打开'
            $global:Notify.ShowBalloonTip(3000)
        }
        if ($procAlive) {
            if ($cfg.AutoRelaunch) { $global:WantRelaunch = $true }
        } else {
            Write-Log '游戏窗口是你手动关闭的（浏览器进程已退出），不会自动重开；需要时双击 exe 或按 Ctrl+Alt+P'
        }
    }
    if ($global:AppHwnd -ne [IntPtr]::Zero) {
        if ($cfg.MinimizeToTray -and -not $global:TrayHidden -and [PCWin]::IsWindowVisible($global:AppHwnd) -and [PCWin]::IsIconic($global:AppHwnd)) {
            Hide-App
        }
        # 进程真的退出了
        if ($null -ne $global:AppProc) {
            try {
                $global:AppProc.Refresh()
                if ($global:AppProc.HasExited -and -not [PCWin]::IsWindow($global:AppHwnd)) {
                    Write-Log '浏览器进程已退出，不会自动重开（手动关闭即视为结束挂机）；需要时双击 exe 或按 Ctrl+Alt+P'
                    $global:AppProc = $null
                    $global:AppHwnd = [IntPtr]::Zero
                }
            } catch { }
        }
    }

    # 低占用模式：窗口隐藏超过 LowModeMinutes 分钟后降优先级并回收内存；窗口可见时恢复
    $winVisible = ($global:AppHwnd -ne [IntPtr]::Zero) -and [PCWin]::IsWindowVisible($global:AppHwnd)
    if ($winVisible) {
        $global:HiddenSince = $null
        if ($global:LowMode) { Exit-LowPower }
        if (((Get-Date) - $global:LastSizeSave).TotalSeconds -ge 2) {
            $global:LastSizeSave = Get-Date
            Save-UserWindowSize $cfg
        }
    } elseif ($global:AppHwnd -ne [IntPtr]::Zero) {
        if ($null -eq $global:HiddenSince) { $global:HiddenSince = Get-Date }
        $lowMin = 0
        try { $lowMin = [double]$cfg.LowModeMinutes } catch { $lowMin = 5 }
        if ($lowMin -gt 0 -and -not $global:LowMode -and ((Get-Date) - $global:HiddenSince).TotalMinutes -ge $lowMin) {
            Enter-LowPower
        }
        if ($global:LowMode) {
            $trimMin = 10
            try { $trimMin = [double]$cfg.LowModeTrimMinutes } catch { $trimMin = 10 }
            if ($trimMin -gt 0 -and ((Get-Date) - $global:LowLastTrim).TotalMinutes -ge $trimMin) {
                $trimmed = Trim-AppMemory
                $global:LowLastTrim = Get-Date
                Write-Log ('低占用模式：再次回收内存 ' + $trimmed + ' 个进程')
            }
        }
    }

    if ($global:WantSetUrl) {
        $global:WantSetUrl = $false
        try {
            Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue
            $cur = [string]$cfg.Url
            $ans = [Microsoft.VisualBasic.Interaction]::InputBox(
                ("请输入游戏网址（http 或 https 开头）：`r`n`r`n例如：https://pokecatch-online.app/"),
                'PokeCatch 挂机助手 - 更新网址', $cur)
            $ans = ([string]$ans).Trim()
            if ([string]::IsNullOrEmpty($ans)) {
                Write-Log '已取消更新网址'
            } else {
                if ($ans -notmatch '^(?i)https?://') { $ans = 'https://' + $ans }
                $ans = $ans.TrimEnd('/')
                if ($ans -notmatch '^(?i)https?://[^/\s]+\.[^/\s]+') {
                    Write-Log ('网址格式不正确，已忽略: ' + $ans)
                    [void][System.Windows.Forms.MessageBox]::Show(
                        ("网址格式不正确，需要类似：`r`nhttps://pokecatch-online.app/`r`n`r`n当前网址保持不变。"),
                        'PokeCatch 挂机助手', 'OK', 'Warning')
                } else {
                    $cfg.Url = $ans
                    Save-Config $cfg
                    Write-Log ('已更新网址: ' + $ans)
                    $global:WantRelaunch = $true
                }
            }
        } catch {
            Write-Log ('打开网址输入框失败: ' + $_.Exception.Message)
        }
    }

    if (-not $script:Maintenance -and (Get-Date) -ge $script:NextBackup) {
        Start-TrayMaintenance Backup
        $script:NextBackup = (Get-Date).AddMinutes([double]$cfg.AutoBackupMinutes)
    }

    # 全局热键 Ctrl+Alt+P：唤回 / 隐藏游戏窗口
    if ($cfg.HotkeyEnabled -ne $false) {
        $hk = ((Get-KeyDown 0x11) -and (Get-KeyDown 0x12) -and (Get-KeyDown 0x50))
        if ($hk) {
            if (-not $global:HotkeyDown) {
                $global:HotkeyDown = $true
                $global:WantToggle = $true
            }
        } else {
            $global:HotkeyDown = $false
        }
    }
    if ($global:WantToggle) {
        $global:WantToggle = $false
        $isHidden = ($global:AppHwnd -ne [IntPtr]::Zero) -and (-not [PCWin]::IsWindowVisible($global:AppHwnd))
        Write-Log '切换窗口显示/隐藏（热键 Ctrl+Alt+P 或 toggle.flag）'
        if ($isHidden -or $global:TrayHidden) {
            Show-App
        } elseif ($global:AppHwnd -ne [IntPtr]::Zero) {
            Hide-App
        } else {
            $global:WantRelaunch = $true
        }
    }

    # 托盘图标看门狗：万一系统把图标丢掉/隐藏了，定期重新显示
    $global:TickCount = $global:TickCount + 1
    if (($global:TickCount % 40) -eq 0 -and $global:Notify) {
        try {
            if (-not $global:Notify.Visible) {
                $global:Notify.Visible = $true
                Write-Log '托盘图标被系统隐藏了，已重新显示'
            }
        } catch { }
    }
    if (($global:TickCount % 1200) -eq 0) { $script:PromoteDue = $true }
    if ($script:PromoteDue -and -not $script:Maintenance) {
        $script:PromoteDue = $false
        Start-TrayMaintenance Promote
    }
}

# WinForms 立即分派菜单消息；120ms 仅是巡检周期，不是输入消息的刷新率。
$tick = New-Object System.Windows.Forms.Timer
$tick.Interval = 120
$tick.add_Tick({
    $tick.Stop()  # 模态对话框有嵌套消息循环，禁止巡检重入。
    try { Invoke-TrayTick } catch { Write-Log ('托盘巡检失败: ' + $_.Exception.Message) }
    finally {
        if ($global:WantExit) { [System.Windows.Forms.Application]::ExitThread() }
        else { $tick.Start() }
    }
})
try { $tick.Start(); [System.Windows.Forms.Application]::Run() }
finally { $tick.Stop(); $tick.Dispose(); Complete-TrayMaintenance -Wait }

Write-Log '准备退出'
Save-UserWindowSize $cfg
if ($global:Notify) {
    $global:Notify.Visible = $false
    $global:Notify.Dispose()
}
Invoke-Backup $cfg -Quiet | Out-Null
Stop-App
Start-Sleep -Milliseconds 1200
Invoke-Backup $cfg -Quiet | Out-Null
if ($global:LockStream) { $global:LockStream.Dispose(); $global:LockStream = $null }
Write-Log '已退出'
Write-Boot '--- stop ---'
exit 0
