param(
    [string]$OpenFile = ""
)

# zHRead v1.2.0
# Windows 10/11 + Windows PowerShell 5.1
# 透明悬浮 Markdown 编辑器 / TXT、EPUB 只读阅读器

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class ZHNativeMethods
{
    [StructLayout(LayoutKind.Sequential)]
    public struct POINT
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll")]
    public static extern bool GetCursorPos(out POINT point);

    // 直接读取全局键盘状态，程序处于后台时也有效。
    [DllImport("user32.dll")]
    public static extern short GetAsyncKeyState(int virtualKey);

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr insertAfter,
        int x, int y, int width, int height, uint flags);

    public static void SetWindowPosition(IntPtr hWnd, int x, int y)
    {
        const uint noSize = 0x0001;
        const uint noZOrder = 0x0004;
        const uint noActivate = 0x0010;
        SetWindowPos(hWnd, IntPtr.Zero, x, y, 0, 0, noSize | noZOrder | noActivate);
    }

    [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
    private static extern int GetWindowLong32(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLong")]
    private static extern int SetWindowLong32(
        IntPtr hWnd, int nIndex, int newStyle);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr")]
    private static extern IntPtr GetWindowLongPtr64(
        IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtr")]
    private static extern IntPtr SetWindowLongPtr64(
        IntPtr hWnd, int nIndex, IntPtr newStyle);

    [DllImport("kernel32.dll")]
    private static extern IntPtr OpenProcess(uint access, bool inherit, int processId);

    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern bool QueryFullProcessImageName(IntPtr process, int flags,
        System.Text.StringBuilder path, ref int size);

    public static string GetProcessImagePath(int processId)
    {
        const uint queryLimitedInformation = 0x1000;
        IntPtr process = OpenProcess(queryLimitedInformation, false, processId);
        if (process == IntPtr.Zero)
            return null;

        try
        {
            var path = new System.Text.StringBuilder(32768);
            int size = path.Capacity;
            return QueryFullProcessImageName(process, 0, path, ref size) ? path.ToString() : null;
        }
        finally
        {
            CloseHandle(process);
        }
    }

    [DllImport("kernel32.dll")]
    public static extern long GetTickCount64();

    private delegate IntPtr MouseHookProc(int code, IntPtr message, IntPtr data);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr SetWindowsHookEx(
        int hookType, MouseHookProc callback, IntPtr module, uint threadId);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnhookWindowsHookEx(IntPtr hook);

    [DllImport("user32.dll")]
    private static extern IntPtr CallNextHookEx(
        IntPtr hook, int code, IntPtr message, IntPtr data);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr GetModuleHandle(string moduleName);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PostMessage(IntPtr window, int message, IntPtr wParam, IntPtr lParam);

    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PeekMessage(
        out ThreadMessage message, IntPtr window, uint min, uint max, uint remove);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetMessage(
        out ThreadMessage message, IntPtr window, uint min, uint max);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PostThreadMessage(
        uint threadId, uint message, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct ThreadMessage
    {
        public IntPtr Window;
        public uint Message;
        public UIntPtr WParam;
        public IntPtr LParam;
        public uint Time;
        public POINT Position;
        public uint Private;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseHookData
    {
        public POINT Position;
        public uint MouseData;
        public uint Flags;
        public uint Time;
        public UIntPtr ExtraInfo;
    }

    private const int LowLevelMouseHook = 14;
    private const int MouseWheelMessage = 0x020A;
    private const int RightControl = 0xA3;
    private const int Alt = 0x12;
    private const int KeyDown = 0x8000;
    private const int WheelStep = 120;

    private const uint QuitMessage = 0x0012;
    private static readonly MouseHookProc ReadingWheelCallback = OnReadingWheel;
    private static readonly object ReadingWheelQueueLock = new object();
    private static Thread readingWheelThread;
    private static uint readingWheelThreadId;
    private static volatile bool readingWheelHookInstalled;
    private static bool readingWheelStopping;
    private static volatile bool readingWheelEnabled;
    private static IntPtr readingWheelWindow;
    private static int readingWheelDelta;
    private static bool readingWheelNotificationPending;

    public const int ReadingWheelNotification = 0x834A;
    public static IntPtr ReadingWheelWindow
    {
        set { lock (ReadingWheelQueueLock) { readingWheelWindow = value; } }
    }

    public static bool ReadingWheelEnabled
    {
        get { return readingWheelEnabled; }
        set { readingWheelEnabled = value; }
    }

    public static bool StartReadingWheel()
    {
        if (readingWheelThread != null && readingWheelThread.IsAlive)
        {
            return readingWheelHookInstalled && !readingWheelStopping;
        }

        readingWheelStopping = false;
        using (var ready = new ManualResetEvent(false))
        {
            readingWheelThread = new Thread(() => RunReadingWheelHook(ready));
            readingWheelThread.IsBackground = true;
            readingWheelThread.Name = "zHRead mouse wheel";
            readingWheelThread.Start();
            ready.WaitOne();
        }
        return readingWheelHookInstalled;
    }

    private static void RunReadingWheelHook(ManualResetEvent ready)
    {
        IntPtr hook = IntPtr.Zero;
        ThreadMessage message;
        try
        {
            // 先创建消息队列，让关闭命令随时可以送达。
            PeekMessage(out message, IntPtr.Zero, 0, 0, 0);
            readingWheelThreadId = GetCurrentThreadId();
            hook = SetWindowsHookEx(
                LowLevelMouseHook, ReadingWheelCallback, GetModuleHandle(null), 0);
            readingWheelHookInstalled = hook != IntPtr.Zero;
        }
        finally
        {
            ready.Set();
        }
        if (hook == IntPtr.Zero) { return; }

        try
        {
            // GetMessage 在专用线程上分派系统发来的钩子回调。
            // 此线程没有窗口，只需维持消息队列直到收到 WM_QUIT。
            while (GetMessage(out message, IntPtr.Zero, 0, 0) > 0) { }
        }
        finally
        {
            UnhookWindowsHookEx(hook);
            readingWheelHookInstalled = false;
        }
    }

    public static void StopReadingWheel()
    {
        ReadingWheelEnabled = false;
        ClearReadingWheel();
        if (readingWheelThread != null && readingWheelThread.IsAlive)
        {
            readingWheelStopping = true;
            PostThreadMessage(readingWheelThreadId, QuitMessage, IntPtr.Zero, IntPtr.Zero);
            readingWheelThread.Join(150);
        }
    }

    private static IntPtr OnReadingWheel(int code, IntPtr message, IntPtr data)
    {
        // 只向界面线程发消息，钩子回调内不排版或滚动窗口。
        if (code >= 0 && message == new IntPtr(MouseWheelMessage) &&
            ReadingWheelEnabled && (GetAsyncKeyState(RightControl) & KeyDown) != 0 &&
            (GetAsyncKeyState(Alt) & KeyDown) == 0)
        {
            lock (ReadingWheelQueueLock)
            {
                if (ReadingWheelEnabled)
                {
                    var mouse = (MouseHookData)Marshal.PtrToStructure(data, typeof(MouseHookData));
                    if (QueueReadingWheel(unchecked((short)(mouse.MouseData >> 16))))
                    {
                        return new IntPtr(1);
                    }
                }
            }
        }
        return CallNextHookEx(IntPtr.Zero, code, message, data);
    }

    private static bool QueueReadingWheel(int delta)
    {
        if (readingWheelWindow == IntPtr.Zero) { return false; }

        int total = readingWheelDelta + delta;
        if (Math.Abs(total) >= WheelStep && !readingWheelNotificationPending)
        {
            if (!PostMessage(readingWheelWindow, ReadingWheelNotification, IntPtr.Zero, IntPtr.Zero))
            {
                return false;
            }
            readingWheelNotificationPending = true;
        }
        readingWheelDelta = total;
        return true;
    }

    public static void AcknowledgeReadingWheelNotification()
    {
        lock (ReadingWheelQueueLock)
        {
            readingWheelNotificationPending = false;
        }
    }

    public static int TakeReadingWheelSteps()
    {
        lock (ReadingWheelQueueLock)
        {
            int steps = readingWheelDelta / WheelStep;
            readingWheelDelta %= WheelStep;
            return steps;
        }
    }

    public static void ClearReadingWheel()
    {
        lock (ReadingWheelQueueLock)
        {
            readingWheelDelta = 0;
        }
    }

    public static IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex)
    {
        return IntPtr.Size == 8
            ? GetWindowLongPtr64(hWnd, nIndex)
            : new IntPtr(GetWindowLong32(hWnd, nIndex));
    }

    public static IntPtr SetWindowLongPtr(
        IntPtr hWnd, int nIndex, IntPtr newStyle)
    {
        return IntPtr.Size == 8
            ? SetWindowLongPtr64(hWnd, nIndex, newStyle)
            : new IntPtr(SetWindowLong32(
                hWnd, nIndex, newStyle.ToInt32()));
    }
}
"@

# -------------------- 单实例 --------------------
$script:InstanceMutex = $null
$script:OwnsInstanceMutex = $false

try {
    $createdNew = $false
    $script:InstanceMutex = New-Object System.Threading.Mutex(
        $true,
        "Local\zHWriter_TransparentMarkdown_A41C9D07",
        [ref]$createdNew
    )
    $script:OwnsInstanceMutex = $createdNew

    if (-not $createdNew) {
        exit
    }
}
catch {
    # 锁失败不阻止程序启动。
}

# -------------------- 设置 --------------------
$script:ConfigPath        = Join-Path $PSScriptRoot "zHRead.config.json"
$script:DefaultSavePath   = Join-Path $PSScriptRoot "zH-notes.md"
$script:SavePath          = $script:DefaultSavePath

$script:WindowPosition    = $null
$script:ReadestFolder      = $null
$script:ReadestCheckedLocations = @{}
$script:ExpandedWidth     = 520.0
$script:ExpandedHeight    = 96.0
$script:CollapsedWidth    = 48.0
$script:CollapsedHeight   = 30.0
$script:CollapseDelayMs   = 450
$script:ExpandDelayMs     = 100
$script:TextOpacity       = 1.0
# 默认只识别右 Ctrl (VK_RCONTROL=0xA3)。左 Ctrl 不触发。
# 本版忽略配置中旧的 ShowHoldKey；其它设置和阅读进度正常读取。
$script:ShowHoldKey       = "RCtrl"
$script:HoldToRead        = $false
$script:ReadingWheelReady = $false
$script:OpenDialogActive  = $false
$script:TxtJumpDialogOpen = $false

$script:IsCollapsed       = $true
$script:IsHoldKeyVisible     = $false
$script:IsDragging        = $false
$script:IsResizing        = $false
$script:IsDirty           = $false
$script:LastInside        = [ZHNativeMethods]::GetTickCount64()
$script:HoverStart        = 0L
$script:Hwnd              = [IntPtr]::Zero
$script:DpiScaleX         = 1.0
$script:DpiScaleY         = 1.0
$script:ResizeStartX      = 0
$script:ResizeStartY      = 0
$script:ResizeStartWidth  = 0.0
$script:ResizeStartHeight = 0.0
$script:CurrentForeground = ""
$script:IsTextMode        = $false
$script:IsLoadingText     = $false
$script:TextPositionReady = $false
$script:TxtPositions      = @{}

# 小说完整正文只在内存中保留一份；WPF TextBox 只显示约 3 万字符。
# 避免 2MB TXT 一次性进入 TextBox 后自动换行、重排导致卡顿。
$script:TxtContent        = ""
$script:EpubChapters      = @()
$script:TxtReadableStart  = 0
$script:TxtChunkStart     = 0
$script:TxtChunkEnd       = 0
$script:TxtUpdatingChunk  = $false
# 只在真实的滚轮操作之后切换 TXT 分块，避免分块自身触发再次切换。
$script:TxtWheelPending   = $false
$script:TxtLastRebaseAt   = 0L
# 用户刚跳转后锁定目标位置，直到发生真正的阅读滚动。
$script:TxtPositionPinned = $false
$script:FixedFontSize     = 14.0

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Get-ConfigStoredPath {
    param([string]$FullPath)

    try {
        $baseDir = [System.IO.Path]::GetFullPath($PSScriptRoot)
        $target = [System.IO.Path]::GetFullPath($FullPath)

        $baseWithSlash = $baseDir.TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        ) + [System.IO.Path]::DirectorySeparatorChar

        if (
            $target.StartsWith(
                $baseWithSlash,
                [System.StringComparison]::OrdinalIgnoreCase
            )
        ) {
            $baseUri = New-Object System.Uri($baseWithSlash)
            $targetUri = New-Object System.Uri($target)
            $relativeUri = $baseUri.MakeRelativeUri($targetUri)

            return [System.Uri]::UnescapeDataString(
                $relativeUri.ToString()
            ).Replace(
                "/",
                [System.IO.Path]::DirectorySeparatorChar
            )
        }

        return $target
    }
    catch {
        return $FullPath
    }
}

function Resolve-ConfigStoredPath {
    param([string]$StoredPath)

    if ([string]::IsNullOrWhiteSpace($StoredPath)) {
        return $script:DefaultSavePath
    }

    try {
        $clean = $StoredPath.Trim().Trim('"')

        if (
            $clean.IndexOfAny(
                [System.IO.Path]::GetInvalidPathChars()
            ) -ge 0
        ) {
            throw "路径包含非法字符。"
        }

        if ([System.IO.Path]::IsPathRooted($clean)) {
            return [System.IO.Path]::GetFullPath($clean)
        }

        return [System.IO.Path]::GetFullPath(
            (Join-Path $PSScriptRoot $clean)
        )
    }
    catch {
        return $script:DefaultSavePath
    }
}

function Test-MarkdownPath {
    param([string]$Path)

    try {
        if ([string]::IsNullOrWhiteSpace($Path)) {
            return $false
        }

        $clean = $Path.Trim().Trim('"')

        if (
            $clean.IndexOfAny(
                [System.IO.Path]::GetInvalidPathChars()
            ) -ge 0
        ) {
            return $false
        }

        if (
            -not $clean.EndsWith(
                ".md",
                [System.StringComparison]::OrdinalIgnoreCase
            )
        ) {
            return $false
        }

        [System.IO.Path]::GetFullPath($clean) | Out-Null
        return $true
    }
    catch {
        return $false
    }
}

# TXT 和 EPUB 只读；Markdown 仍可新建、编辑、保存。
function Test-BookPath {
    param([string]$Path)

    try {
        if ([string]::IsNullOrWhiteSpace($Path)) {
            return $false
        }

        $clean = $Path.Trim().Trim('"')
        if ($clean.IndexOfAny([System.IO.Path]::GetInvalidPathChars()) -ge 0) {
            return $false
        }

        if ([System.IO.Path]::GetExtension($clean) -notin @('.txt', '.epub')) {
            return $false
        }

        [System.IO.Path]::GetFullPath($clean) | Out-Null
        return $true
    }
    catch {
        return $false
    }
}

function Test-ReadablePath {
    param([string]$Path)
    return ((Test-MarkdownPath $Path) -or (Test-BookPath $Path))
}

# 小说 TXT 常见 GB18030/GBK 编码；优先识别 BOM 和严格 UTF-8。
function Read-TxtContent {
    param([string]$Path)

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $encoding = $null

    if ($bytes.Length -ge 4 -and
        $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE -and
        $bytes[2] -eq 0x00 -and $bytes[3] -eq 0x00) {
        $encoding = [System.Text.UTF32Encoding]::new($false, $true)
    }
    elseif ($bytes.Length -ge 4 -and
        $bytes[0] -eq 0x00 -and $bytes[1] -eq 0x00 -and
        $bytes[2] -eq 0xFE -and $bytes[3] -eq 0xFF) {
        $encoding = [System.Text.UTF32Encoding]::new($true, $true)
    }
    elseif ($bytes.Length -ge 3 -and
        $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and
        $bytes[2] -eq 0xBF) {
        $encoding = [System.Text.Encoding]::UTF8
    }
    elseif ($bytes.Length -ge 2 -and
        $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $encoding = [System.Text.Encoding]::Unicode
    }
    elseif ($bytes.Length -ge 2 -and
        $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $encoding = [System.Text.Encoding]::BigEndianUnicode
    }
    else {
        try {
            $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
            return $strictUtf8.GetString($bytes)
        }
        catch [System.Text.DecoderFallbackException] {
            $encoding = [System.Text.Encoding]::GetEncoding("GB18030")
        }
    }

    # BOM 必须剔除，否则开头会显示零宽字符。
    $content = $encoding.GetString($bytes)
    if ($content.Length -gt 0 -and $content[0] -eq [char]0xFEFF) {
        return $content.Substring(1)
    }
    return $content
}

function Read-EpubBook {
    param([string]$Path, [string]$ReadestLocation)

    if (-not ('ZHEpubReader' -as [type])) {
        Add-Type -ReferencedAssemblies System.IO.Compression.dll, System.Xml.dll -ErrorAction Stop -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;

public static class ZHEpubReader
{
    public sealed class Book
    {
        public string Content { get; set; }
        public int ReadestIndex { get; set; }
        public List<Chapter> Chapters { get; private set; }

        public Book()
        {
            Chapters = new List<Chapter>();
        }
    }

    public sealed class Chapter
    {
        public string Title { get; set; }
        public int Index { get; set; }
    }

    private static readonly Regex HtmlWhitespace = new Regex("[ \t\r\n\f]+");
    private static readonly HashSet<string> Blocks = new HashSet<string>(
        "address article aside blockquote div dl dt dd figure figcaption footer h1 h2 h3 h4 h5 h6 header hr li main ol p pre section table tr ul".Split(' '));
    private static readonly HashSet<string> Omitted = new HashSet<string>(
        "audio canvas iframe img math nav object script style svg video".Split(' '));

    // Assertions may contain escaped brackets, commas and other CFI delimiters.
    private const string Assertion = @"\[(?:\^.|[^\]\^])*\]";
    private const string Step = @"/[1-9][0-9]*(?:" + Assertion + ")?";
    private const string Point = "(?:" + Step + @")*(?::[0-9]+(?:" + Assertion + ")?)?";
    private static readonly Regex Cfi = new Regex(@"\Aepubcfi\((?<package>(?:" + Step +
        @")+)!(?<path>" + Point + ")(?:,(?<start>" + Point + "),(?<end>" + Point + @"))?\)\z");
    private static readonly Regex CfiStep = new Regex(@"\G/(?<index>[1-9][0-9]*)" +
        @"(?:\[(?<id>(?:\^.|[^\]\^;])*)(?:;[^\]]*)?\])?(?::(?<offset>[0-9]+)(?:" +
        Assertion + ")?)?");

    public static Book Read(string path, string readestLocation)
    {
        using (var file = File.OpenRead(path))
        using (var archive = new ZipArchive(file, ZipArchiveMode.Read))
        {
            var container = ReadXml(archive, new Uri("https://epub.invalid/META-INF/container.xml"));
            var rootFile = container.SelectSingleNode("//*[local-name()='rootfile']") as XmlElement;
            if (rootFile == null)
                throw new InvalidDataException("找不到 EPUB 书籍清单。");

            var publication = Resolve(new Uri("https://epub.invalid/"), rootFile.GetAttribute("full-path"));
            var package = ReadXml(archive, publication);
            var manifest = new Dictionary<string, XmlElement>(StringComparer.Ordinal);
            foreach (XmlElement item in package.SelectNodes("/*/*[local-name()='manifest']/*[local-name()='item']"))
                manifest.Add(item.GetAttribute("id"), item);

            var spine = package.SelectSingleNode("/*/*[local-name()='spine']") as XmlElement;
            if (spine == null)
                throw new InvalidDataException("找不到 EPUB 正文阅读顺序。");

            var navigation = ReadNavigation(archive, publication, manifest, spine.GetAttribute("toc"));
            var chapters = new SortedDictionary<int, string>();
            var text = new StringBuilder();
            int section = 0;
            int readestIndex = -1;
            XmlElement readestItem = null;
            string readestPath = null;
            if (!string.IsNullOrEmpty(readestLocation) && readestLocation.Length <= 4096)
            {
                var cfi = Cfi.Match(readestLocation);
                if (cfi.Success)
                {
                    readestItem = ResolveCfiNode(package.DocumentElement, cfi.Groups["package"].Value) as XmlElement;
                    if (readestItem != null && readestItem.ParentNode != spine)
                        readestItem = null;
                    // A range records the visible span. Resume from its leading paragraph.
                    if (!cfi.Groups["start"].Success ||
                        (cfi.Groups["start"].Length > 0 && cfi.Groups["end"].Length > 0))
                        readestPath = cfi.Groups["path"].Value + cfi.Groups["start"].Value;
                }
            }

            foreach (XmlElement itemRef in spine.SelectNodes("*[local-name()='itemref']"))
            {
                if (itemRef.GetAttribute("linear") == "no")
                    continue;

                XmlElement item;
                if (!manifest.TryGetValue(itemRef.GetAttribute("idref"), out item))
                    throw new InvalidDataException("EPUB 正文引用的文件不在书籍清单中。");
                string mediaType = item.GetAttribute("media-type");
                if (mediaType != "application/xhtml+xml" && mediaType != "text/html")
                    continue;

                var location = Resolve(publication, item.GetAttribute("href"));
                var source = ReadXml(archive, location);
                var body = source.SelectSingleNode("//*[local-name()='body']");
                if (body == null)
                    continue;

                Break(text, 2);
                int start = text.Length;
                var anchors = new Dictionary<string, int>(StringComparer.Ordinal);
                XmlNode paragraph = null;
                if (itemRef == readestItem && readestPath != null)
                    paragraph = FindReadingParagraph(source.DocumentElement, body, readestPath);
                AppendText(body, text, anchors, paragraph, ref readestIndex);
                TrimEnd(text, start);
                if (text.Length == start)
                    continue;

                section++;
                List<KeyValuePair<string, string>> entries;
                bool foundChapter = false;
                if (navigation.TryGetValue(EntryPath(location), out entries))
                {
                    foreach (var entry in entries)
                    {
                        int index = start;
                        if (entry.Key.Length != 0 && !anchors.TryGetValue(entry.Key, out index))
                            continue;

                        while (index < text.Length && char.IsWhiteSpace(text[index]))
                            index++;
                        if (index >= text.Length)
                            continue;

                        if (!chapters.ContainsKey(index))
                            chapters.Add(index, entry.Value);
                        foundChapter = true;
                    }
                }

                if (!foundChapter)
                {
                    var heading = body.SelectSingleNode(
                        ".//*[local-name()='h1' or local-name()='h2' or local-name()='h3']");
                    string title = heading == null ? "" : Normalize(heading.InnerText);
                    if (title.Length == 0)
                        title = "第 " + section + " 节";
                    chapters.Add(start, title);
                }
            }

            if (chapters.Count == 0)
                throw new InvalidDataException("EPUB 没有可读取的文字正文，可能是图片版或受保护的文件。");

            var book = new Book { Content = text.ToString(), ReadestIndex = readestIndex };
            foreach (var chapter in chapters)
                book.Chapters.Add(new Chapter { Title = chapter.Value, Index = chapter.Key });
            return book;
        }
    }

    private static Dictionary<string, List<KeyValuePair<string, string>>> ReadNavigation(
        ZipArchive archive, Uri publication, Dictionary<string, XmlElement> manifest, string tocId)
    {
        var result = new Dictionary<string, List<KeyValuePair<string, string>>>(StringComparer.Ordinal);
        foreach (var item in manifest.Values)
        {
            if (Array.IndexOf(item.GetAttribute("properties").Split(
                (char[])null, StringSplitOptions.RemoveEmptyEntries), "nav") < 0)
                continue;

            var location = Resolve(publication, item.GetAttribute("href"));
            var document = ReadXml(archive, location);
            foreach (XmlElement nav in document.SelectNodes("//*[local-name()='nav']"))
            {
                var kind = nav.GetAttribute("type", "http://www.idpf.org/2007/ops");
                if (Array.IndexOf(kind.Split((char[])null, StringSplitOptions.RemoveEmptyEntries), "toc") < 0)
                    continue;

                foreach (XmlElement link in nav.SelectNodes(".//*[local-name()='a']"))
                    AddNavigation(result, location, link.GetAttribute("href"), link.InnerText);
            }
            if (result.Count > 0)
                return result;
        }

        XmlElement ncx;
        if (manifest.TryGetValue(tocId, out ncx))
        {
            var location = Resolve(publication, ncx.GetAttribute("href"));
            var document = ReadXml(archive, location);
            foreach (XmlElement point in document.SelectNodes(
                "//*[local-name()='navMap']//*[local-name()='navPoint']"))
            {
                var target = point.SelectSingleNode("*[local-name()='content']") as XmlElement;
                var label = point.SelectSingleNode("*[local-name()='navLabel']");
                if (target != null && label != null)
                    AddNavigation(result, location, target.GetAttribute("src"), label.InnerText);
            }
        }
        return result;
    }

    private static void AddNavigation(Dictionary<string, List<KeyValuePair<string, string>>> entries,
        Uri location, string href, string label)
    {
        var reference = Resolve(location, href);
        string title = Normalize(label);
        if (reference == null || title.Length == 0)
            return;

        string path = EntryPath(reference);
        List<KeyValuePair<string, string>> links;
        if (!entries.TryGetValue(path, out links))
        {
            links = new List<KeyValuePair<string, string>>();
            entries.Add(path, links);
        }
        links.Add(new KeyValuePair<string, string>(
            Uri.UnescapeDataString(reference.Fragment.TrimStart('#')), title));
    }

    private static Uri Resolve(Uri location, string href)
    {
        Uri result;
        if (string.IsNullOrWhiteSpace(href) ||
            !Uri.TryCreate(location, href, out result) ||
            result.GetLeftPart(UriPartial.Authority) != "https://epub.invalid")
            return null;
        return result;
    }

    private static string EntryPath(Uri location)
    {
        return Uri.UnescapeDataString(location.AbsolutePath.Substring(1));
    }

    private static XmlDocument ReadXml(ZipArchive archive, Uri location)
    {
        var entry = location == null ? null : archive.GetEntry(EntryPath(location));
        if (entry == null)
            throw new InvalidDataException("EPUB 缺少所需的文件：" +
                (location == null ? "无效路径" : EntryPath(location)));

        var settings = new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Ignore,
            XmlResolver = null,
            MaxCharactersInDocument = 16000000
        };
        var document = new XmlDocument { XmlResolver = null, PreserveWhitespace = true };
        using (var stream = entry.Open())
        using (var reader = XmlReader.Create(stream, settings))
            document.Load(reader);
        return document;
    }

    private static string Normalize(string value)
    {
        return HtmlWhitespace.Replace(value, " ").Trim();
    }

    private static XmlNode ResolveCfiNode(XmlElement element, string path)
    {
        int position = 0;
        while (position < path.Length)
        {
            var match = CfiStep.Match(path, position);
            int index;
            if (!match.Success || !int.TryParse(match.Groups["index"].Value, out index))
                return null;
            position += match.Length;

            int childIndex = 0;
            if (index % 2 == 0)
            {
                if (match.Groups["offset"].Success)
                    return null;
                XmlElement target = null;
                foreach (XmlNode child in element.ChildNodes)
                {
                    var childElement = child as XmlElement;
                    if (childElement != null && ++childIndex == index / 2)
                    {
                        target = childElement;
                        break;
                    }
                }
                var id = Regex.Replace(match.Groups["id"].Value, @"\^(.)", escaped => escaped.Groups[1].Value);
                if (target == null || (id.Length != 0 && target.GetAttribute("id") != id))
                    return null;
                element = target;
                continue;
            }

            // Odd steps address the text between consecutive element children.
            // Check the text offset before using its containing element as the anchor.
            int offset = 0;
            if (position != path.Length || (match.Groups["offset"].Success &&
                !int.TryParse(match.Groups["offset"].Value, out offset)))
                return null;
            foreach (XmlNode child in element.ChildNodes)
            {
                if (child is XmlElement)
                    childIndex++;
                else if (child is XmlCharacterData && !(child is XmlComment) &&
                    childIndex == index / 2 && child.Value.Length > 0)
                {
                    if (offset <= child.Value.Length)
                        return child;
                    offset -= child.Value.Length;
                }
                if (childIndex > index / 2)
                    break;
            }
            return null;
        }
        return element;
    }

    private static XmlNode FindReadingParagraph(XmlElement root, XmlNode body, string path)
    {
        var node = ResolveCfiNode(root, path);
        if (node == null)
            return null;
        if (node == root)
            return body;

        XmlElement paragraph = null;
        for (var element = (node as XmlElement ?? node.ParentNode as XmlElement);
            element != null; element = element.ParentNode as XmlElement)
        {
            string tag = element.LocalName.ToLowerInvariant();
            if (Omitted.Contains(tag) || element.HasAttribute("hidden"))
                return null;
            if (element == body)
                return paragraph ?? node;
            if (paragraph == null && Blocks.Contains(tag))
                paragraph = element;
        }
        return null;
    }

    private static void AppendText(XmlNode node, StringBuilder text, Dictionary<string, int> anchors,
        XmlNode paragraph, ref int readestIndex)
    {
        var element = node as XmlElement;
        if (element == null)
        {
            if (node.NodeType == XmlNodeType.Text || node.NodeType == XmlNodeType.CDATA ||
                node.NodeType == XmlNodeType.SignificantWhitespace || node.NodeType == XmlNodeType.Whitespace)
            {
                string value = HtmlWhitespace.Replace(node.Value, " ");
                if (text.Length == 0 || text[text.Length - 1] == ' ' || text[text.Length - 1] == '\n')
                    value = value.TrimStart(' ');
                if (node == paragraph && value.Trim().Length > 0)
                    readestIndex = text.Length + value.Length - value.TrimStart(' ').Length;
                text.Append(value);
            }
            return;
        }

        string tag = element.LocalName.ToLowerInvariant();
        if (Omitted.Contains(tag) || element.HasAttribute("hidden"))
            return;

        bool block = Blocks.Contains(tag);
        if (block)
            Break(text, 2);

        string id = element.GetAttribute("id");
        if (id.Length == 0 && tag == "a")
            id = element.GetAttribute("name");
        if (id.Length != 0 && !anchors.ContainsKey(id))
            anchors.Add(id, text.Length);

        if (tag == "br")
        {
            if (text.Length > 0 && text[text.Length - 1] == ' ')
                text.Length--;
            if (text.Length > 0)
                text.Append("\r\n");
            return;
        }

        int paragraphStart = text.Length;
        foreach (XmlNode child in element.ChildNodes)
            AppendText(child, text, anchors, paragraph, ref readestIndex);

        if (element == paragraph)
        {
            while (paragraphStart < text.Length && char.IsWhiteSpace(text[paragraphStart]))
                paragraphStart++;
            if (paragraphStart < text.Length)
                readestIndex = paragraphStart;
        }

        if (block)
            Break(text, 2);
        else if (tag == "td" || tag == "th")
            text.Append(' ');
    }

    private static void Break(StringBuilder text, int lines)
    {
        if (text.Length > 0 && text[text.Length - 1] == ' ')
            text.Length--;
        if (text.Length == 0)
            return;

        int trailing = 0;
        for (int i = text.Length - 1; i >= 1 && text[i] == '\n' && text[i - 1] == '\r'; i -= 2)
            trailing++;

        for (; trailing < lines; trailing++)
            text.Append("\r\n");
    }

    private static void TrimEnd(StringBuilder text, int start)
    {
        while (text.Length > start)
        {
            char ch = text[text.Length - 1];
            if (ch != ' ' && ch != '\r' && ch != '\n')
                break;
            text.Length--;
        }
    }
}
"@
    }

    return [ZHEpubReader]::Read($Path, $ReadestLocation)
}

function Read-BookContent {
    param([string]$Path, [string]$ReadestLocation)

    if ([System.IO.Path]::GetExtension($Path) -ieq '.epub') {
        return Read-EpubBook $Path $ReadestLocation
    }
    return [pscustomobject]@{
        Content = Read-TxtContent $Path
        Chapters = @()
    }
}

function Set-TxtContent {
    param([string]$Content)

    $script:TxtContent = $Content
    # 只跳过开头的完整空行，保留正文首行的缩进。
    # 分块和续读仍使用原文件中的字符位置。
    $script:TxtReadableStart = if ([string]::IsNullOrWhiteSpace($Content)) {
        $Content.Length
    } else {
        [regex]::Match($Content, '\A\s*[\r\n]').Length
    }
}

function Read-Config {
    $configPath = $script:ConfigPath
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        $configPath = Join-Path $PSScriptRoot "zHWriter.config.json"
        if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
            return
        }
    }

    try {
        # Windows PowerShell 5.1 的 Get-Content 默认编码可能是 ANSI，
        # 配置文件使用 UTF-8 无 BOM，因此必须显式按 UTF-8 读取中文小说路径。
        $jsonText = [System.IO.File]::ReadAllText(
            $configPath, [System.Text.Encoding]::UTF8
        )
        $config = $jsonText | ConvertFrom-Json

        # 固定只使用右 Ctrl，不再读取历史显隐键配置。
        # 防止旧配置中的 RAlt 或其他键在升级后覆盖右 Ctrl。
        $script:ShowHoldKey = "RCtrl"
        $script:HoldToRead = ($config.HoldToRead -is [bool]) -and $config.HoldToRead

        if ($null -ne $config.LastFile) {
            $candidate = Resolve-ConfigStoredPath (
                [string]$config.LastFile
            )

            if ((Test-MarkdownPath $candidate) -or
                ((Test-BookPath $candidate) -and
                    (Test-Path -LiteralPath $candidate -PathType Leaf))) {
                $script:SavePath = $candidate
            }
            else {
                $script:SavePath = $script:DefaultSavePath
            }
        }

        if ($config.ReadestFolder) {
            $script:ReadestFolder = Resolve-ConfigStoredPath ([string]$config.ReadestFolder)
        }

        $x = 0
        $y = 0
        if ([int]::TryParse([string]$config.WindowPosition.X, [ref]$x) -and
            [int]::TryParse([string]$config.WindowPosition.Y, [ref]$y)) {
            $script:WindowPosition = @{ X = $x; Y = $y }
        }

        if ($null -ne $config.ExpandedWidth) {
            $script:ExpandedWidth = [Math]::Max(
                260,
                [Math]::Min(1400, [double]$config.ExpandedWidth)
            )
        }

        if ($null -ne $config.ExpandedHeight) {
            $script:ExpandedHeight = [Math]::Max(
                70,
                [Math]::Min(900, [double]$config.ExpandedHeight)
            )
        }

        if ($null -ne $config.TextOpacity) {
            $script:TextOpacity = [Math]::Max(
                0.1,
                [Math]::Min(1.0, [double]$config.TextOpacity)
            )
        }

        # 每本书单独记忆滚动位置。配置中允许相对路径，方便搬家。
        if ($null -ne $config.TxtReadingPositions) {
            foreach ($property in $config.TxtReadingPositions.PSObject.Properties) {
                try {
                    $fullPath = Resolve-ConfigStoredPath $property.Name
                    if (-not (Test-BookPath $fullPath)) { continue }

                    $entry = $property.Value
                    $storedCharIndex = -1
                    if ($null -ne $entry.CharIndex) {
                        $storedCharIndex = [Math]::Max(0, [int]$entry.CharIndex)
                    }
                    $script:TxtPositions[$fullPath] = @{
                        CharIndex = $storedCharIndex
                        UpdatedAt = [long]$entry.UpdatedAt
                        Offset   = [Math]::Max(0.0, [double]$entry.Offset)
                        Ratio    = [Math]::Max(0.0, [Math]::Min(1.0, [double]$entry.Ratio))
                        Width    = [Math]::Max(0.0, [double]$entry.Width)
                        FontSize = [Math]::Max(0.0, [double]$entry.FontSize)
                    }
                }
                catch {
                    # 单条记录损坏不影响其他小说阅读位置。
                }
            }
        }
    }
    catch {
        # 配置损坏时使用默认值。
    }
}

function Write-Config {
    try {
        if ($script:Hwnd -ne [IntPtr]::Zero) {
            $rect = New-Object ZHNativeMethods+RECT
            if ([ZHNativeMethods]::GetWindowRect($script:Hwnd, [ref]$rect)) {
                $script:WindowPosition = @{ X = $rect.Left; Y = $rect.Top }
            }
        }

        $positionsToSave = [ordered]@{}
        foreach ($path in @($script:TxtPositions.Keys | Sort-Object)) {
            $entry = $script:TxtPositions[$path]
            $positionsToSave[(Get-ConfigStoredPath $path)] = [ordered]@{
                CharIndex = [int]$entry.CharIndex
                UpdatedAt = [long]$entry.UpdatedAt
                Offset    = [Math]::Round([double]$entry.Offset, 2)
                Ratio     = [Math]::Round([double]$entry.Ratio, 6)
                Width     = [Math]::Round([double]$entry.Width, 1)
                FontSize = [Math]::Round([double]$entry.FontSize, 1)
            }
        }

        $config = [ordered]@{
            LastFile             = Get-ConfigStoredPath $script:SavePath
            WindowPosition       = $script:WindowPosition
            ReadestFolder        = if ($script:ReadestFolder) {
                Get-ConfigStoredPath $script:ReadestFolder
            } else { $null }
            ExpandedWidth        = [Math]::Round($script:ExpandedWidth, 1)
            ExpandedHeight       = [Math]::Round($script:ExpandedHeight, 1)
            TextOpacity          = [Math]::Round($script:TextOpacity, 1)
            ShowHoldKey          = $script:ShowHoldKey
            HoldKeyConfigVersion = 2
            HoldToRead           = $script:HoldToRead
            TxtReadingPositions  = $positionsToSave
        }

        $json = $config | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText(
            $script:ConfigPath,
            $json,
            $utf8NoBom
        )
    }
    catch {
        # 配置保存失败不影响正文保存。
    }
}

Read-Config

if (-not [string]::IsNullOrWhiteSpace($OpenFile)) {
    try {
        $resolved = [System.IO.Path]::GetFullPath(
            $OpenFile.Trim().Trim('"')
        )

        if ((Test-MarkdownPath $resolved) -or
            ((Test-BookPath $resolved) -and
                (Test-Path -LiteralPath $resolved -PathType Leaf))) {
            $script:SavePath = $resolved
        }
    }
    catch {}
}

# -------------------- 窗口 --------------------
$window = New-Object System.Windows.Window
$window.Title              = "zHRead"
$window.Width              = $script:CollapsedWidth
$window.Height             = $script:CollapsedHeight
$window.WindowStyle        = [System.Windows.WindowStyle]::None
$window.ResizeMode         = [System.Windows.ResizeMode]::NoResize
$window.AllowsTransparency = $true
$window.Background         = [System.Windows.Media.Brushes]::Transparent
$window.Topmost            = $true
$window.ShowInTaskbar      = $false
# 显隐键仅用于唤出窗口；不抢占正在使用的其他软件的焦点。
$window.ShowActivated     = $false
$window.SnapsToDevicePixels = $true
$window.UseLayoutRounding   = $true

# 根 Border 平时看不见，缩放时显示。
$rootBorder = New-Object System.Windows.Controls.Border
$rootBorder.BorderThickness = New-Object System.Windows.Thickness(0)
$rootBorder.BorderBrush = [System.Windows.Media.Brushes]::Transparent

# 1/255 不透明度：肉眼不可见，但可确保透明区域接收鼠标，
# 避免滚轮或右键拖动穿透到底下的浏览器。
$hitColor = [System.Windows.Media.Color]::FromArgb(1, 0, 0, 0)
$hitBrush = New-Object System.Windows.Media.SolidColorBrush($hitColor)
$rootBorder.Background = $hitBrush
$window.Content = $rootBorder

$grid = New-Object System.Windows.Controls.Grid
$grid.Background = [System.Windows.Media.Brushes]::Transparent
$rootBorder.Child = $grid

$editor = New-Object System.Windows.Controls.TextBox
$editor.AcceptsReturn = $true
$editor.AcceptsTab = $true
$editor.TextWrapping = [System.Windows.TextWrapping]::Wrap
$editor.VerticalScrollBarVisibility =
    [System.Windows.Controls.ScrollBarVisibility]::Hidden
$editor.HorizontalScrollBarVisibility =
    [System.Windows.Controls.ScrollBarVisibility]::Disabled
$editor.Background = [System.Windows.Media.Brushes]::Transparent
$editor.BorderThickness = New-Object System.Windows.Thickness(0)
$editor.Padding = New-Object System.Windows.Thickness(5, 3, 5, 3)
$editor.FontFamily =
    New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
$editor.FontSize = $script:FixedFontSize
$editor.Foreground = [System.Windows.Media.Brushes]::White
$editor.CaretBrush = [System.Windows.Media.Brushes]::White
$editor.Opacity = $script:TextOpacity
$editor.SpellCheck.IsEnabled = $false
$editor.Visibility = [System.Windows.Visibility]::Hidden
$grid.Children.Add($editor) | Out-Null

$zh = New-Object System.Windows.Controls.TextBlock
$zh.Text = "zH"
$zh.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
$zh.FontSize = 17
$zh.FontWeight = [System.Windows.FontWeights]::SemiBold
$zh.Foreground = [System.Windows.Media.Brushes]::White
$zh.HorizontalAlignment =
    [System.Windows.HorizontalAlignment]::Center
$zh.VerticalAlignment =
    [System.Windows.VerticalAlignment]::Center
$zh.IsHitTestVisible = $false
$grid.Children.Add($zh) | Out-Null

$status = New-Object System.Windows.Controls.TextBlock
$status.Text = ""
$status.FontFamily =
    New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
$status.FontSize = 11
$status.HorizontalAlignment =
    [System.Windows.HorizontalAlignment]::Right
$status.VerticalAlignment =
    [System.Windows.VerticalAlignment]::Bottom
$status.Margin = New-Object System.Windows.Thickness(0, 0, 6, 3)
$status.Visibility = [System.Windows.Visibility]::Hidden
$status.IsHitTestVisible = $false
$grid.Children.Add($status) | Out-Null

# -------------------- 右键菜单 --------------------
$contextMenu = New-Object System.Windows.Controls.ContextMenu

$fileHeader = New-Object System.Windows.Controls.MenuItem
$fileHeader.Header = "当前文件"
$fileHeader.IsEnabled = $false
$contextMenu.Items.Add($fileHeader) | Out-Null

$separator1 = New-Object System.Windows.Controls.Separator
$contextMenu.Items.Add($separator1) | Out-Null

$saveMenuItem = New-Object System.Windows.Controls.MenuItem
$saveMenuItem.Header = "保存    Ctrl+S"
$contextMenu.Items.Add($saveMenuItem) | Out-Null

$openMenuItem = New-Object System.Windows.Controls.MenuItem
$openMenuItem.Header = "打开文件（Markdown / TXT / EPUB）    Ctrl+O"
$contextMenu.Items.Add($openMenuItem) | Out-Null

$readestMenuItem = New-Object System.Windows.Controls.MenuItem
$readestMenuItem.Header = "Readest 本地书库..."
$contextMenu.Items.Add($readestMenuItem) | Out-Null

$readestFolderMenuItem = New-Object System.Windows.Controls.MenuItem
$readestFolderMenuItem.Header = "选择 Readest 书库位置..."
$contextMenu.Items.Add($readestFolderMenuItem) | Out-Null

$saveAsMenuItem = New-Object System.Windows.Controls.MenuItem
$saveAsMenuItem.Header = "另存为    Ctrl+Shift+S"
$contextMenu.Items.Add($saveAsMenuItem) | Out-Null

# 可按百分比、章节标题或关键词快速跳转。
$jumpMenuItem = New-Object System.Windows.Controls.MenuItem
$jumpMenuItem.Header = "跳转小说位置...    Ctrl+G"
$jumpMenuItem.IsEnabled = $false
$contextMenu.Items.Add($jumpMenuItem) | Out-Null

$epubMenuItem = New-Object System.Windows.Controls.MenuItem
$epubMenuItem.Header = "EPUB 章节"
$epubMenuItem.Visibility = [System.Windows.Visibility]::Collapsed
$contextMenu.Items.Add($epubMenuItem) | Out-Null

$epubContentsMenuItem = New-Object System.Windows.Controls.MenuItem
$epubContentsMenuItem.Header = "章节目录..."
$epubMenuItem.Items.Add($epubContentsMenuItem) | Out-Null

$epubPreviousMenuItem = New-Object System.Windows.Controls.MenuItem
$epubPreviousMenuItem.Header = "上一章"
$epubMenuItem.Items.Add($epubPreviousMenuItem) | Out-Null

$epubNextMenuItem = New-Object System.Windows.Controls.MenuItem
$epubNextMenuItem.Header = "下一章"
$epubMenuItem.Items.Add($epubNextMenuItem) | Out-Null

$holdToReadMenuItem = New-Object System.Windows.Controls.MenuItem
$holdToReadMenuItem.Header = "按住阅读（右 Ctrl）"
$holdToReadMenuItem.IsCheckable = $true
$holdToReadMenuItem.IsChecked = $script:HoldToRead
$contextMenu.Items.Add($holdToReadMenuItem) | Out-Null

$separator2 = New-Object System.Windows.Controls.Separator
$contextMenu.Items.Add($separator2) | Out-Null

$toggleMenuItem = New-Object System.Windows.Controls.MenuItem
$toggleMenuItem.Header = "展开"
$contextMenu.Items.Add($toggleMenuItem) | Out-Null

$separator3 = New-Object System.Windows.Controls.Separator
$contextMenu.Items.Add($separator3) | Out-Null

$exitMenuItem = New-Object System.Windows.Controls.MenuItem
$exitMenuItem.Header = "保存并退出    Ctrl+Shift+Q"
$contextMenu.Items.Add($exitMenuItem) | Out-Null

$rootBorder.ContextMenu = $contextMenu

$workArea = [System.Windows.SystemParameters]::WorkArea
$window.Left = [Math]::Max(
    $workArea.Left + 10,
    $workArea.Right - $script:ExpandedWidth - 30
)
$window.Top = $workArea.Top + 55

function Restore-WindowPosition {
    if ($null -eq $script:WindowPosition) { return }

    # 屏幕和窗口都使用 Win32 桌面坐标，支持副屏的负坐标。
    $point = [System.Drawing.Point]::new($script:WindowPosition.X, $script:WindowPosition.Y)
    $area = [System.Windows.Forms.Screen]::FromPoint($point).WorkingArea
    if (-not $area.Contains($point)) { return }

    $rect = New-Object ZHNativeMethods+RECT
    if ([ZHNativeMethods]::GetWindowRect($script:Hwnd, [ref]$rect)) {
        $rightmost = [Math]::Max($area.Left, $area.Right - ($rect.Right - $rect.Left))
        $bottommost = [Math]::Max($area.Top, $area.Bottom - ($rect.Bottom - $rect.Top))
        [ZHNativeMethods]::SetWindowPosition($script:Hwnd,
            [Math]::Min($point.X, $rightmost), [Math]::Min($point.Y, $bottommost))
    }
}

# -------------------- 状态提示 --------------------
$statusTimer = New-Object System.Windows.Threading.DispatcherTimer
$statusTimer.Interval = [TimeSpan]::FromMilliseconds(900)
$statusTimer.Add_Tick({
    $statusTimer.Stop()
    $status.Visibility = [System.Windows.Visibility]::Hidden
    $status.Text = ""
})

function Show-Status {
    param(
        [string]$Message,
        [bool]$KeepBorder = $false
    )

    $status.Foreground = $editor.Foreground
    $status.Opacity = [Math]::Max(0.4, $script:TextOpacity)
    $status.Text = $Message
    $status.Visibility = [System.Windows.Visibility]::Visible

    if (-not $KeepBorder) {
        $statusTimer.Stop()
        $statusTimer.Start()
    }
}

function Get-CurrentFileName {
    try {
        return [System.IO.Path]::GetFileName($script:SavePath)
    }
    catch {
        return "未命名.md"
    }
}

# -------------------- TXT 分块阅读 / 阅读进度 --------------------
# 长篇 TXT 只将附近约 3 万字符交给 WPF 排版。完整正文存在 TxtContent，
# 以全文件字符偏移（CharIndex）保存位置，窗口宽度变化不再依赖像素高度。
function Get-EditorScrollViewer {
    try {
        $editor.ApplyTemplate() | Out-Null
        $viewer = $editor.Template.FindName("PART_ContentHost", $editor)
        if ($viewer -is [System.Windows.Controls.ScrollViewer]) {
            return $viewer
        }
    }
    catch {}
    return $null
}

function Update-ReadingWheelCapture {
    [ZHNativeMethods]::ReadingWheelEnabled = $script:ReadingWheelReady -and
        -not $contextMenu.IsOpen -and -not $script:OpenDialogActive -and
        -not $script:TxtJumpDialogOpen
    if (-not [ZHNativeMethods]::ReadingWheelEnabled) {
        [ZHNativeMethods]::ClearReadingWheel()
    }
}

function Update-HoldReadingMode {
    $script:ReadingWheelReady = $false
    [ZHNativeMethods]::ClearReadingWheel()
    if ($script:HoldToRead -and $script:IsTextMode) {
        # 展开后右键点正文也使用应用菜单，方便直接关闭按住阅读。
        $editor.ContextMenu = $contextMenu
        $script:ReadingWheelReady = [ZHNativeMethods]::StartReadingWheel()
    }
    else {
        $editor.ContextMenu = $null
        [ZHNativeMethods]::StopReadingWheel()
    }
    Update-ReadingWheelCapture
}

function Scroll-HeldReading {
    param([switch]$FlushLayout)

    $steps = [ZHNativeMethods]::TakeReadingWheelSteps()
    if ($script:IsCollapsed -or $script:IsResizing -or
        ($steps -eq 0 -and -not $FlushLayout)) {
        return
    }

    $viewer = Get-EditorScrollViewer
    if ($null -eq $viewer) { return }

    # 复用 WPF 对普通滚轮的处理，包括系统的滚动行数设置。
    if ($steps -ne 0) {
        $script:TxtPositionPinned = $false
        $script:TxtWheelPending = $true
        $delta = 120 * [Math]::Sign($steps)
        for ($step = 0; $step -lt [Math]::Abs($steps); $step++) {
            $wheel = [System.Windows.Input.MouseWheelEventArgs]::new(
                [System.Windows.Input.Mouse]::PrimaryDevice,
                [Environment]::TickCount, $delta)
            $wheel.RoutedEvent = [System.Windows.Input.Mouse]::MouseWheelEvent
            $viewer.RaiseEvent($wheel)
        }
    }

    # 平时由 WPF 自行合并布局；保存位置前才等待最后一次滚动落地。
    if ($FlushLayout) {
        $viewer.UpdateLayout()
    }
}

function Get-VisibleTxtCharIndex {
    if (-not $script:IsTextMode -or $script:TxtUpdatingChunk) {
        return 0
    }
    try {
        $line = $editor.GetFirstVisibleLineIndex()
        if ($line -ge 0) {
            $localIndex = [Math]::Max(0,
                [int]$editor.GetCharacterIndexFromLineIndex($line))
            return [Math]::Min($script:TxtContent.Length,
                $script:TxtChunkStart + $localIndex)
        }
    }
    catch {}
    # WPF 在换块/重排时可能暂时报告无可见行。此时不能拿分块起点
    # 覆盖上次确认的阅读位置，否则会出现跳回旧进度。
    $entry = $script:TxtPositions[$script:SavePath]
    if ($null -ne $entry -and [int]$entry.CharIndex -ge 0) {
        return [Math]::Max($script:TxtReadableStart,
            [Math]::Min($script:TxtContent.Length, [int]$entry.CharIndex))
    }
    return [Math]::Min($script:TxtContent.Length, $script:TxtChunkStart)
}

function Get-SavedTxtCharIndex {
    $entry = $script:TxtPositions[$script:SavePath]
    if ($null -eq $entry) { return $script:TxtReadableStart }
    # 兼容 v1.7 的 Offset/Ratio 记录：旧记录没有 CharIndex。
    $charIndex = if ([int]$entry.CharIndex -ge 0) {
        [int]$entry.CharIndex
    } else {
        [int]([double]$entry.Ratio * $script:TxtContent.Length)
    }
    return [Math]::Max($script:TxtReadableStart,
        [Math]::Min($script:TxtContent.Length, $charIndex))
}

function Save-ReadingPosition {
    if (-not $script:IsTextMode -or
        $script:TxtReadableStart -eq $script:TxtContent.Length -or
        -not $script:TextPositionReady -or
        $script:IsCollapsed -or $script:TxtUpdatingChunk -or
        $script:TxtPositionPinned) {
        return $false
    }
    try {
        $charIndex = [int](Get-VisibleTxtCharIndex)
        $viewer = Get-EditorScrollViewer
        $offset = if ($null -ne $viewer) {
            [Math]::Max(0.0, [double]$viewer.VerticalOffset)
        } else { 0.0 }
        $ratio = if ($script:TxtContent.Length -gt 0) {
            [double]$charIndex / $script:TxtContent.Length
        } else { 0.0 }
        $previous = $script:TxtPositions[$script:SavePath]
        $updatedAt = if ($null -ne $previous -and $previous.CharIndex -eq $charIndex) {
            $previous.UpdatedAt
        } else { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
        $script:TxtPositions[$script:SavePath] = @{
            CharIndex = $charIndex
            UpdatedAt = [long]$updatedAt
            Offset    = $offset
            Ratio     = $ratio
            Width     = [double]$window.ActualWidth
            FontSize  = [double]$editor.FontSize
        }
        return $true
    }
    catch { return $false }
}

function Scroll-TxtLineToTop {
    param([int]$Line)

    $editor.ScrollToLine($Line)
    $editor.UpdateLayout()
    $viewer = Get-EditorScrollViewer
    if ($null -eq $viewer) { return }

    # ScrollToLine 只保证该行可见。把该行放回视口顶部才是恢复阅读位置。
    $lineStart = $editor.GetCharacterIndexFromLineIndex($Line)
    if ($lineStart -lt 0) { return }
    $lineRect = $editor.GetRectFromCharacterIndex($lineStart)
    if (-not $lineRect.IsEmpty) {
        $viewer.ScrollToVerticalOffset($viewer.VerticalOffset + $lineRect.Top)
        $viewer.UpdateLayout()
    }
}

# Bias=Earlier：向上阅读跨过分块边界时，多保留一段前文。
function Set-TxtChunk {
    param(
        [int]$AnchorIndex = 0,
        [switch]$Earlier
    )
    if (-not $script:IsTextMode) { return }
    $length = $script:TxtContent.Length
    $anchor = [Math]::Max($script:TxtReadableStart, [Math]::Min($length, $AnchorIndex))
    $before = if ($Earlier) { 18000 } else { 6000 }
    $start = [Math]::Max($script:TxtReadableStart, $anchor - $before)
    # 尽量从自然换行处开始，避免正文被截成半句话。
    if ($start -gt $script:TxtReadableStart) {
        $lineBreak = $script:TxtContent.IndexOf([char]10, $start,
            [Math]::Min(400, $length - $start))
        if ($lineBreak -ge 0 -and $lineBreak -lt $anchor) {
            $start = $lineBreak + 1
        }
    }
    $end = [Math]::Min($length, $start + 32000)
    if ($end -lt $length) {
        $lineBreak = $script:TxtContent.IndexOf([char]10, $end,
            [Math]::Min(500, $length - $end))
        if ($lineBreak -ge 0) { $end = $lineBreak + 1 }
    }

    # 先阻止进度定时器误记为开头，再替换当前约 3 万字。
    $script:TxtUpdatingChunk = $true
    $script:TextPositionReady = $false
    try {
        $script:TxtChunkStart = $start
        $script:TxtChunkEnd = $end
        $editor.Text = $script:TxtContent.Substring($start, $end - $start)
        $localIndex = [Math]::Max(0,
            [Math]::Min($editor.Text.Length, $anchor - $start))
        # 不能把光标设在分块 0 处：TextBox 获得焦点后会试图滚回
        # 光标，造成跳转后突然回滚及反复自动滚动。
        $editor.CaretIndex = $localIndex
        if (-not $script:IsCollapsed -and $start -lt $end) {
            $editor.UpdateLayout()
            $line = $editor.GetLineIndexFromCharacterIndex($localIndex)
            if ($line -ge 0) { Scroll-TxtLineToTop $line }
        }
    }
    finally {
        $script:TxtUpdatingChunk = $false
    }
    if (-not $script:IsCollapsed) {
        $script:TextPositionReady = $true
    }
}

function Restore-ReadingPosition {
    if (-not $script:IsTextMode -or $script:IsCollapsed -or
        $script:TxtUpdatingChunk) { return }
    if ($script:TxtReadableStart -eq $script:TxtContent.Length) {
        $script:TextPositionReady = $true
        return
    }
    try {
        $anchor = [int](Get-SavedTxtCharIndex)
        # 不在当前分块内时才重建，避免折叠/展开重复排版。
        if ($anchor -lt $script:TxtChunkStart -or
            $anchor -ge $script:TxtChunkEnd) {
            Set-TxtChunk -AnchorIndex $anchor
            return
        }
        $editor.UpdateLayout()
        $index = [Math]::Max(0,
            [Math]::Min($editor.Text.Length, $anchor - $script:TxtChunkStart))
        $line = $editor.GetLineIndexFromCharacterIndex($index)
        if ($line -lt 0) { return }
        Scroll-TxtLineToTop $line
        $script:TextPositionReady = $true
    }
    catch { $script:TextPositionReady = $false }
}

function Check-TxtChunkBoundary {
    if (-not $script:IsTextMode -or $script:IsCollapsed -or
        $script:IsResizing -or -not $script:TextPositionReady -or
        $script:TxtUpdatingChunk -or $script:TxtPositionPinned) {
        return
    }
    try {
        $viewer = Get-EditorScrollViewer
        if ($null -eq $viewer -or $viewer.ScrollableHeight -le 0) { return }
        $fraction = [double]$viewer.VerticalOffset /
            [double]$viewer.ScrollableHeight
        $anchor = [int](Get-VisibleTxtCharIndex)
        if ($fraction -gt 0.82 -and
            $script:TxtChunkEnd -lt $script:TxtContent.Length) {
            Set-TxtChunk -AnchorIndex $anchor
            $script:TxtLastRebaseAt = [ZHNativeMethods]::GetTickCount64()
        }
        elseif ($fraction -lt 0.12 -and $script:TxtChunkStart -gt $script:TxtReadableStart) {
            Set-TxtChunk -AnchorIndex $anchor -Earlier
            $script:TxtLastRebaseAt = [ZHNativeMethods]::GetTickCount64()
        }
    }
    catch {}
}

# 跳转直接使用内存中的完整小说，避免从头滚动和反复读取文件。
# 先存目标字符位置，再更换约 3 万字的显示分块，兼容隐藏/折叠状态。
function Jump-ToTxtIndex {
    param([int]$Index, [switch]$DuringLoad)

    if (-not $script:IsTextMode) { return }
    $total = $script:TxtContent.Length
    if ($total -eq $script:TxtReadableStart) {
        Show-Status '文件没有可阅读的正文'
        return
    }
    $target = [Math]::Max($script:TxtReadableStart, [Math]::Min($total - 1, $Index))
    $fraction = [double]$target / $total

    # 在窗口隐藏或布局未完成时也能保证这次跳转不会被旧滚动值覆盖。
    $script:TxtPositionPinned = $true
    $script:TxtWheelPending = $false
    $script:TxtLastRebaseAt = [ZHNativeMethods]::GetTickCount64()
    $script:TxtPositions[$script:SavePath] = @{
        CharIndex = [int]$target
        UpdatedAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        Offset    = 0.0
        Ratio     = $fraction
        Width     = [double]$script:ExpandedWidth
        FontSize  = [double]$editor.FontSize
    }
    Set-TxtChunk -AnchorIndex $target
    # 分块初始化可能产生 ScrollChanged；以用户指定的位置为准。
    $script:TxtPositions[$script:SavePath].CharIndex = [int]$target
    $script:TxtPositions[$script:SavePath].Ratio = $fraction
    if ($DuringLoad) { return }
    Write-Config

    $percentLabel = $fraction.ToString('P1',
        [System.Globalization.CultureInfo]::GetCultureInfo('zh-CN'))
    Show-Status ("已跳转至 " + $percentLabel)
}

function Find-TxtJumpKeyword {
    param([string]$Keyword)
    if ([string]::IsNullOrWhiteSpace($Keyword)) { return -1 }

    $keywordText = $Keyword.Trim()
    $contents = $script:TxtContent
    $comparison = [System.StringComparison]::OrdinalIgnoreCase
    $start = [int](Get-SavedTxtCharIndex)
    if (-not $script:IsCollapsed -and $script:TextPositionReady) {
        $start = [int](Get-VisibleTxtCharIndex)
    }
    $start = [Math]::Max(0, [Math]::Min($contents.Length, $start))

    # 优先向当前阅读位置后面搜索；找不到再从开头搜索。
    $found = $contents.IndexOf($keywordText, $start, $comparison)
    if ($found -lt 0) {
        $found = $contents.IndexOf($keywordText, $comparison)
    }
    if ($found -lt 0) { return -1 }

    # 有些 TXT 开头包含目录。若在开头 3% 处命中并存在后续同名标题，
    # 优先跳到后面的正文，避免误停在目录里。
    $firstFew = [Math]::Min(30000, [int]($contents.Length * 0.03))
    if ($found -lt $firstFew) {
        $nextStart = $found + $keywordText.Length
        if ($nextStart -lt $contents.Length) {
            $next = $contents.IndexOf($keywordText, $nextStart, $comparison)
            if ($next -ge 0) { $found = $next }
        }
    }
    return [int]$found
}

function Show-TxtJumpDialog {
    if (-not $script:IsTextMode) {
        Show-Status '只有阅读模式支持跳转'
        return
    }
    if ($script:TxtReadableStart -eq $script:TxtContent.Length) {
        Show-Status '文件没有可阅读的正文'
        return
    }
    if ($script:TxtJumpDialogOpen) { return }

    $script:TxtJumpDialogOpen = $true
    Update-ReadingWheelCapture
    $script:TxtJumpRequest = $null

    try {
        $dialog = New-Object System.Windows.Window
        $dialog.Title = '跳转小说阅读位置'
        $dialog.Width = 435
        $dialog.Height = 310
        $dialog.MinWidth = 435
        $dialog.MinHeight = 310
        $dialog.MaxWidth = 435
        $dialog.MaxHeight = 310
        $dialog.ResizeMode = [System.Windows.ResizeMode]::NoResize
        $dialog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen
        $dialog.Topmost = $true
        $dialog.ShowInTaskbar = $false
        $dialog.Background = [System.Windows.Media.Brushes]::White

        $panel = New-Object System.Windows.Controls.StackPanel
        $panel.Margin = New-Object System.Windows.Thickness(18)
        $dialog.Content = $panel

        $currentIndex = if (-not $script:IsCollapsed -and
            $script:TextPositionReady) {
            [int](Get-VisibleTxtCharIndex)
        } else {
            [int](Get-SavedTxtCharIndex)
        }
        $currentPercent = if ($script:TxtContent.Length -gt 0) {
            100.0 * $currentIndex / $script:TxtContent.Length
        } else { 0.0 }

        $summary = New-Object System.Windows.Controls.TextBlock
        $summary.Text = ('当前阅读进度：{0:F2}%' -f $currentPercent)
        $summary.FontSize = 13
        $summary.Margin = New-Object System.Windows.Thickness(0, 0, 0, 14)
        $panel.Children.Add($summary) | Out-Null

        $percentLabel = New-Object System.Windows.Controls.TextBlock
        $percentLabel.Text = '按百分比跳转（0 - 100，例如 35.5）'
        $percentLabel.FontSize = 13
        $panel.Children.Add($percentLabel) | Out-Null

        $percentRow = New-Object System.Windows.Controls.StackPanel
        $percentRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $percentRow.Margin = New-Object System.Windows.Thickness(0, 7, 0, 17)
        $panel.Children.Add($percentRow) | Out-Null
        $percentInput = New-Object System.Windows.Controls.TextBox
        $percentInput.Width = 280
        $percentInput.Height = 29
        $percentInput.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
        $percentInput.Text = [Math]::Round($currentPercent, 2).ToString(
            [System.Globalization.CultureInfo]::InvariantCulture)
        $percentRow.Children.Add($percentInput) | Out-Null
        $percentButton = New-Object System.Windows.Controls.Button
        $percentButton.Content = '跳转'
        $percentButton.Width = 90
        $percentButton.Height = 29
        $percentButton.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
        $percentRow.Children.Add($percentButton) | Out-Null

        $keywordLabel = New-Object System.Windows.Controls.TextBlock
        $keywordLabel.Text = '或按章节标题 / 关键词（例如 第120章）'
        $keywordLabel.FontSize = 13
        $panel.Children.Add($keywordLabel) | Out-Null

        $keywordRow = New-Object System.Windows.Controls.StackPanel
        $keywordRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $keywordRow.Margin = New-Object System.Windows.Thickness(0, 7, 0, 8)
        $panel.Children.Add($keywordRow) | Out-Null
        $keywordInput = New-Object System.Windows.Controls.TextBox
        $keywordInput.Width = 280
        $keywordInput.Height = 29
        $keywordInput.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
        $keywordRow.Children.Add($keywordInput) | Out-Null
        $keywordButton = New-Object System.Windows.Controls.Button
        $keywordButton.Content = '查找跳转'
        $keywordButton.Width = 90
        $keywordButton.Height = 29
        $keywordButton.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
        $keywordRow.Children.Add($keywordButton) | Out-Null

        $hint = New-Object System.Windows.Controls.TextBlock
        $hint.Text = '松开右 Ctrl 后，跳转窗口仍可正常输入。'
        $hint.Foreground = [System.Windows.Media.Brushes]::Gray
        $hint.FontSize = 11
        $hint.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        $panel.Children.Add($hint) | Out-Null

        # 使用 script 作用域，使模态窗口点击回调不依赖局部变量捕获。
        $script:TxtJumpWindow = $dialog
        $script:TxtJumpPercentInput = $percentInput
        $script:TxtJumpKeywordInput = $keywordInput

        $percentButton.Add_Click({
            $text = ($script:TxtJumpPercentInput.Text.Trim() -replace '[%％]$', '').Trim()
            $percent = 0.0
            $ok = [double]::TryParse($text,
                [System.Globalization.NumberStyles]::Float,
                [System.Globalization.CultureInfo]::InvariantCulture,
                [ref]$percent)
            if (-not $ok -or [double]::IsNaN($percent) -or
                [double]::IsInfinity($percent) -or
                $percent -lt 0 -or $percent -gt 100) {
                [System.Windows.MessageBox]::Show(
                    '请输入 0 到 100 的数字，例如 35.5。', '跳转小说',
                    [System.Windows.MessageBoxButton]::OK,
                    [System.Windows.MessageBoxImage]::Information
                ) | Out-Null
                return
            }
            $script:TxtJumpRequest = @{
                Mode = 'Percent'
                Value = $percent
            }
            $script:TxtJumpWindow.Close()
        })
        $keywordButton.Add_Click({
            $keyword = $script:TxtJumpKeywordInput.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($keyword)) {
                [System.Windows.MessageBox]::Show(
                    '请输入小说里真实存在的章节标题或关键词。', '跳转小说',
                    [System.Windows.MessageBoxButton]::OK,
                    [System.Windows.MessageBoxImage]::Information
                ) | Out-Null
                return
            }
            $script:TxtJumpRequest = @{
                Mode = 'Keyword'
                Value = $keyword
            }
            $script:TxtJumpWindow.Close()
        })

        # 不设置 Owner：松开右 Ctrl 隐藏 zH 主窗口时，跳转对话框不会随之隐藏。
        $dialog.Add_ContentRendered({ $script:TxtJumpPercentInput.Focus() | Out-Null })
        $dialog.ShowDialog() | Out-Null

        if ($null -ne $script:TxtJumpRequest) {
            if ($script:TxtJumpRequest.Mode -eq 'Percent') {
                $point = [int]([Math]::Floor(
                    $script:TxtContent.Length *
                    ([double]$script:TxtJumpRequest.Value / 100.0)))
                Jump-ToTxtIndex -Index $point
            }
            else {
                $point = Find-TxtJumpKeyword -Keyword ([string]$script:TxtJumpRequest.Value)
                if ($point -ge 0) {
                    Jump-ToTxtIndex -Index $point
                }
                else {
                    [System.Windows.MessageBox]::Show(
                        '未找到该章节标题或关键词，请检查正文里的实际写法。',
                        '跳转小说',
                        [System.Windows.MessageBoxButton]::OK,
                        [System.Windows.MessageBoxImage]::Information
                    ) | Out-Null
                }
            }
        }
    }
    finally {
        $script:TxtJumpRequest = $null
        $script:TxtJumpWindow = $null
        $script:TxtJumpPercentInput = $null
        $script:TxtJumpKeywordInput = $null
        $script:TxtJumpDialogOpen = $false
        Update-ReadingWheelCapture
    }
}

function Get-CurrentEpubChapterIndex {
    $index = if ($script:TxtPositionPinned -or $script:IsCollapsed -or
        -not $script:TextPositionReady) {
        Get-SavedTxtCharIndex
    } else {
        Get-VisibleTxtCharIndex
    }

    for ($i = $script:EpubChapters.Count - 1; $i -ge 0; $i--) {
        if ($script:EpubChapters[$i].Index -le $index) { return $i }
    }
    return -1
}

function Jump-ToEpubChapter {
    param([int]$ChapterIndex)

    if ($ChapterIndex -lt 0 -or $ChapterIndex -ge $script:EpubChapters.Count) { return }
    $chapter = $script:EpubChapters[$ChapterIndex]
    Jump-ToTxtIndex -Index $chapter.Index
    Show-Status $chapter.Title
}

function Show-ReaderListDialog {
    param(
        [string]$Title,
        [string]$ButtonText,
        [System.Collections.IEnumerable]$Items,
        [int]$SelectedIndex,
        [int]$Height = 535
    )

    if ($script:OpenDialogActive) { return -1 }

    $dialog = New-Object System.Windows.Window
    $dialog.Title = $Title
    $dialog.Width = 460
    $dialog.Height = $Height
    $dialog.MinWidth = 300
    $dialog.MinHeight = 240
    $dialog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen
    $dialog.Topmost = $true
    $dialog.ShowInTaskbar = $false

    $panel = New-Object System.Windows.Controls.DockPanel
    $panel.Margin = New-Object System.Windows.Thickness(12)
    $dialog.Content = $panel

    $button = New-Object System.Windows.Controls.Button
    $button.Content = $ButtonText
    $button.IsDefault = $true
    $button.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
    $button.Height = 30
    [System.Windows.Controls.DockPanel]::SetDock($button, [System.Windows.Controls.Dock]::Bottom)
    $panel.Children.Add($button) | Out-Null

    $list = New-Object System.Windows.Controls.ListBox
    $list.ItemsSource = $Items
    $list.DisplayMemberPath = 'Title'
    $list.SelectedIndex = $SelectedIndex
    $panel.Children.Add($list) | Out-Null

    $button.Add_Click({
        param($sender, $eventArgs)
        [System.Windows.Window]::GetWindow($sender).DialogResult = $true
    })
    $list.Add_MouseDoubleClick({
        param($sender, $eventArgs)
        if ($eventArgs.OriginalSource -is [System.Windows.DependencyObject] -and
            $null -ne [System.Windows.Controls.ItemsControl]::ContainerFromElement(
                $sender, $eventArgs.OriginalSource)) {
            [System.Windows.Window]::GetWindow($sender).DialogResult = $true
        }
    })
    $dialog.Add_PreviewKeyDown({
        param($sender, $eventArgs)
        if ($eventArgs.Key -eq [System.Windows.Input.Key]::Escape) {
            $eventArgs.Handled = $true
            $sender.DialogResult = $false
        }
    })

    # 列表单独显示，松开右 Ctrl 时仍可选择。
    $script:OpenDialogActive = $true
    Update-ReadingWheelCapture
    try {
        if ($null -ne $list.SelectedItem) {
            $list.ScrollIntoView($list.SelectedItem)
        }
        if ($dialog.ShowDialog() -eq $true) { return $list.SelectedIndex }
        return -1
    }
    finally {
        $script:OpenDialogActive = $false
        Update-ReadingWheelCapture
    }
}

function Show-EpubChapterDialog {
    if ($script:EpubChapters.Count -eq 0) { return }

    $options = @{
        Title = 'EPUB 章节目录'
        ButtonText = '跳到所选章节'
        Items = $script:EpubChapters
        SelectedIndex = [Math]::Max(0, (Get-CurrentEpubChapterIndex))
    }
    Jump-ToEpubChapter -ChapterIndex (Show-ReaderListDialog @options)
}

function Update-FileMode {
    $script:IsTextMode = Test-BookPath $script:SavePath
    $script:EpubChapters = @()
    $script:TextPositionReady = $false
    $script:TxtPositionPinned = $false
    $script:TxtWheelPending = $false
    $editor.IsReadOnly = $script:IsTextMode
    # 只读正文无需生成撤销记录。
    $editor.IsUndoEnabled = -not $script:IsTextMode
    $saveMenuItem.IsEnabled = -not $script:IsTextMode
    $saveAsMenuItem.IsEnabled = -not $script:IsTextMode
    $jumpMenuItem.IsEnabled = $script:IsTextMode
    if ($script:IsTextMode) {
        $format = [System.IO.Path]::GetExtension($script:SavePath).TrimStart('.').ToUpperInvariant()
        $window.Title = "zHRead · $format 阅读模式"
        $exitMenuItem.Header = "退出    Ctrl+Shift+Q"
    }
    else {
        Set-TxtContent ""
        $script:TxtChunkStart = 0
        $script:TxtChunkEnd = 0
        $window.Title = "zHRead"
        $exitMenuItem.Header = "保存并退出    Ctrl+Shift+Q"
    }
    Update-HoldReadingMode
}

# -------------------- 文件 --------------------
function Save-Note {
    param(
        [bool]$ShowMessage = $false,
        [bool]$AllowSaveAsFallback = $true
    )

    # 即使通过快捷键或内部调用，也保护只读文件。
    if ($script:IsTextMode) {
        if ($ShowMessage) { Show-Status "阅读模式下不能保存" }
        return $false
    }

    try {
        if (-not (Test-MarkdownPath $script:SavePath)) {
            throw "当前保存路径无效。"
        }

        $script:SavePath = [System.IO.Path]::GetFullPath(
            $script:SavePath.Trim().Trim('"')
        )

        $directory = [System.IO.Path]::GetDirectoryName(
            $script:SavePath
        )

        if (
            -not [string]::IsNullOrWhiteSpace($directory) -and
            -not (Test-Path -LiteralPath $directory)
        ) {
            [System.IO.Directory]::CreateDirectory(
                $directory
            ) | Out-Null
        }

        [System.IO.File]::WriteAllText(
            $script:SavePath,
            $editor.Text,
            $utf8NoBom
        )

        $script:IsDirty = $false
        Write-Config

        if ($ShowMessage -and -not $script:IsCollapsed) {
            Show-Status (
                "已保存 · " + (Get-CurrentFileName)
            )
        }

        return $true
    }
    catch {
        $message = $_.Exception.Message

        if ($AllowSaveAsFallback) {
            $result = [System.Windows.MessageBox]::Show(
                "保存失败：$message`n`n请选择新的保存位置。",
                "zHRead",
                [System.Windows.MessageBoxButton]::OKCancel,
                [System.Windows.MessageBoxImage]::Warning
            )

            if (
                $result -eq
                [System.Windows.MessageBoxResult]::OK
            ) {
                return Save-MarkdownAsDialog -FromSaveFailure
            }

            return $false
        }

        [System.Windows.MessageBox]::Show(
            "保存失败：$message",
            "zHRead",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null

        return $false
    }
}

function Get-ReadingPositionLabel {
    param([string]$Source, $Book, [int]$Index, $UpdatedAt)

    $chapter = ''
    $percent = ([double]$Index / $Book.Content.Length).ToString('P1')
    for ($i = $Book.Chapters.Count - 1; $i -ge 0; $i--) {
        if ($Book.Chapters[$i].Index -le $Index) {
            $chapter = $Book.Chapters[$i].Title
            break
        }
    }
    $label = "$Source · $percent"
    try {
        if ([long]$UpdatedAt -gt 0) {
            $date = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$UpdatedAt).ToLocalTime()
            $label += ' · ' + $date.ToString('yyyy-MM-dd HH:mm')
        }
    }
    catch {}
    if ($chapter) { $label += "`n$chapter" }
    return $label
}

function Select-ReadestReadingPosition {
    param($Book, [string]$Path, $ReadestConfig, [switch]$SkipSamePosition)

    $localPosition = $script:TxtPositions[$Path]
    if ($null -eq $localPosition) { return 1 }
    $localIndex = if ($localPosition.CharIndex -ge 0) {
        [Math]::Min($Book.Content.Length, [int]$localPosition.CharIndex)
    } else { [int]([double]$localPosition.Ratio * $Book.Content.Length) }
    if ($SkipSamePosition -and $localIndex -eq $Book.ReadestIndex) { return 0 }

    $options = @(
        [pscustomobject]@{ Title = (Get-ReadingPositionLabel 'zHRead' $Book $localIndex $localPosition.UpdatedAt) }
        [pscustomobject]@{ Title = (Get-ReadingPositionLabel 'Readest' $Book $Book.ReadestIndex $ReadestConfig.updatedAt) }
    )
    return Show-ReaderListDialog -Title '选择续读进度' -ButtonText '从所选进度继续' `
        -Items $options -SelectedIndex -1 -Height 255
}

function Read-ReadestBookConfig {
    param([string]$Path)

    if ($Path -and [System.IO.File]::Exists($Path)) {
        [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop
    }
}

function Load-DocumentFile {
    param([string]$Path, [string]$ReadestConfigPath)

    try {
        if (-not (Test-ReadablePath $Path)) {
            throw "仅支持 .md、.txt 和 .epub 文件。"
        }

        $fullPath = [System.IO.Path]::GetFullPath($Path.Trim().Trim('"'))
        $isBook = Test-BookPath $fullPath

        if ($isBook -and -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
            throw "文件不存在。"
        }

        $readestConfig = $null
        $readestPositionUnavailable = $false
        if ($isBook) {
            try { $readestConfig = Read-ReadestBookConfig $ReadestConfigPath }
            catch { $readestPositionUnavailable = $true }
        }

        if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
            if ($isBook) {
                $book = Read-BookContent $fullPath -ReadestLocation ([string]$readestConfig.location)
            }
            else {
                $content = [System.IO.File]::ReadAllText(
                    $fullPath, [System.Text.Encoding]::UTF8
                )
            }
        }
        else {
            # 与旧版一致：Markdown 可新建尚不存在的 .md 文件。
            $content = ""
        }

        # 文件读取成功后才切换，失败则不会丢失当前编辑内容。
        if ($script:IsTextMode) {
            Save-ReadingPosition | Out-Null
        }

        $useReadestPosition = $false
        if ($readestConfig.location) {
            $readestPositionUnavailable = $book.ReadestIndex -lt 0
            $useReadestPosition = -not $readestPositionUnavailable
            if ($useReadestPosition) {
                $choice = Select-ReadestReadingPosition $book $fullPath $readestConfig
                if ($choice -lt 0) { return $false }
                $useReadestPosition = $choice -eq 1
            }
        }

        $script:IsLoadingText = $true
        try {
            $script:SavePath = $fullPath
            Update-FileMode
            if ($isBook) {
                $script:EpubChapters = $book.Chapters
                Set-TxtContent $book.Content
                if ($useReadestPosition) {
                    Jump-ToTxtIndex -Index $book.ReadestIndex -DuringLoad
                } else {
                    Set-TxtChunk -AnchorIndex (Get-SavedTxtCharIndex)
                }
            }
            else {
                $editor.Text = $content
                $editor.CaretIndex = $editor.Text.Length
            }
            $script:IsDirty = $false
        }
        finally { $script:IsLoadingText = $false }

        if (-not $script:IsCollapsed) {
            if ($script:IsHoldKeyVisible) {
                $editor.Focus() | Out-Null
                if ($isBook) {
                    Restore-ReadingPosition
                }
                else {
                    $editor.ScrollToEnd()
                }
            }
            elseif (-not $isBook) {
                Collapse-Window -Force
            }
        }

        if ($readestConfig.location) {
            $script:ReadestCheckedLocations[$fullPath] = [string]$readestConfig.location
        }
        Write-Config
        if ($isBook) {
            $message = if ($useReadestPosition) {
                '已从 Readest 进度继续'
            } elseif ($readestPositionUnavailable) {
                '无法定位 Readest 进度'
            } else { '只读' }
            Show-Status ($message + ' · ' + (Get-CurrentFileName))
        }
        else {
            Show-Status ("已打开 · " + (Get-CurrentFileName))
        }
        return $true
    }
    catch {
        [System.Windows.MessageBox]::Show(
            "打开失败：$($_.Exception.Message)",
            "zHRead",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
        return $false
    }
}

function Resolve-ReadestBooksDirectory {
    param([string]$Folder)

    if (-not [System.IO.Directory]::Exists($Folder)) { return }

    $settings = $null
    $settingsPath = Join-Path $Folder 'settings.json'
    if ([System.IO.File]::Exists($settingsPath)) {
        try {
            $settings = [System.IO.File]::ReadAllText($settingsPath) | ConvertFrom-Json -ErrorAction Stop
        }
        catch {
            # 配置正在更新时仍可检查文件夹内的书库。
        }
    }

    $candidates = @(
        $Folder
        if ($settings.customRootDir -match '^[a-z]:[\\/]') {
            Join-Path $settings.customRootDir 'Readest\Books'
        }
        Join-Path $Folder 'Readest\Books'
        Join-Path $Folder 'Books'
        if ($settings.localBooksDir -match '^[a-z]:[\\/]') { $settings.localBooksDir }
    )
    foreach ($candidate in $candidates) {
        if ([System.IO.File]::Exists((Join-Path $candidate 'library.json'))) {
            return $candidate
        }
    }
}

function Get-RunningReadest {
    $session = (Get-Process -Id $PID).SessionId
    Get-Process -Name readest -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session }
}

function Get-ReadestProcessPath {
    param([System.Diagnostics.Process]$Process)

    if ($Process.Path) { return $Process.Path }
    return [ZHNativeMethods]::GetProcessImagePath($Process.Id)
}

function Get-ReadestBooksDirectory {
    foreach ($process in (Get-RunningReadest)) {
        $executable = Get-ReadestProcessPath $process
        if (-not $executable) { continue }

        $folder = [System.IO.Path]::GetDirectoryName($executable)
        $directory = Resolve-ReadestBooksDirectory $folder
        if ($directory) {
            if ($script:ReadestFolder -ne $folder) {
                $script:ReadestFolder = $folder
                Write-Config
            }
            return $directory
        }
    }

    $directory = Resolve-ReadestBooksDirectory $script:ReadestFolder
    if ($directory) { return $directory }

    foreach ($appData in @($env:APPDATA, $env:LOCALAPPDATA)) {
        if (-not $appData) { continue }
        $directory = Resolve-ReadestBooksDirectory (Join-Path $appData 'com.bilingify.readest')
        if ($directory) { return $directory }
    }
}

function Get-ReadestEpubBooks {
    param([string]$BooksDirectory, [string]$Path)

    $parent = if ($Path) { [System.IO.Path]::GetDirectoryName($Path) }

    $libraryFile = Join-Path $BooksDirectory 'library.json'
    $library = [System.IO.File]::ReadAllText($libraryFile) | ConvertFrom-Json -ErrorAction Stop
    $seen = @{}
    foreach ($book in $library) {
        if ($book.format -ine 'epub' -or $book.deletedAt) { continue }

        $bookFolder = if ($book.hash -match '^[0-9a-f]{32}$') {
            Join-Path $BooksDirectory $book.hash
        }
        $file = $null
        $externalPath = [string]$book.filePath
        if ($Path -and $bookFolder -ne $parent -and $externalPath -ne $Path) { continue }
        if ($externalPath -match '^[a-z]:[\\/].+\.epub$' -and [System.IO.File]::Exists($externalPath)) {
            $file = Get-Item -LiteralPath $externalPath -ErrorAction SilentlyContinue
        }

        if (-not $file -and $bookFolder) {
            $sourceTitle = if ($book.sourceTitle) { [string]$book.sourceTitle } else { [string]$book.title }
            $file = Get-ChildItem -LiteralPath $bookFolder -File -Filter '*.epub' -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -ieq '.epub' -and $_.Length -gt 0 } |
                Sort-Object -Property @{ Expression = { $_.BaseName -ieq $sourceTitle }; Descending = $true },
                    @{ Expression = 'LastWriteTimeUtc'; Descending = $true }, Name |
                Select-Object -First 1
        }

        if (-not $file -or $file.Length -le 0 -or $seen.ContainsKey($file.FullName) -or
            ($Path -and $file.FullName -ne $Path)) { continue }
        $seen[$file.FullName] = $true
        [pscustomobject]@{
            Title = if ([string]::IsNullOrWhiteSpace($book.title)) { $file.BaseName } else { $book.title }
            Path  = $file.FullName
            ConfigPath = if ($bookFolder) { Join-Path $bookFolder 'config.json' }
        }
    }
}

function Get-ReadestConfigForBookPath {
    param([string]$Path)

    if ([System.IO.Path]::GetExtension($Path) -ine '.epub') { return }
    try {
        $directory = Get-ReadestBooksDirectory
        if (-not $directory) { return }
        $book = Get-ReadestEpubBooks -BooksDirectory $directory -Path $Path | Select-Object -First 1
        Read-ReadestBookConfig $book.ConfigPath
    }
    catch {
        # An unavailable Readest library must not block ordinary startup.
    }
}

function Update-CurrentReadestPosition {
    param([string]$Path, $ReadestConfig, $Book)

    if ($Path -ne $script:SavePath -or
        $script:OpenDialogActive -or $script:TxtJumpDialogOpen -or
        [System.IO.Path]::GetExtension($Path) -ine '.epub' -or
        -not $script:TxtContent.Length) { return }

    if ($null -eq $ReadestConfig) {
        $ReadestConfig = Get-ReadestConfigForBookPath $Path
    }
    $location = [string]$ReadestConfig.location
    if (-not $location -or $script:ReadestCheckedLocations[$Path] -ceq $location) { return }

    if ($null -eq $Book) {
        try { $Book = Read-EpubBook $Path $location }
        catch { return }
    }
    # The reader's character offsets only apply to the EPUB text it has in memory.
    if ($Book.Content -cne $script:TxtContent) { return }
    $script:ReadestCheckedLocations[$Path] = $location
    if ($Book.ReadestIndex -lt 0) { return }

    $choice = Select-ReadestReadingPosition $Book $Path $ReadestConfig -SkipSamePosition
    if ($choice -eq 1) {
        Jump-ToTxtIndex -Index $Book.ReadestIndex -DuringLoad
        Write-Config
    }
}

function Select-ReadestLibraryFolder {
    if ($script:OpenDialogActive) { return }

    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = '选择 Readest 程序所在文件夹，或包含 library.json 的 Books 文件夹。'
    $dialog.ShowNewFolderButton = $false
    if ([System.IO.Directory]::Exists($script:ReadestFolder)) {
        $dialog.SelectedPath = $script:ReadestFolder
    }

    $script:OpenDialogActive = $true
    Update-ReadingWheelCapture
    try {
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        $folder = $dialog.SelectedPath
    }
    finally {
        $script:OpenDialogActive = $false
        Update-ReadingWheelCapture
        $dialog.Dispose()
    }

    $directory = Resolve-ReadestBooksDirectory $folder
    if (-not $directory) {
        [System.Windows.MessageBox]::Show(
            '这个文件夹里没有找到 Readest 书库。请选包含 library.json 的 Books 文件夹。',
            'Readest 本地书库'
        ) | Out-Null
        return
    }

    $script:ReadestFolder = $folder
    Write-Config
    Open-ReadestLibraryDialog -BooksDirectory $directory
}

function Open-ReadestLibraryDialog {
    param([string]$BooksDirectory)

    if (-not $BooksDirectory) {
        $BooksDirectory = Get-ReadestBooksDirectory
        if (-not $BooksDirectory) {
            Select-ReadestLibraryFolder
            return
        }
    }

    try {
        $books = @(Get-ReadestEpubBooks -BooksDirectory $BooksDirectory | Sort-Object Title)
    }
    catch {
        Show-Status ("Readest 书库：$($_.Exception.Message)")
        return
    }
    if ($books.Count -eq 0) {
        Show-Status 'Readest 书库里还没有下载到本地的 EPUB'
        return
    }

    $options = @{
        Title = 'Readest 本地书库'
        ButtonText = '打开所选书籍'
        Items = $books
        SelectedIndex = [Math]::Max(0, [Array]::IndexOf([string[]]$books.Path, $script:SavePath))
    }
    $selectedIndex = Show-ReaderListDialog @options
    if ($selectedIndex -lt 0) { return }

    if ($script:IsDirty -and -not (Save-Note)) { return }
    $selectedBook = $books[$selectedIndex]
    if ((Load-DocumentFile $selectedBook.Path -ReadestConfigPath $selectedBook.ConfigPath) -and
        $script:IsCollapsed) {
        Expand-Window -NoActivate
    }
}

function Open-DocumentDialog {
    if ($script:IsDirty) {
        if (-not (Save-Note)) { return }
    }

    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = "打开 Markdown、TXT 或 EPUB 文件"
    $dialog.Filter = "支持的文件 (*.md;*.txt;*.epub)|*.md;*.txt;*.epub|电子书 (*.txt;*.epub)|*.txt;*.epub|Markdown (*.md)|*.md"
    $dialog.CheckFileExists = $true
    $dialog.Multiselect = $false

    try {
        $currentDirectory =
            [System.IO.Path]::GetDirectoryName($script:SavePath)
        if (Test-Path -LiteralPath $currentDirectory) {
            $dialog.InitialDirectory = $currentDirectory
        }
    }
    catch {}

    $script:OpenDialogActive = $true
    Update-ReadingWheelCapture
    try {
        if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            Load-DocumentFile $dialog.FileName | Out-Null
            $window.Activate() | Out-Null
            $editor.Focus() | Out-Null
        }
    }
    finally {
        $script:OpenDialogActive = $false
        Update-ReadingWheelCapture
        $dialog.Dispose()
    }
}

function Save-MarkdownAsDialog {
    param([switch]$FromSaveFailure)

    if ($script:IsTextMode) {
        Show-Status "阅读模式下不能另存为"
        return $false
    }

    $dialog = New-Object System.Windows.Forms.SaveFileDialog
    $dialog.Title = if ($FromSaveFailure) {
        "原路径保存失败，请选择新的位置"
    }
    else {
        "Markdown 另存为"
    }

    $dialog.Filter = "Markdown 文件 (*.md)|*.md"
    $dialog.DefaultExt = "md"
    $dialog.AddExtension = $true
    $dialog.OverwritePrompt = $true
    $dialog.FileName = Get-CurrentFileName

    try {
        $currentDirectory =
            [System.IO.Path]::GetDirectoryName($script:SavePath)

        if (
            -not [string]::IsNullOrWhiteSpace(
                $currentDirectory
            ) -and
            (Test-Path -LiteralPath $currentDirectory)
        ) {
            $dialog.InitialDirectory = $currentDirectory
        }
        else {
            $dialog.InitialDirectory = $PSScriptRoot
        }
    }
    catch {
        $dialog.InitialDirectory = $PSScriptRoot
    }

    $saved = $false

    if (
        $dialog.ShowDialog() -eq
        [System.Windows.Forms.DialogResult]::OK
    ) {
        $newPath = $dialog.FileName

        if (Test-MarkdownPath $newPath) {
            $oldPath = $script:SavePath
            $script:SavePath = $newPath

            $saved = Save-Note $true $false

            if (-not $saved) {
                $script:SavePath = $oldPath
            }
        }
        else {
            [System.Windows.MessageBox]::Show(
                "请选择有效的 .md 文件路径。",
                "zHRead",
                [System.Windows.MessageBoxButton]::OK,
                [System.Windows.MessageBoxImage]::Warning
            ) | Out-Null
        }
    }

    $dialog.Dispose()
    return $saved
}

# -------------------- 外观 --------------------
$sampleBitmap = New-Object System.Drawing.Bitmap 1, 1
$sampleGraphic =
    [System.Drawing.Graphics]::FromImage($sampleBitmap)

# 固定字号：拖动窗口只改变阅读面积，不再改变字体大小。
# 若想修改字号，可调整开头 FixedFontSize（默认 18）。

function Update-Foreground {
    try {
        if ($script:Hwnd -eq [IntPtr]::Zero) {
            return
        }

        $rect = New-Object ZHNativeMethods+RECT
        if (
            -not [ZHNativeMethods]::GetWindowRect(
                $script:Hwnd,
                [ref]$rect
            )
        ) {
            return
        }

        $left = $rect.Left
        $top = $rect.Top
        $width = [Math]::Max(1, $rect.Right - $rect.Left)
        $height = [Math]::Max(1, $rect.Bottom - $rect.Top)

        $points = @(
            @($left + 4, $top + 4),
            @($left + $width - 5, $top + 4),
            @($left + 4, $top + $height - 5),
            @($left + $width - 5, $top + $height - 5),
            @(
                $left + [int]($width / 2),
                $top + [int]($height / 2)
            )
        )

        $values = New-Object System.Collections.Generic.List[double]

        foreach ($point in $points) {
            try {
                $sampleGraphic.CopyFromScreen(
                    [int]$point[0],
                    [int]$point[1],
                    0,
                    0,
                    (New-Object System.Drawing.Size(1, 1)),
                    [System.Drawing.CopyPixelOperation]::SourceCopy
                )

                $color = $sampleBitmap.GetPixel(0, 0)
                $brightness =
                    0.299 * $color.R +
                    0.587 * $color.G +
                    0.114 * $color.B
                $values.Add($brightness)
            }
            catch {}
        }

        if ($values.Count -eq 0) {
            return
        }

        $average = ($values | Measure-Object -Average).Average

        if ($average -ge 145) {
            $name = "Black"
            $brush = [System.Windows.Media.Brushes]::Black
        }
        else {
            $name = "White"
            $brush = [System.Windows.Media.Brushes]::White
        }

        if ($name -ne $script:CurrentForeground) {
            $script:CurrentForeground = $name
            $editor.Foreground = $brush
            $editor.CaretBrush = $brush
            $zh.Foreground = $brush
            $status.Foreground = $brush
        }

        if ($script:IsResizing) {
            $rootBorder.BorderBrush = $brush
        }
    }
    catch {}
}

function Change-TextOpacity {
    param([int]$Direction)

    $next = $script:TextOpacity + (0.1 * $Direction)
    $next = [Math]::Max(0.1, [Math]::Min(1.0, $next))
    $next = [Math]::Round($next, 1)

    $script:TextOpacity = $next
    $editor.Opacity = $next
    Write-Config

    $percent = [int][Math]::Round($next * 100)
    Show-Status "文字透明度 $percent%"
}

function Show-ResizeBorder {
    $rootBorder.BorderThickness =
        New-Object System.Windows.Thickness(1.5)
    $rootBorder.BorderBrush = $editor.Foreground
    $statusTimer.Stop()
    $status.Visibility = [System.Windows.Visibility]::Visible
}

function Hide-ResizeBorder {
    $rootBorder.BorderThickness =
        New-Object System.Windows.Thickness(0)
    $rootBorder.BorderBrush =
        [System.Windows.Media.Brushes]::Transparent

    $statusTimer.Stop()
    $statusTimer.Start()
}

# -------------------- 拖拽缩放的统一提交 --------------------
# 拖拽过程中，Window.Width/Height 是刚设置的最新目标值；
# ActualWidth/ActualHeight 可能还没有完成 WPF 布局，不能作为保存值。
function Finish-WindowResize {
    param([switch]$DeferRestore)

    if (-not $script:IsResizing) { return }

    $script:ExpandedWidth = [Math]::Max(
        260, [Math]::Min(1400, [double]$window.Width)
    )
    $script:ExpandedHeight = [Math]::Max(
        70, [Math]::Min(900, [double]$window.Height)
    )

    $script:IsResizing = $false
    $script:IsDragging = $false
    try { $window.ReleaseMouseCapture() } catch {}

    if (-not $DeferRestore) {
        if ($script:IsTextMode) {
            Restore-ReadingPosition
        }
        Write-Config
    }
    Hide-ResizeBorder
    $script:LastInside = [ZHNativeMethods]::GetTickCount64()
}

# -------------------- 展开与折叠 --------------------
# GetAsyncKeyState 读取全局物理按键状态，不要求 zH 获取焦点。
# 以下均为 Windows 虚拟键码：右 Ctrl=0xA3；左 Ctrl=0xA2，彼此独立。
function Test-HoldKey {
    try {
        $virtualKey = switch ($script:ShowHoldKey) {
            "RAlt"   { 0xA5; break }
            "LAlt"   { 0xA4; break }
            "RShift" { 0xA1; break }
            "LShift" { 0xA0; break }
            "RCtrl"  { 0xA3; break }
            "LCtrl"  { 0xA2; break }
            "F8"     { 0x77; break }
            "F9"     { 0x78; break }
            default  { 0xA3 }
        }
        $keyState = [int][ZHNativeMethods]::GetAsyncKeyState([int]$virtualKey)
        return (($keyState -band 0x8000) -ne 0)
    }
    catch {
        return $false
    }
}

function Test-CursorInsideWindow {
    try {
        if ($script:Hwnd -eq [IntPtr]::Zero) {
            return $window.IsMouseOver
        }

        $cursor = New-Object ZHNativeMethods+POINT
        $rect = New-Object ZHNativeMethods+RECT

        if (
            -not [ZHNativeMethods]::GetCursorPos([ref]$cursor)
        ) {
            return $window.IsMouseOver
        }

        if (
            -not [ZHNativeMethods]::GetWindowRect(
                $script:Hwnd,
                [ref]$rect
            )
        ) {
            return $window.IsMouseOver
        }

        return (
            $cursor.X -ge $rect.Left -and
            $cursor.X -lt $rect.Right -and
            $cursor.Y -ge $rect.Top -and
            $cursor.Y -lt $rect.Bottom
        )
    }
    catch {
        return $window.IsMouseOver
    }
}

function Collapse-Window {
    param([switch]$Force)

    if ($script:IsCollapsed) {
        return
    }

    if (($script:IsDragging -or $script:IsResizing) -and -not $Force) {
        return
    }

    # 即便先松右 Ctrl、后松鼠标右键，也要在折叠前提交尺寸。
    if ($script:IsResizing) {
        Finish-WindowResize
    }

    # 没有手动缩放时保留当前显示尺寸；禁止读取布局未完成的 ActualWidth。
    $script:ExpandedWidth = [Math]::Max(
        260, [Math]::Min(1400, [double]$window.Width)
    )
    $script:ExpandedHeight = [Math]::Max(
        70, [Math]::Min(900, [double]$window.Height)
    )

    # 隐藏控件前记录阅读位置，防止下次展开跳回开头。
    if ($script:IsTextMode) {
        Save-ReadingPosition | Out-Null
    }

    $script:IsDragging = $false
    $script:IsResizing = $false
    $script:IsCollapsed = $true
    $script:HoverStart = 0

    try { $window.ReleaseMouseCapture() } catch {}

    Hide-ResizeBorder

    # 先恢复 zH，再保存。即使保存失败也不会留下空白透明窗口。
    $editor.Visibility = [System.Windows.Visibility]::Hidden
    $status.Visibility = [System.Windows.Visibility]::Hidden
    $zh.Visibility = [System.Windows.Visibility]::Visible
    $window.Width = $script:CollapsedWidth
    $window.Height = $script:CollapsedHeight
    $window.UpdateLayout()

    if ($script:IsDirty) {
        Save-Note | Out-Null
    }

    Write-Config
}

function Expand-Window {
    param([switch]$NoActivate)

    if (-not $script:IsCollapsed) {
        return
    }

    $script:IsCollapsed = $false
    $window.Width = $script:ExpandedWidth
    $window.Height = $script:ExpandedHeight

    $zh.Visibility = [System.Windows.Visibility]::Hidden
    $editor.Visibility = [System.Windows.Visibility]::Visible

    $window.UpdateLayout()
    Update-Foreground

    if (-not $NoActivate) {
        $window.Activate() | Out-Null
        $editor.Focus() | Out-Null
    }
    if ($script:IsTextMode) {
        Restore-ReadingPosition
    }
    else {
        $editor.CaretIndex = $editor.Text.Length
        $editor.ScrollToEnd()
    }
}

# 右键菜单打开前更新当前文件名和“展开/折叠”文字。
$contextMenu.Add_Opened({
    Scroll-HeldReading
    Update-ReadingWheelCapture
    $toggleMenuItem.IsEnabled = -not ($script:HoldToRead -and $script:IsTextMode)
    if ($script:IsTextMode) {
        $fileHeader.Header = "只读：" + (Get-CurrentFileName)
    }
    else {
        $fileHeader.Header = "当前文件：" + (Get-CurrentFileName)
    }

    $epubMenuItem.Visibility = if ($script:EpubChapters.Count -gt 0) {
        $currentChapter = Get-CurrentEpubChapterIndex
        $epubPreviousMenuItem.IsEnabled = $currentChapter -gt 0
        $epubNextMenuItem.IsEnabled = $currentChapter + 1 -lt $script:EpubChapters.Count
        [System.Windows.Visibility]::Visible
    } else {
        [System.Windows.Visibility]::Collapsed
    }

    if ($script:IsCollapsed) {
        $toggleMenuItem.Header = "展开"
    }
    else {
        $toggleMenuItem.Header = "折叠    Esc"
    }
})

$contextMenu.Add_Closed({
    Update-ReadingWheelCapture
})

$holdToReadMenuItem.Add_Click({
    $script:HoldToRead = $holdToReadMenuItem.IsChecked
    Update-HoldReadingMode
    Write-Config
})

# Alt + 右键用于缩放，不弹出菜单。
$rootBorder.Add_ContextMenuOpening({
    param($sender, $eventArgs)

    $mods = [System.Windows.Input.Keyboard]::Modifiers

    if (
        $script:IsResizing -or
        (($mods -band [System.Windows.Input.ModifierKeys]::Alt) -ne 0)
    ) {
        $eventArgs.Handled = $true
    }
})

$saveMenuItem.Add_Click({
    Save-Note $true | Out-Null
})

$openMenuItem.Add_Click({
    if ($script:IsCollapsed) {
        Expand-Window
    }

    Open-DocumentDialog
})

$readestMenuItem.Add_Click({
    Open-ReadestLibraryDialog
})

$readestFolderMenuItem.Add_Click({
    Select-ReadestLibraryFolder
})

$jumpMenuItem.Add_Click({
    Show-TxtJumpDialog
})

$epubContentsMenuItem.Add_Click({
    Show-EpubChapterDialog
})

$epubPreviousMenuItem.Add_Click({
    Jump-ToEpubChapter -ChapterIndex ((Get-CurrentEpubChapterIndex) - 1)
})

$epubNextMenuItem.Add_Click({
    Jump-ToEpubChapter -ChapterIndex ((Get-CurrentEpubChapterIndex) + 1)
})

$saveAsMenuItem.Add_Click({
    if ($script:IsCollapsed) {
        Expand-Window
    }

    Save-MarkdownAsDialog | Out-Null
})

$toggleMenuItem.Add_Click({
    if ($script:IsCollapsed) {
        Expand-Window
    }
    else {
        Collapse-Window -Force
    }
})

$exitMenuItem.Add_Click({
    if ($script:IsTextMode) {
        Save-ReadingPosition | Out-Null
        Write-Config
        $window.Close()
        return
    }

    if ($script:IsDirty) {
        if (-not (Save-Note)) {
            return
        }
    }
    else {
        Write-Config
    }

    $window.Close()
})

# -------------------- 初始文件 --------------------
# 旧绝对路径失效时，回退到当前脚本目录。
# 不为已删除或移动的只读书籍创建空文件。
if ((Test-BookPath $script:SavePath) -and
    -not (Test-Path -LiteralPath $script:SavePath -PathType Leaf)) {
    $script:SavePath = $script:DefaultSavePath
}

if (
    -not (Test-Path -LiteralPath $script:SavePath) -and
    $script:SavePath -ne $script:DefaultSavePath
) {
    try {
        $scriptDir = [System.IO.Path]::GetFullPath($PSScriptRoot)
        $saveFull = [System.IO.Path]::GetFullPath(
            $script:SavePath
        )

        $scriptPrefix = $scriptDir.TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        ) + [System.IO.Path]::DirectorySeparatorChar

        $insideScriptDir = $saveFull.StartsWith(
            $scriptPrefix,
            [System.StringComparison]::OrdinalIgnoreCase
        )

        if (-not $insideScriptDir) {
            $script:SavePath = $script:DefaultSavePath
        }
    }
    catch {
        $script:SavePath = $script:DefaultSavePath
    }
}

# 启动时从最近打开的文件恢复阅读模式。
$startupPath = $script:SavePath
$startupReadestConfig = Get-ReadestConfigForBookPath $startupPath
$startupReadestBook = $null
Update-FileMode
$script:IsLoadingText = $true
try {
    if (Test-Path -LiteralPath $script:SavePath -PathType Leaf) {
        try {
            if ($script:IsTextMode) {
                $book = Read-BookContent $script:SavePath -ReadestLocation ([string]$startupReadestConfig.location)
                if ($startupReadestConfig.location -and $book.ReadestIndex -ge 0) {
                    $startupReadestBook = $book
                }
                $script:EpubChapters = $book.Chapters
                Set-TxtContent $book.Content
                Set-TxtChunk -AnchorIndex (Get-SavedTxtCharIndex)
            }
            else {
                $editor.Text = [System.IO.File]::ReadAllText(
                    $script:SavePath, [System.Text.Encoding]::UTF8
                )
            }
        }
        catch {
            Set-TxtContent ""
            $script:EpubChapters = @()
            $editor.Text = if ([System.IO.Path]::GetExtension($script:SavePath) -ieq '.epub') {
                "无法打开 EPUB：$($_.Exception.Message)"
            } else { "" }
        }
    }
    else {
        $editor.Text = ""
    }
}
finally { $script:IsLoadingText = $false }

if (-not $script:IsTextMode) {
    $editor.CaretIndex = $editor.Text.Length
}
$script:IsDirty = $false

$editor.Add_TextChanged({
    if (-not $script:IsTextMode -and -not $script:IsLoadingText) {
        $script:IsDirty = $true
    }
})

# -------------------- 窗口事件 --------------------
$readingWheelWindowHook = [System.Windows.Interop.HwndSourceHook]{
    param($handle, $message, $wParam, $lParam, [ref]$handled)

    if ($message -eq [ZHNativeMethods]::ReadingWheelNotification) {
        $handled.Value = $true
        [ZHNativeMethods]::AcknowledgeReadingWheelNotification()
        if ($script:IsHoldKeyVisible -and -not $script:IsCollapsed) {
            Scroll-HeldReading
        }
    }

    return [IntPtr]::Zero
}

$window.Add_SourceInitialized({
    $helper =
        New-Object System.Windows.Interop.WindowInteropHelper($window)
    $script:Hwnd = $helper.Handle

    try {
        $source =
            [System.Windows.PresentationSource]::FromVisual($window)
        if ($null -ne $source) {
            $source.AddHook($readingWheelWindowHook)
            [ZHNativeMethods]::ReadingWheelWindow = $script:Hwnd
        }
        if (
            $null -ne $source -and
            $null -ne $source.CompositionTarget
        ) {
            $matrix =
                $source.CompositionTarget.TransformToDevice
            $script:DpiScaleX = [Math]::Max(0.1, $matrix.M11)
            $script:DpiScaleY = [Math]::Max(0.1, $matrix.M22)
        }
    }
    catch {}

    # 不在 Alt+Tab 中显示。
    $GWL_EXSTYLE = -20
    $WS_EX_TOOLWINDOW = 0x00000080

    $style =
        [ZHNativeMethods]::GetWindowLongPtr(
            $script:Hwnd,
            $GWL_EXSTYLE
        ).ToInt64()

    [ZHNativeMethods]::SetWindowLongPtr(
        $script:Hwnd,
        $GWL_EXSTYLE,
        [IntPtr]($style -bor $WS_EX_TOOLWINDOW)
    ) | Out-Null
})

$window.Add_Loaded({
    $script:IsCollapsed = $true
    $editor.Visibility = [System.Windows.Visibility]::Hidden
    $status.Visibility = [System.Windows.Visibility]::Hidden
    $zh.Visibility = [System.Windows.Visibility]::Visible
    $window.Width = $script:CollapsedWidth
    $window.Height = $script:CollapsedHeight
    $window.UpdateLayout()
    Restore-WindowPosition
    Update-Foreground

    # 初次启动时也必须遵守「不按设定键 就完全不可见」。
    if (Test-HoldKey) {
        $script:IsHoldKeyVisible = $true
    }
    else {
        $script:IsHoldKeyVisible = $false
        $window.Hide()
    }

    if ($null -ne $startupReadestBook) {
        $window.Dispatcher.InvokeAsync([Action]{
            $book = $script:startupReadestBook
            $script:startupReadestBook = $null
            if ($null -eq $book) { return }
            Update-CurrentReadestPosition -Path $startupPath -ReadestConfig $startupReadestConfig -Book $book
        }, [System.Windows.Threading.DispatcherPriority]::Normal) | Out-Null
    }
})

# 窗口仅通过 Alt + 右键的自定义逻辑缩放，尺寸在那里保存。
# 不监听 SizeChanged：WPF 折叠/展开中的延迟布局事件可能带入旧尺寸。

# 普通点击 zH：立即展开。
# Alt + 左键：移动窗口。
$window.Add_PreviewMouseLeftButtonDown({
    param($sender, $eventArgs)

    $mods = [System.Windows.Input.Keyboard]::Modifiers

    if (
        $script:IsCollapsed -and
        (($mods -band [System.Windows.Input.ModifierKeys]::Alt) -eq 0)
    ) {
        $eventArgs.Handled = $true
        $script:LastInside = [ZHNativeMethods]::GetTickCount64()
        Expand-Window
        return
    }

    if (
        ($mods -band [System.Windows.Input.ModifierKeys]::Alt) -ne 0
    ) {
        $eventArgs.Handled = $true
        $script:IsDragging = $true

        try {
            $window.DragMove()
        }
        finally {
            $script:IsDragging = $false
            $script:LastInside = [ZHNativeMethods]::GetTickCount64()
            Write-Config
        }
    }
})

# Alt + 右键拖动：修改宽高，并显示边框与尺寸。
$window.Add_PreviewMouseRightButtonDown({
    param($sender, $eventArgs)

    $mods = [System.Windows.Input.Keyboard]::Modifiers

    if (
        -not $script:IsCollapsed -and
        (($mods -band [System.Windows.Input.ModifierKeys]::Alt) -ne 0)
    ) {
        if ($contextMenu.IsOpen) {
            $contextMenu.IsOpen = $false
        }

        $cursor = [System.Windows.Forms.Cursor]::Position

        if ($script:IsTextMode) {
            Save-ReadingPosition | Out-Null
            # 拖动窗口边框会重排文字，期间暂停更新阅读位置。
            $script:TextPositionReady = $false
        }

        $script:IsResizing = $true
        $script:IsDragging = $true
        $script:ResizeStartX = $cursor.X
        $script:ResizeStartY = $cursor.Y
        $script:ResizeStartWidth = $window.Width
        $script:ResizeStartHeight = $window.Height

        Show-ResizeBorder
        Show-Status (
            "$([int]$window.ActualWidth) × " +
            "$([int]$window.ActualHeight)"
        ) $true

        try { $window.CaptureMouse() | Out-Null } catch {}
        $eventArgs.Handled = $true
    }
})

$window.Add_PreviewMouseMove({
    param($sender, $eventArgs)

    if (-not $script:IsResizing) {
        return
    }

    if (
        [System.Windows.Input.Mouse]::RightButton -ne
        [System.Windows.Input.MouseButtonState]::Pressed
    ) {
        # 有些系统会先触发 MouseMove，再触发 RightButtonUp；
        # 这条路径以前只清理状态却没有写配置，导致缩放后尺寸丢失。
        Finish-WindowResize
        return
    }

    $cursor = [System.Windows.Forms.Cursor]::Position
    $dx =
        ($cursor.X - $script:ResizeStartX) /
        $script:DpiScaleX
    $dy =
        ($cursor.Y - $script:ResizeStartY) /
        $script:DpiScaleY

    $newWidth = [Math]::Max(
        260,
        [Math]::Min(
            1400,
            $script:ResizeStartWidth + $dx
        )
    )

    $newHeight = [Math]::Max(
        70,
        [Math]::Min(
            900,
            $script:ResizeStartHeight + $dy
        )
    )

    $window.Width = $newWidth
    $window.Height = $newHeight
    # 在拖动每一帧同步保存目标尺寸到内存，不依赖 WPF 的布局事件。
    $script:ExpandedWidth = $newWidth
    $script:ExpandedHeight = $newHeight

    Show-Status (
        "$([int]$newWidth) × $([int]$newHeight)"
    ) $true

    $eventArgs.Handled = $true
})

$window.Add_PreviewMouseRightButtonUp({
    param($sender, $eventArgs)

    if ($script:IsResizing) {
        Finish-WindowResize
        $eventArgs.Handled = $true
    }
})

# Alt + 滚轮：只调整文字透明度。
# 已移除 Ctrl/Shift + Alt + 滚轮调宽高，避免底下浏览器缩放。
$window.Add_PreviewMouseWheel({
    param($sender, $eventArgs)

    if ($script:IsCollapsed) {
        return
    }

    $mods = [System.Windows.Input.Keyboard]::Modifiers

    if ($script:IsTextMode -and
        ($mods -band [System.Windows.Input.ModifierKeys]::Alt) -eq 0) {
        # WPF 的滚轮事件是真实输入；只有收到输入才允许分块切换。
        # 单纯改变 TextBox 的 Text/ScrollToLine 不应再次触发分块。
        $script:TxtPositionPinned = $false
        $script:TxtWheelPending = $true
        return
    }

    if (
        ($mods -band [System.Windows.Input.ModifierKeys]::Alt) -ne 0
    ) {
        # 尽早标记为已处理，防止事件继续传给下层控件。
        $eventArgs.Handled = $true
        $window.Activate() | Out-Null

        if ($eventArgs.Delta -gt 0) {
            Change-TextOpacity 1
        }
        else {
            Change-TextOpacity -1
        }

        $script:LastInside = [ZHNativeMethods]::GetTickCount64()
    }
})

# 快捷键。
$window.Add_PreviewKeyDown({
    param($sender, $eventArgs)

    $mods = [System.Windows.Input.Keyboard]::Modifiers
    $hasCtrl =
        (($mods -band [System.Windows.Input.ModifierKeys]::Control) -ne 0)
    $hasShift =
        (($mods -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0)

    if ($script:IsTextMode -and $hasCtrl -and
        $eventArgs.Key -eq [System.Windows.Input.Key]::G) {
        Show-TxtJumpDialog
        $eventArgs.Handled = $true
        return
    }

    if ($script:IsTextMode -and $hasCtrl -and
        $eventArgs.Key -eq [System.Windows.Input.Key]::Home) {
        Jump-ToTxtIndex -Index $script:TxtReadableStart
        $eventArgs.Handled = $true
        return
    }
    if ($script:IsTextMode -and $hasCtrl -and
        $eventArgs.Key -eq [System.Windows.Input.Key]::End) {
        Jump-ToTxtIndex -Index $script:TxtContent.Length
        $eventArgs.Handled = $true
        return
    }

    # PgUp/PgDn 与方向键同样是有效的阅读滚动输入。
    if ($script:IsTextMode -and $eventArgs.Key -in @(
        [System.Windows.Input.Key]::PageUp,
        [System.Windows.Input.Key]::PageDown,
        [System.Windows.Input.Key]::Up,
        [System.Windows.Input.Key]::Down
    )) {
        $script:TxtPositionPinned = $false
        $script:TxtWheelPending = $true
    }

    if (
        $eventArgs.Key -eq [System.Windows.Input.Key]::S -and
        $hasCtrl -and
        $hasShift
    ) {
        if ($script:IsTextMode) {
            Show-Status "阅读模式下不能另存为"
        }
        else {
            Save-MarkdownAsDialog | Out-Null
        }
        $eventArgs.Handled = $true
        return
    }

    if (
        $eventArgs.Key -eq [System.Windows.Input.Key]::S -and
        $hasCtrl
    ) {
        if ($script:IsTextMode) {
            Show-Status "阅读模式下不能保存"
        }
        else {
            Save-Note $true | Out-Null
        }
        $eventArgs.Handled = $true
        return
    }

    if (
        $eventArgs.Key -eq [System.Windows.Input.Key]::O -and
        $hasCtrl
    ) {
        Open-DocumentDialog
        $eventArgs.Handled = $true
        return
    }

    if ($eventArgs.Key -eq [System.Windows.Input.Key]::Escape) {
        if (-not ($script:HoldToRead -and $script:IsTextMode)) {
            Collapse-Window -Force
        }
        $eventArgs.Handled = $true
        return
    }

    if (
        $eventArgs.Key -eq [System.Windows.Input.Key]::Q -and
        $hasCtrl -and
        $hasShift
    ) {
        if ($script:IsTextMode) {
            Save-ReadingPosition | Out-Null
            Write-Config
            $window.Close()
        }
        else {
            if (-not $script:IsDirty -or (Save-Note)) {
                $window.Close()
            }
        }
        $eventArgs.Handled = $true
    }
})

$window.Add_MouseLeave({
    if (
        -not $script:IsCollapsed -and
        -not $script:IsDragging -and
        -not $script:IsResizing
    ) {
        $script:LastInside =
            [ZHNativeMethods]::GetTickCount64() -
            $script:CollapseDelayMs -
            1
    }
})

$window.Add_Closing({
    if ($script:HoldToRead -and $script:IsTextMode) {
        Scroll-HeldReading -FlushLayout
    }
    [ZHNativeMethods]::StopReadingWheel()
    [ZHNativeMethods]::ReadingWheelWindow = [IntPtr]::Zero
    if ($script:IsResizing) {
        Finish-WindowResize
    }
    if ($script:IsTextMode) {
        Save-ReadingPosition | Out-Null
    }
    if ($script:IsDirty) {
        Save-Note | Out-Null
    }

    Write-Config

    try { $sampleGraphic.Dispose() } catch {}
    try { $sampleBitmap.Dispose() } catch {}

    if (
        $script:OwnsInstanceMutex -and
        $null -ne $script:InstanceMutex
    ) {
        try { $script:InstanceMutex.ReleaseMutex() } catch {}
        try { $script:InstanceMutex.Dispose() } catch {}
    }
})

# -------------------- 定时器 --------------------
# 阅读时保持正文宽高；隐藏后等输入空闲再保存位置和尺寸。
$releaseSaveTimer = New-Object System.Windows.Threading.DispatcherTimer(
    [System.Windows.Threading.DispatcherPriority]::ApplicationIdle)
$releaseSaveTimer.Interval = [TimeSpan]::FromMilliseconds(350)
$releaseSaveTimer.Add_Tick({
    $releaseSaveTimer.Stop()
    Save-ReadingPosition | Out-Null
    Write-Config
})

# 全局按键显隐优先于所有鼠标悬停逻辑。
# 40ms 检测：松开设定键 后隐藏整个窗口（含折叠的 zH 字样）。
$hoverTimer =
    New-Object System.Windows.Threading.DispatcherTimer
$hoverTimer.Interval = [TimeSpan]::FromMilliseconds(40)
$hoverTimer.Add_Tick({
    try {
        $holdReading = $script:HoldToRead -and $script:IsTextMode
        if (-not (Test-HoldKey)) {
            if (-not $script:IsHoldKeyVisible) { return }

            if ($holdReading) {
                Scroll-HeldReading
                [ZHNativeMethods]::ClearReadingWheel()
                $script:TxtWheelPending = $false
            }

            $window.Hide()
            $script:IsHoldKeyVisible = $false
            $script:HoverStart = 0
            if ($contextMenu.IsOpen) {
                $contextMenu.IsOpen = $false
            }

            if ($holdReading) {
                if ($script:IsResizing) {
                    Finish-WindowResize -DeferRestore
                }
                $script:IsDragging = $false
                $releaseSaveTimer.Stop()
                $releaseSaveTimer.Start()
            }
            elseif (-not $script:IsCollapsed) {
                Collapse-Window -Force
            }
            return
        }

        if ($holdReading -and
            ($script:OpenDialogActive -or $script:TxtJumpDialogOpen)) {
            return
        }

        $justShown = -not $script:IsHoldKeyVisible
        if ($justShown) {
            # ShowActivated=false，后台按设定键 不会主动夺取键盘焦点。
            $window.Show()
            $script:IsHoldKeyVisible = $true
            $script:HoverStart = 0
            $script:LastInside = [ZHNativeMethods]::GetTickCount64()
            if ([System.IO.Path]::GetExtension($script:SavePath) -ieq '.epub') {
                $window.Dispatcher.BeginInvoke(
                    [System.Windows.Threading.DispatcherPriority]::Background,
                    [Action[string]]{ param($path) Update-CurrentReadestPosition -Path $path },
                    $script:SavePath
                ) | Out-Null
            }
        }

        # 即使鼠标不再移动，也能识别右键已经松开并立即保存尺寸。
        if ($script:IsResizing -and
            [System.Windows.Input.Mouse]::RightButton -ne
                [System.Windows.Input.MouseButtonState]::Pressed) {
            Finish-WindowResize
        }

        # 只有按住设定键时，才继续原有的鼠标悬停展开／离开折叠逻辑。
        if ($script:IsDragging -or $script:IsResizing) {
            return
        }

        if ($holdReading) {
            $needsExpansion = $script:IsCollapsed
            if ($needsExpansion) {
                Expand-Window -NoActivate
                if (-not $script:ReadingWheelReady) {
                    Show-Status "全局滚轮不可用，可把鼠标移到正文上滚动"
                }
            }
            # 第一笔滚轮消息可能早于 Show。
            if ($justShown -or $needsExpansion) {
                Scroll-HeldReading
            }
            return
        }

        $now = [ZHNativeMethods]::GetTickCount64()
        $inside = Test-CursorInsideWindow

        if ($script:IsCollapsed) {
            if ($inside) {
                if ($script:HoverStart -eq 0) {
                    $script:HoverStart = $now
                }
                elseif (
                    ($now - $script:HoverStart) -ge
                    $script:ExpandDelayMs
                ) {
                    $script:HoverStart = 0
                    $script:LastInside = $now
                    Expand-Window
                }
            }
            else {
                $script:HoverStart = 0
            }
        }
        else {
            if ($inside) {
                $script:LastInside = $now
            }
            elseif (
                ($now - $script:LastInside) -ge
                $script:CollapseDelayMs
            ) {
                Collapse-Window -Force
            }
        }
    }
    catch {
        # 即使展开/布局逻辑报错，设定键松开时也不能继续显示。
        if (-not (Test-HoldKey)) {
            try {
                $window.Hide()
                $script:IsHoldKeyVisible = $false
            } catch {}
        }
        elseif (-not $holdReading -and $script:IsHoldKeyVisible -and
                -not $script:IsCollapsed -and
                -not $window.IsMouseOver) {
            Collapse-Window -Force
        }
    }
})
$hoverTimer.Start()

$colorTimer =
    New-Object System.Windows.Threading.DispatcherTimer
$colorTimer.Interval = [TimeSpan]::FromMilliseconds(700)
$colorTimer.Add_Tick({
    if ($script:IsHoldKeyVisible -and
        -not $script:IsDragging -and -not $script:IsResizing) {
        Update-Foreground
    }
})
$colorTimer.Start()

# 只在滚轮驱动的正常阅读过程中换块；换块后最少间隔 500ms。
# 原来无条件每 220ms 检测，会把 WPF 重排引发的滚动误认为继续阅读，
# 造成换块 -> 滚动 -> 换块的循环。
$chunkTimer = New-Object System.Windows.Threading.DispatcherTimer
$chunkTimer.Interval = [TimeSpan]::FromMilliseconds(160)
$chunkTimer.Add_Tick({
    if ($script:IsHoldKeyVisible -and $script:IsTextMode -and -not $script:IsCollapsed) {
        if (-not $script:TextPositionReady -and
            -not $script:IsResizing) {
            Restore-ReadingPosition
        }
        if ($script:TxtWheelPending -and
            $script:TextPositionReady -and -not $script:IsResizing -and
            ([ZHNativeMethods]::GetTickCount64() - $script:TxtLastRebaseAt) -ge 500) {
            # 消耗本次真实滚轮输入；后续只能被下一次滚轮重新触发。
            $script:TxtWheelPending = $false
            Check-TxtChunkBoundary
        }
    }
})
$chunkTimer.Start()

# 阅读中每约 1.5 秒记录一次，实际变化时才写入配置。
$readingTimer = New-Object System.Windows.Threading.DispatcherTimer
$readingTimer.Interval = [TimeSpan]::FromMilliseconds(1500)
$readingTimer.Add_Tick({
    if ($script:IsHoldKeyVisible -and $script:IsTextMode -and -not $script:IsCollapsed -and
        -not $script:IsResizing -and $script:TextPositionReady) {
        $entry = $script:TxtPositions[$script:SavePath]
        $index = [int](Get-VisibleTxtCharIndex)
        if ($null -eq $entry -or $index -ne [int]$entry.CharIndex) {
            # 只有确实记录了稳定的阅读位置，才写入配置。
            if (Save-ReadingPosition) { Write-Config }
        }
    }
})
$readingTimer.Start()

# -------------------- 运行 --------------------
$app = New-Object System.Windows.Application
$app.ShutdownMode =
    [System.Windows.ShutdownMode]::OnMainWindowClose
$app.Run($window) | Out-Null
