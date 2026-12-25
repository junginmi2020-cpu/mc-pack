<#
  모드 서버 실행기 (친구들 PC용)
  - 모든 파일은 %LOCALAPPDATA%\mc-modpacks (게임 파일은 화면에서 고른 설치 위치) 안에만 둡니다. 공식 런처의 .minecraft 폴더는 건드리지 않습니다.
      prism\                        : Prism Launcher 공식 휴대용판 (여러 팩이 같이 씀, 로그인도 한 번만). 설치 위치를 바꾸면 그곳의 mc-modpacks-game
      settings.json, last-pack.json : 화면 설정, 마지막으로 설치한 팩 정보
      logs\                         : 실행 기록 (최근 10개)
      prism\instances\<팩 id>\      : 팩마다 따로 있는 게임 폴더 (모드·설정·월드)
      packs\<팩 id>\                : 팩 파일, 서버 주소, 실행기 사본, 상태 기록
  - 처음 실행: 런처를 받고, .mrpack 으로 마인크래프트·Fabric·모드·설정을 맞춘 뒤 바탕화면 바로가기를 만들고 서버에 들어갑니다.
              마이크로소프트 계정 로그인은 처음 한 번만 직접 합니다.
  - 켜면 실행기 화면이 뜹니다: 팩 정보, 공지, 서버 상태(접속 인원), 설치 위치, 설정, '플레이' 버튼.
              '플레이'를 누르면 런처·마인크래프트·자바·모드를 알아서 준비하고 서버에 들어갑니다.
              설정(메모리·바로가기·자동 접속)과 설치 위치는 화면에서 바꿉니다. Shift 를 누른 채로 켜면 설정이 바로 열립니다.
  - -NoGui 를 주면 예전처럼 검은 창으로 진행합니다 (처음 한 번 작은 설정 창이 뜸).
  - 다음부터:  바탕화면 바로가기를 누르면 모드가 맞는지 빠르게 확인하고 바로 들어갑니다.
  - 팩을 받는 곳
      인터넷 (play.bat 하나만 받은 경우): 별하님 GitHub 저장소의 pack.json 을 읽고, 새 팩·새 실행기가 있으면 켤 때마다 자동으로 받습니다.
      같은 폴더 (폴더째 받은 경우):        play.bat 옆의 .mrpack 으로 설치합니다. 인터넷에서 못 받을 때도 이 방법으로 켭니다.
  - Windows 기본 PowerShell 5.1에서 돌아가도록 만들었습니다.
#>
[CmdletBinding()]
param(
    [switch]$NoLaunch,        # 설치·갱신만 하고 게임은 켜지 않음
    [switch]$Repair,          # 모든 파일을 해시로 다시 검사하고 설정 파일도 다시 넣음
    [string]$PrismVersion = "12.0.0",
    [int]$Parallel = 6,       # 동시에 받을 파일 수
    [string]$Source = "",     # 팩을 올린 GitHub 저장소 주소 (play.bat 이 넘겨 줌)
    [switch]$NoSelfUpdate,    # 실행기 새 버전으로 다시 시작할 때 한 번 더 바꾸지 않게 함
    [switch]$Setup,           # 처음 설정 창을 다시 띄움 (메모리·바로가기·자동 접속 바꾸기)
    [switch]$NoSetup,         # 설정 창 없이 추천값으로 진행 (시험용)
    [switch]$NoGui,           # 창 화면 없이 예전처럼 검은 창으로 진행
    [switch]$Gui,             # (내부용) 이미 숨긴 창에서 켜짐 -> 바로 창 화면
    [switch]$Worker           # (내부용) 창 화면이 띄우는 설치 작업
)

$ErrorActionPreference = "Stop"
if ($Parallel -lt 1) { $Parallel = 1 } elseif ($Parallel -gt 16) { $Parallel = 16 }
$ProgressPreference = "SilentlyContinue"
# Shift 를 누른 채로 바로가기를 켜면 설정 창을 다시 띄움
try {
    Add-Type -AssemblyName System.Windows.Forms
    if (([System.Windows.Forms.Control]::ModifierKeys -band [System.Windows.Forms.Keys]::Shift) -ne 0) { $Setup = $true }
} catch { }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }
[Net.ServicePointManager]::DefaultConnectionLimit = [math]::Max(8, $Parallel + 2)

$UserAgent = "mc-modpack-player/1.3 (private server pack script)"
# 크래시 보고서를 받는 곳 (운영진만 봄). 팩 정보(pack.json)의 crashUrl 로 바꿀 수 있음
$CrashUrl  = "https://mc-crash-report.junginmi2016.workers.dev/report"
$CrashKey  = "byulha-pack-crash-v1"   # 공개 값: 아무나 막 보내는 것만 걸러 냄
$Root      = Join-Path $env:LOCALAPPDATA "mc-modpacks"
$PrismHome = Join-Path $Root "prism"
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
# .mrpack 규격이 허용하는 내려받기 주소만 받음
$AllowedHosts = @("cdn.modrinth.com", "github.com", "raw.githubusercontent.com", "gitlab.com")
$script:Mutex = $null
$SelfPath  = $PSCommandPath
if (-not $SelfPath) { $SelfPath = $MyInvocation.MyCommand.Path }
$SelfPath  = [IO.Path]::GetFullPath($SelfPath)
$ScriptDir = Split-Path -Parent $SelfPath

function Write-Step([string]$msg) { Write-Host ("[실행기] " + $msg); Write-Gui $msg }

# ---------------------------------------------------------------- 0. 공통 설정 (창 화면과 설치 작업이 같이 씀)
$SettingsPath = Join-Path $Root "settings.json"
$LogDir       = Join-Path $Root "logs"
$IconPath     = Join-Path $Root "launcher.ico"   # 팩 정보의 icon 으로 받는 실행기 아이콘 (바로가기·창)

function Test-AsciiPath([string]$p) { return ($p -match '^[\x20-\x7E]+$') }

# 바탕화면 폴더 찾기: 바탕화면 위치를 옮겼거나(OneDrive·다른 드라이브) 비어 있으면 다른 방법으로 찾고, 못 찾으면 $null
function Get-DesktopDir {
    $cands = @()
    try { $cands += [Environment]::GetFolderPath("Desktop") } catch { }
    try { $cands += [Environment]::ExpandEnvironmentVariables([string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name Desktop -ErrorAction Stop).Desktop) } catch { }
    if ($env:USERPROFILE) { $cands += (Join-Path $env:USERPROFILE "Desktop") }
    foreach ($c in $cands) {
        if (-not $c -or -not $c.Trim()) { continue }
        try {
            $full = [IO.Path]::GetFullPath($c.Trim())
            if ([IO.Directory]::Exists($full)) { return $full }
        } catch { }
    }
    return $null
}

# 게임 파일(런처·마인크래프트·자바·모드)을 둘 기본 위치. 한글이 들어간 경로는 자바가 못 여는 경우가 있어 피함
function Get-DefaultGameDir {
    $d = Join-Path $Root "prism"
    if (Test-AsciiPath $d) { return $d }
    return (Join-Path ($env:SystemDrive + "\") "mc-modpacks-game")
}

function Get-MemInfo {
    $totalGB = 8
    try { $totalGB = [math]::Floor((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB) } catch { }
    $rec = 4096
    if ($totalGB -ge 16) { $rec = 6144 } elseif ($totalGB -ge 12) { $rec = 5120 }
    # 윈도우와 다른 프로그램 몫으로 최소 3GB 는 남김
    $max = [math]::Max(2048, [math]::Min(16384, ($totalGB - 3) * 1024))
    if ($rec -gt $max) { $rec = $max }
    return [pscustomobject]@{ TotalGB = $totalGB; RecMb = $rec; MaxMb = $max }
}

function Read-Settings($mem) {
    $s = [ordered]@{ memoryMb = $mem.RecMb; shortcut = $true; autoJoin = $true; closeOnLaunch = $true; gameDir = "" }
    $found = $false
    if (Test-Path -LiteralPath $SettingsPath) {
        try {
            $j = [IO.File]::ReadAllText($SettingsPath) | ConvertFrom-Json
            if ($j.memoryMb) { $s.memoryMb = [int]$j.memoryMb }
            foreach ($k in @("shortcut", "autoJoin", "closeOnLaunch")) {
                if ($j.PSObject.Properties.Name -contains $k -and $null -ne $j.$k) { $s[$k] = [bool]$j.$k }
            }
            if ($j.gameDir) { $s.gameDir = [string]$j.gameDir }
            $found = $true
        } catch { Write-Warning "설정 파일을 읽지 못해 추천값을 씁니다." }
    }
    if ($s.memoryMb -lt 2048) { $s.memoryMb = 2048 }
    if ($s.memoryMb -gt $mem.MaxMb) { $s.memoryMb = $mem.MaxMb }
    $gd = $s.gameDir
    if (-not $gd -or -not [IO.Path]::IsPathRooted($gd) -or $gd -match '(^|[\\/])\.\.([\\/]|$)') { $s.gameDir = "" }
    return [pscustomobject]@{ Values = $s; Found = $found }
}

function Save-Settings($values) {
    New-Item -ItemType Directory -Force -Path $Root | Out-Null
    [IO.File]::WriteAllText($SettingsPath, ([pscustomobject]$values | ConvertTo-Json), $Utf8NoBom)
}

function Get-GameDir($values) {
    if ($values.gameDir) { return [IO.Path]::GetFullPath($values.gameDir) }
    return Get-DefaultGameDir
}

# 창 화면에 진행 상황을 넘기는 기록 파일 (창 화면이 띄운 설치 작업일 때만)
$script:GuiLog = $null
if ($Worker -and $env:MC_GUI_LOG) {
    try {
        $lp = [IO.Path]::GetFullPath($env:MC_GUI_LOG)
        if ($lp.StartsWith([IO.Path]::GetFullPath($LogDir).TrimEnd('\') + "\", [StringComparison]::OrdinalIgnoreCase)) { $script:GuiLog = $lp }
    } catch { }
}
function Write-Gui([string]$line) {
    if (-not $script:GuiLog) { return }
    try { [IO.File]::AppendAllText($script:GuiLog, ($line -replace '[\r\n]+', ' ') + "`n", $Utf8NoBom) } catch { }
}
if ($script:GuiLog) {
    function Write-Warning([string]$Message) {
        Write-Gui ("WARN " + $Message)
        Microsoft.PowerShell.Utility\Write-Warning $Message
    }
}

# 바로가기(창 최소화)로 켰을 때도 오류가 보이도록 알림 창을 띄움
trap {
    $msg = "실행기 오류: " + $_.Exception.Message
    Write-Host $msg -ForegroundColor Red
    $where = ""; try { if ($_.InvocationInfo.ScriptLineNumber) { $where = " (실행기 $($_.InvocationInfo.ScriptLineNumber)줄)" } } catch { }
    if ($script:GuiLog) { Write-Gui ("@@ERROR " + $_.Exception.Message + $where) }
    else {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [void][System.Windows.Forms.MessageBox]::Show($msg, "모드 서버 실행기")
        } catch { }
    }
    if ($script:Mutex) { try { $script:Mutex.ReleaseMutex() } catch { } }
    exit 1
}

function Get-Sha([string]$path, [string]$alg) {
    return (Get-FileHash -LiteralPath $path -Algorithm $alg).Hash.ToLowerInvariant()
}

function Test-SafeRelPath([string]$rel) {
    if ([string]::IsNullOrWhiteSpace($rel)) { return $false }
    if ($rel -match '(^|[\\/])\.\.([\\/]|$)') { return $false }
    if ($rel -match '^[\\/]' -or $rel -match ':') { return $false }
    return $true
}

function Test-AllowedUrl([string]$url) {
    try { $u = [Uri]$url } catch { return $false }
    return ($u.Scheme -eq "https" -and $AllowedHosts -contains $u.Host.ToLowerInvariant())
}

function Read-ZipText($zip, [string]$name) {
    $entry = $zip.GetEntry($name)
    if (-not $entry) { return $null }
    $sr = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8)
    try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
}

function New-Client {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", $UserAgent)
    return $wc
}

# 주석(#)과 빈 줄을 뺀 첫 줄
function Read-FirstLine([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return "" }
    $line = @([IO.File]::ReadAllLines($path) | Where-Object { $_.Trim() -and -not $_.TrimStart().StartsWith("#") }) | Select-Object -First 1
    if ($line) { return $line.Trim().TrimStart([char]0xFEFF) }
    return ""
}

# https://github.com/아이디/저장소[/tree/브랜치] 또는 raw.githubusercontent.com 주소 -> 파일을 받을 기준 주소
function ConvertTo-RawBase([string]$s) {
    $s = $s.Trim().TrimEnd('/')
    if ($s -notmatch '\.\.') {
        if ($s -match '^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(\.git)?(/tree/([A-Za-z0-9_./-]+))?$') {
            $branch = "main"
            if ($Matches[5]) { $branch = $Matches[5].TrimEnd('/') }
            return "https://raw.githubusercontent.com/$($Matches[1])/$($Matches[2])/$branch"
        }
        if ($s -match '^https://raw\.githubusercontent\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+$') { return $s }
    }
    throw "팩 주소 형식이 이상합니다. GitHub 저장소 주소를 적으세요 (예: https://github.com/아이디/저장소): $s"
}

# 팩 정보(pack.json)에 적힌 파일 이름 -> 받을 주소
function Resolve-PackUrl([string]$base, [string]$name) {
    if ($name -match '^https://') { $u = $name }
    else {
        if (-not (Test-SafeRelPath $name) -or $name -match '[?#%\\]') { throw "팩 정보의 파일 이름이 이상합니다: $name" }
        $u = "$base/$name"
    }
    if (-not (Test-AllowedUrl $u)) { throw "허용되지 않은 주소라서 받지 않음: $u" }
    return $u
}

function Get-PinnedBase([string]$base) {
    $ua = $UserAgent
    # GitHub raw 의 브랜치 주소는 몇 분 동안 예전 파일을 줄 수 있어서, 최신 커밋 번호 주소로 바꿔 받음 (실패하면 그대로)
    if ($base -match '^https://raw\.githubusercontent\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$' -and $Matches[3] -notmatch '^[0-9a-f]{40}$') {
        $o = $Matches[1]; $r = $Matches[2]; $b = $Matches[3]
        try {
            $rq = [Net.HttpWebRequest]::Create("https://api.github.com/repos/$o/$r/commits/$b")
            $rq.UserAgent = $ua; $rq.Accept = "application/vnd.github.sha"; $rq.Timeout = 8000; $rq.ReadWriteTimeout = 8000
            $rs = $rq.GetResponse()
            try { $sr = New-Object IO.StreamReader($rs.GetResponseStream()); $sha = $sr.ReadToEnd().Trim() } finally { $rs.Close() }
            if ($sha -match '^[0-9a-f]{40}$') { $base = "https://raw.githubusercontent.com/$o/$r/$sha" }
        } catch { }
    }
    return $base
}
function Get-RemoteText([string]$url) {
    if (-not (Test-AllowedUrl $url)) { throw "허용되지 않은 주소라서 받지 않음: $url" }
    $wc = New-Client
    $wc.Encoding = [System.Text.Encoding]::UTF8
    try { return $wc.DownloadString($url).TrimStart([char]0xFEFF) } finally { $wc.Dispose() }
}

function Write-TextIfChanged([string]$path, [string]$text) {
    if ((Test-Path -LiteralPath $path) -and ([IO.File]::ReadAllText($path) -eq $text)) { return }
    [IO.File]::WriteAllText($path, $text, $Utf8NoBom)
}

# 하나씩 받기 (재시도 3번, 해시 확인)
function Save-One([string]$url, [string]$dest, [string]$sha512) {
    if (-not (Test-AllowedUrl $url)) { throw "허용되지 않은 주소라서 받지 않음: $url" }
    $tmp = "$dest.part"
    New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
    for ($try = 1; $try -le 3; $try++) {
        $wc = New-Client
        try {
            $wc.DownloadFile($url, $tmp)
            if ($sha512 -and (Get-Sha $tmp "SHA512") -ne $sha512.ToLowerInvariant()) { throw "파일 해시가 맞지 않음" }
            Move-Item -LiteralPath $tmp -Destination $dest -Force
            return
        } catch {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            if ($try -eq 3) { throw "내려받기 실패 ($([IO.Path]::GetFileName($dest))): $($_.Exception.Message)" }
            Start-Sleep -Seconds (2 * $try)
        } finally { $wc.Dispose() }
    }
}

# 여러 개를 동시에 받기. 실패한 것은 Save-One 으로 다시 받음
function Save-Many($jobs) {
    $list = @($jobs)
    $done = 0
    for ($i = 0; $i -lt $list.Count; $i += $Parallel) {
        $batch = @($list[$i..([math]::Min($i + $Parallel, $list.Count) - 1)])
        $running = @()
        foreach ($j in $batch) {
            if (-not (Test-AllowedUrl $j.Url)) { throw "허용되지 않은 주소라서 받지 않음: $($j.Url)" }
            New-Item -ItemType Directory -Force -Path (Split-Path $j.Dest -Parent) | Out-Null
            $wc = New-Client
            $running += [pscustomobject]@{ Job = $j; Client = $wc; Task = $wc.DownloadFileTaskAsync([Uri]$j.Url, "$($j.Dest).part") }
        }
        foreach ($r in $running) {
            $ok = $false
            try {
                $r.Task.Wait()
                $tmp = "$($r.Job.Dest).part"
                if (-not $r.Job.Sha512 -or (Get-Sha $tmp "SHA512") -eq $r.Job.Sha512.ToLowerInvariant()) {
                    Move-Item -LiteralPath $tmp -Destination $r.Job.Dest -Force
                    $ok = $true
                }
            } catch { } finally { $r.Client.Dispose() }
            if (-not $ok) {
                Remove-Item -LiteralPath "$($r.Job.Dest).part" -Force -ErrorAction SilentlyContinue
                Save-One $r.Job.Url $r.Job.Dest $r.Job.Sha512
            }
            $done++
            Write-Step "받음: $($r.Job.Rel)"
            Write-Gui "@@PROG $done/$($list.Count)"
        }
    }
}

# ---------------------------------------------------------------- 0-1. 크래시 보고서 (찾기 · 개인 정보 지우기 · 보내기)
$CrashSentPath = Join-Path $Root "crash-sent.txt"   # 이미 보냈거나 보내지 않기로 한 보고서 목록

# 게임 튕김(crash-reports), 자바 자체 오류(hs_err_pid*), 접속 끊김(debug\disconnect-*). 접속 끊김은 직접 보낼 때만
function Find-CrashReports([string]$mc, [bool]$withDisconnect) {
    $found = New-Object System.Collections.Generic.List[object]
    $specs = @(@("crash-reports", "crash-*.txt", "게임 튕김"), @("", "hs_err_pid*.log", "자바 오류"))
    if ($withDisconnect) { $specs += ,@("debug", "disconnect-*.txt", "접속 끊김") }
    foreach ($spec in $specs) {
        $dir = if ($spec[0]) { Join-Path $mc $spec[0] } else { $mc }
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter $spec[1] -File -ErrorAction SilentlyContinue)) {
            $found.Add([pscustomobject]@{ File = $f; Kind = $spec[2] })
        }
    }
    return ,$found
}
function Get-CrashId($f) { return "$($f.Name)|$($f.LastWriteTimeUtc.Ticks)" }
function Read-CrashSent {
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    try { foreach ($l in [IO.File]::ReadAllLines($CrashSentPath)) { if ($l) { [void]$set.Add($l) } } } catch { }
    return ,$set
}
function Add-CrashSent([string[]]$ids) {
    try {
        $lines = New-Object System.Collections.Generic.List[string]
        if (Test-Path -LiteralPath $CrashSentPath) { $lines.AddRange([string[]][IO.File]::ReadAllLines($CrashSentPath)) }
        foreach ($id in $ids) { if ($id -and -not $lines.Contains($id)) { $lines.Add($id) } }
        $keep = if ($lines.Count -gt 300) { $lines.GetRange($lines.Count - 300, 300) } else { $lines }
        New-Item -ItemType Directory -Force -Path $Root | Out-Null
        [IO.File]::WriteAllLines($CrashSentPath, [string[]]$keep.ToArray(), $Utf8NoBom)
    } catch { }
}

# 보내기 전에 컴퓨터 사용자 이름·컴퓨터 이름·로그인 토큰·메일 주소를 지움 (마인크래프트 닉네임은 운영진이 누군지 알아야 해서 둠)
function Protect-ReportText([string]$t) {
    if (-not $t) { return "" }
    $prof = [string]$env:USERPROFILE
    if ($prof.Length -ge 4) {
        foreach ($v in @($prof, $prof.Replace('\', '/'), $prof.Replace('\', '\\'))) {
            $t = [regex]::Replace($t, [regex]::Escape($v), '%USERPROFILE%', 'IgnoreCase')
        }
    }
    # 다른 사용자 폴더 (C:\Users\이름, C:/Users/이름, JSON 안의 C:\\Users\\이름)
    $t = [regex]::Replace($t, '(?i)([A-Z]:(?:\\\\|\\|/)Users(?:\\\\|\\|/))[^\\/\r\n"''<>|:*?]+', '${1}USER')
    # 자바 오류 파일의 환경 변수 줄
    $t = [regex]::Replace($t, '(?im)^(\s*(?:USERNAME|USERDOMAIN|USERDOMAIN_ROAMINGPROFILE|COMPUTERNAME|LOGONSERVER|USERPROFILE|HOMEPATH|ONEDRIVE\w*)\s*=)[^\r\n]*', '${1}***')
    $t = [regex]::Replace($t, '(?i)(user\.(?:name|home)\s*[=:]\s*)\S+', '${1}***')
    foreach ($pair in @(@([string]$env:USERNAME, 'USER'), @([string]$env:COMPUTERNAME, 'PC'), @([string]$env:USERDOMAIN, 'PC'))) {
        $v = $pair[0]
        if ($v.Length -ge 4) { $t = [regex]::Replace($t, '(?<![A-Za-z0-9])' + [regex]::Escape($v) + '(?![A-Za-z0-9])', $pair[1], 'IgnoreCase') }
    }
    # 로그인 정보
    $t = [regex]::Replace($t, '(?i)(--(?:accessToken|uuid|xuid|clientId|session)[\s=]+)[^\s,\]]+', '${1}***')
    $t = [regex]::Replace($t, 'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]*', '***')
    $t = [regex]::Replace($t, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '***@***')
    return $t
}

# 보고서를 읽어 개인 정보를 지우고, 너무 길면 앞뒤만 남겨 UTF-8 바이트로 돌려줌 (게임이 쓰는 중이어도 읽음)
function Get-ReportBytes([string]$path) {
    $fs = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
    try { $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8, $true); $t = $sr.ReadToEnd() } finally { $fs.Dispose() }
    $t = Protect-ReportText $t
    $max = 480 * 1024
    $b = $Utf8NoBom.GetBytes($t)
    if ($b.Length -gt $max) {
        $head = 160000; $tail = 140000
        while ($true) {
            if ($t.Length -gt $head + $tail) {
                $cut = $t.Substring(0, $head) + "`n`n...(너무 길어서 중간을 줄였어요)...`n`n" + $t.Substring($t.Length - $tail)
            } else { $cut = $t.Substring(0, [math]::Min($t.Length, $head)) }
            $b = $Utf8NoBom.GetBytes($cut)
            if ($b.Length -le $max) { break }
            $head = [int]($head / 2); $tail = [int]($tail / 2)
        }
    }
    return ,$b
}

$BgCrashSend = @'
param($url, $ua, $key, [byte[]]$body, $kind, $name, $ver, $auto)
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::Expect100Continue = $false
    $rq = [Net.HttpWebRequest]::Create($url)
    $rq.Method = "POST"; $rq.UserAgent = $ua; $rq.ContentType = "text/plain; charset=utf-8"
    $rq.Timeout = 30000; $rq.ReadWriteTimeout = 30000; $rq.AllowAutoRedirect = $false
    $rq.Headers.Add("X-Pack-Key", $key)
    $rq.Headers.Add("X-Report-Kind", [Uri]::EscapeDataString([string]$kind))
    $rq.Headers.Add("X-Report-Name", [Uri]::EscapeDataString([string]$name))
    if ($ver) { $rq.Headers.Add("X-Pack-Version", [Uri]::EscapeDataString([string]$ver)) }
    $rq.Headers.Add("X-Report-Auto", $(if ($auto) { "1" } else { "0" }))
    $rq.ContentLength = $body.Length
    $s = $rq.GetRequestStream()
    try { $s.Write($body, 0, $body.Length) } finally { $s.Close() }
    try { $rs = $rq.GetResponse() } catch {
        # 4xx 응답도 WebException 으로 오므로 안쪽 예외에서 응답을 꺼냄 (없으면 인터넷 문제)
        $ex = $_.Exception; while ($ex -and -not ($ex -is [Net.WebException])) { $ex = $ex.InnerException }
        $rs = $null; if ($ex) { $rs = $ex.Response }
        if (-not $rs) { throw }
    }
    try {
        $code = [int]$rs.StatusCode
        $sr = New-Object IO.StreamReader($rs.GetResponseStream())
        $txt = $sr.ReadToEnd().Trim()
    } finally { $rs.Close() }
    "$code $txt"
} catch { "ERR " + $_.Exception.Message }
'@

# ---------------------------------------------------------------- 0-2. 창 화면 (대형 서버 런처처럼 보이는 첫 화면)
function Start-Bg([string]$code, [object[]]$argList) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($code)
    foreach ($a in $argList) { [void]$ps.AddArgument($a) }
    return [pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke() }
}
function Get-BgResult($job) {
    try { $out = $job.PS.EndInvoke($job.Handle); return @($out) } catch { return @() } finally { $job.PS.Dispose() }
}

$BgFetch = @'
param($base, $ua)
$text = ""
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    # GitHub raw 의 브랜치 주소는 몇 분 동안 예전 파일을 줄 수 있어서, 최신 커밋 번호 주소로 바꿔 받음 (실패하면 그대로)
    if ($base -match '^https://raw\.githubusercontent\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$' -and $Matches[3] -notmatch '^[0-9a-f]{40}$') {
        $o = $Matches[1]; $r = $Matches[2]; $b = $Matches[3]
        try {
            $rq = [Net.HttpWebRequest]::Create("https://api.github.com/repos/$o/$r/commits/$b")
            $rq.UserAgent = $ua; $rq.Accept = "application/vnd.github.sha"; $rq.Timeout = 8000; $rq.ReadWriteTimeout = 8000
            $rs = $rq.GetResponse()
            try { $sr = New-Object IO.StreamReader($rs.GetResponseStream()); $sha = $sr.ReadToEnd().Trim() } finally { $rs.Close() }
            if ($sha -match '^[0-9a-f]{40}$') { $base = "https://raw.githubusercontent.com/$o/$r/$sha" }
        } catch { }
    }
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", $ua)
    $wc.Encoding = [System.Text.Encoding]::UTF8
    try { $text = $wc.DownloadString("$base/pack.json?t=$([DateTime]::UtcNow.Ticks)") } finally { $wc.Dispose() }
} catch { }
[pscustomobject]@{ base = $base; text = $text }
'@

# 마인크래프트 서버 목록 핑 (서버가 켜졌는지, 몇 명 있는지)
$BgSelfUpdate = @'
param($url, $dest, $sha, $ua)
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tmp = "$dest.gui.part"
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", $ua)
    try { $wc.DownloadFile($url, $tmp) } finally { $wc.Dispose() }
    $h = [Security.Cryptography.SHA512]::Create()
    try { $fs = [IO.File]::OpenRead($tmp); try { $got = ([BitConverter]::ToString($h.ComputeHash($fs)) -replace '-', '').ToLowerInvariant() } finally { $fs.Dispose() } } finally { $h.Dispose() }
    if ($got -ne $sha) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue; return "" }
    Move-Item -LiteralPath $tmp -Destination $dest -Force
    "ok"
} catch { "" }
'@
$BgPing = @'
param($hostName, $port)
$res = [ordered]@{ ok = $false; online = 0; max = 0; ms = 0; version = "" }
$c = $null
try {
    $c = New-Object System.Net.Sockets.TcpClient
    $iar = $c.BeginConnect($hostName, [int]$port, $null, $null)
    if (-not $iar.AsyncWaitHandle.WaitOne(3000)) { throw "timeout" }
    $c.EndConnect($iar)
    $s = $c.GetStream(); $s.ReadTimeout = 3000; $s.WriteTimeout = 3000
    function Add-VarInt($list, [long]$v) { do { $b = [int]($v -band 0x7F); $v = $v -shr 7; if ($v -ne 0) { $b = $b -bor 0x80 }; $list.Add([byte]$b) } while ($v -ne 0) }
    function Read-VarInt($st) { $n = 0; $shift = 0; while ($true) { $b = $st.ReadByte(); if ($b -lt 0) { throw "eof" }; $n = $n -bor (($b -band 0x7F) -shl $shift); if (($b -band 0x80) -eq 0) { return $n }; $shift += 7; if ($shift -gt 28) { throw "bad varint" } } }
    $data = New-Object System.Collections.Generic.List[byte]
    Add-VarInt $data 0; Add-VarInt $data 0
    $hb = [System.Text.Encoding]::UTF8.GetBytes([string]$hostName)
    Add-VarInt $data $hb.Length; $data.AddRange([byte[]]$hb)
    $data.Add([byte](([int]$port -shr 8) -band 0xFF)); $data.Add([byte]([int]$port -band 0xFF))
    Add-VarInt $data 1
    $pkt = New-Object System.Collections.Generic.List[byte]
    Add-VarInt $pkt $data.Count; $pkt.AddRange($data)
    $pkt.Add([byte]1); $pkt.Add([byte]0)
    $arr = $pkt.ToArray()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $s.Write($arr, 0, $arr.Length); $s.Flush()
    [void](Read-VarInt $s)
    $res.ms = [int]$sw.ElapsedMilliseconds
    if ((Read-VarInt $s) -ne 0) { throw "bad packet" }
    $len = Read-VarInt $s
    if ($len -le 0 -or $len -gt 1048576) { throw "bad length" }
    $buf = New-Object byte[] $len; $got = 0
    while ($got -lt $len) { $r = $s.Read($buf, $got, $len - $got); if ($r -le 0) { throw "eof" }; $got += $r }
    $j = [System.Text.Encoding]::UTF8.GetString($buf) | ConvertFrom-Json
    $res.online = [int]$j.players.online; $res.max = [int]$j.players.max
    $res.version = [string]$j.version.name
    $res.ok = $true
} catch { } finally { if ($c) { $c.Close() } }
[pscustomobject]$res
'@

# 게임 파일 옮기기: 먼저 복사하고, 다 되면 예전 것을 지움 (중간에 실패해도 예전 것은 남음)
$BgMove = @'
param($from, $to)
try {
    $null = & robocopy.exe $from $to /E /COPY:DAT /R:1 /W:1 /NP /NFL /NDL /NJH /NJS
    if ($LASTEXITCODE -ge 8) { throw "파일 복사 실패 (robocopy $LASTEXITCODE)" }
    if (-not (Test-Path -LiteralPath (Join-Path $to "prismlauncher.exe"))) { throw "복사한 곳에 런처가 없습니다" }
    # 런처 설정에 적힌 예전 경로(자바 위치 등)를 새 경로로 바꿈
    $cfgs = @(Join-Path $to "prismlauncher.cfg")
    $instRoot = Join-Path $to "instances"
    if (Test-Path -LiteralPath $instRoot) { $cfgs += @(Get-ChildItem -LiteralPath $instRoot -Directory | ForEach-Object { Join-Path $_.FullName "instance.cfg" }) }
    $enc = New-Object System.Text.UTF8Encoding($false)
    foreach ($f in $cfgs) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        $t = [IO.File]::ReadAllText($f); $n = $t
        foreach ($pair in @(@($from, $to), @($from.Replace('\', '/'), $to.Replace('\', '/')), @($from.Replace('\', '\\'), $to.Replace('\', '\\')))) {
            $n = [regex]::Replace($n, [regex]::Escape($pair[0]), $pair[1].Replace('$', '$$'), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        }
        if ($n -ne $t) { [IO.File]::WriteAllText($f, $n, $enc) }
    }
    Remove-Item -LiteralPath $from -Recurse -Force -ErrorAction SilentlyContinue
    "OK"
} catch { "ERR " + $_.Exception.Message }
'@

function Show-Launcher {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

    # 두 번 눌러도 창은 하나만
    $guiMutex = New-Object System.Threading.Mutex($false, "Local\mc-modpacks-gui")
    $owned = $false
    try { $owned = $guiMutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
    if (-not $owned) { return }

    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    # 오래된 기록 정리 (최근 10개만 남김)
    @(Get-ChildItem -LiteralPath $LogDir -Filter "launcher-*.log" -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip 10) |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }

    $mem = Get-MemInfo
    $st = Read-Settings $mem
    $here = $ScriptDir.TrimEnd('\')
    $srcLine = $Source
    if (-not $srcLine) { $srcLine = Read-FirstLine (Join-Path $here "source.txt") }
    $baseUrl = ""
    if ($srcLine) { try { $baseUrl = ConvertTo-RawBase $srcLine } catch { } }
    $last = $null
    $lastPath = Join-Path $Root "last-pack.json"
    if (Test-Path -LiteralPath $lastPath) { try { $last = [IO.File]::ReadAllText($lastPath) | ConvertFrom-Json } catch { } }

    [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="모드 서버 실행기" Width="940" Height="580" WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="CanMinimize"
        FontFamily="Malgun Gothic, Segoe UI" Foreground="#E8ECF3" UseLayoutRounding="True">
  <Window.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#E8ECF3"/>
      <Setter Property="Background" Value="#263043"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Padding" Value="14,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="#7CC4FF"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button"><TextBlock x:Name="t" Text="{Binding Content, RelativeSource={RelativeSource TemplatedParent}}" TextDecorations="Underline"/>
            <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter TargetName="t" Property="Opacity" Value="0.4"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#1B2230"/>
      <Setter Property="CornerRadius" Value="10"/>
      <Setter Property="Padding" Value="16"/>
    </Style>
    <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#E8ECF3"/><Setter Property="Margin" Value="0,6,0,0"/><Setter Property="FontSize" Value="13"/></Style>
  </Window.Resources>
  <Border CornerRadius="14" BorderBrush="#2A3446" BorderThickness="1">
    <Border.Background>
      <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
        <GradientStop Color="#141A26" Offset="0"/><GradientStop Color="#0F131C" Offset="1"/>
      </LinearGradientBrush>
    </Border.Background>
    <Grid>
      <Grid.RowDefinitions><RowDefinition Height="44"/><RowDefinition Height="*"/><RowDefinition Height="104"/></Grid.RowDefinitions>

      <Grid x:Name="TitleBar" Grid.Row="0" Background="Transparent">
        <TextBlock Text="모드 서버 실행기" Foreground="#8A94A6" FontSize="12" VerticalAlignment="Center" Margin="20,0,0,0"/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,10,0">
          <Button x:Name="BtnMin" Style="{StaticResource Btn}" Background="Transparent" Content="—" Width="38" Height="30" Padding="0"/>
          <Button x:Name="BtnClose" Style="{StaticResource Btn}" Background="Transparent" Content="✕" Width="38" Height="30" Padding="0"/>
        </StackPanel>
      </Grid>

      <Grid x:Name="Home" Grid.Row="1" Margin="28,4,28,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="300"/></Grid.ColumnDefinitions>
        <StackPanel Grid.Column="0" Margin="0,0,24,0">
          <StackPanel Orientation="Horizontal">
            <Border x:Name="LogoBox" Width="76" Height="76" CornerRadius="18">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#56D364" Offset="0"/><GradientStop Color="#1F8F5F" Offset="1"/></LinearGradientBrush>
              </Border.Background>
              <Grid>
                <TextBlock x:Name="LogoText" Text="M" FontSize="34" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                <Image x:Name="LogoImg" Visibility="Collapsed" Stretch="UniformToFill"/>
              </Grid>
            </Border>
            <StackPanel Margin="18,4,0,0" VerticalAlignment="Center">
              <TextBlock x:Name="PackName" Text="모드 서버" FontSize="28" FontWeight="Bold"/>
              <TextBlock x:Name="PackSub" Text="팩 정보를 불러오는 중…" Foreground="#8A94A6" FontSize="13" Margin="0,4,0,0"/>
            </StackPanel>
          </StackPanel>
          <Border Style="{StaticResource Card}" Margin="0,24,0,0" MinHeight="170">
            <StackPanel>
              <TextBlock Text="공지" FontWeight="Bold" FontSize="14" Foreground="#56D364"/>
              <TextBlock x:Name="News" TextWrapping="Wrap" FontSize="13" LineHeight="21" Margin="0,8,0,0" Foreground="#C9D1DD"/>
            </StackPanel>
          </Border>
        </StackPanel>
        <StackPanel Grid.Column="1">
          <Border Style="{StaticResource Card}">
            <StackPanel>
              <StackPanel Orientation="Horizontal">
                <Ellipse x:Name="SrvDot" Width="10" Height="10" Fill="#6B7385" VerticalAlignment="Center"/>
                <TextBlock Text="서버" FontWeight="Bold" FontSize="14" Margin="8,0,0,0"/>
              </StackPanel>
              <TextBlock x:Name="SrvState" Text="확인 중…" FontSize="20" FontWeight="Bold" Margin="0,10,0,0"/>
              <TextBlock x:Name="SrvDetail" Text="" Foreground="#8A94A6" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/>
            </StackPanel>
          </Border>
          <Border Style="{StaticResource Card}" Margin="0,14,0,0">
            <StackPanel>
              <TextBlock Text="설치 위치" FontWeight="Bold" FontSize="14"/>
              <TextBlock x:Name="GamePath" Foreground="#8A94A6" FontSize="12" Margin="0,8,0,0" TextWrapping="Wrap"/>
              <WrapPanel Orientation="Horizontal" Margin="0,10,0,0">
                <Button x:Name="BtnMove" Style="{StaticResource Link}" Content="위치 바꾸기"/>
                <Button x:Name="BtnOpen" Style="{StaticResource Link}" Content="게임 폴더 열기" Margin="16,0,0,0"/>
                <Button x:Name="BtnCrash" Style="{StaticResource Link}" Content="크래시 보고서" Margin="16,0,0,0"/>
                <Button x:Name="BtnSend" Style="{StaticResource Link}" Content="보고서 보내기" Margin="16,0,0,0"/>
              </WrapPanel>
            </StackPanel>
          </Border>
        </StackPanel>
      </Grid>

      <Border x:Name="SettingsPanel" Grid.Row="1" Margin="28,4,28,0" Style="{StaticResource Card}" Visibility="Collapsed">
        <StackPanel>
          <TextBlock Text="설정" FontWeight="Bold" FontSize="18"/>
          <TextBlock x:Name="MemLabel" Margin="0,18,0,0" FontSize="13"/>
          <Slider x:Name="MemSlider" Minimum="2" Maximum="8" TickFrequency="0.5" IsSnapToTickEnabled="True" Margin="0,8,0,0"/>
          <TextBlock x:Name="MemHint" Foreground="#8A94A6" FontSize="12" Margin="0,4,0,0"/>
          <CheckBox x:Name="ChkShortcut" Content="바탕화면에 바로가기 두기" Margin="0,16,0,0"/>
          <CheckBox x:Name="ChkJoin" Content="게임이 켜지면 서버에 바로 들어가기"/>
          <CheckBox x:Name="ChkClose" Content="게임이 켜지면 이 창 닫기"/>
          <StackPanel Orientation="Horizontal" Margin="0,22,0,0">
            <Button x:Name="BtnRepair" Style="{StaticResource Btn}" Content="파일 검사·복구"/>
            <Button x:Name="BtnLog" Style="{StaticResource Btn}" Content="기록 보기" Margin="10,0,0,0"/>
            <Button x:Name="BtnModsDir" Style="{StaticResource Btn}" Content="모드 폴더 열기" Margin="10,0,0,0"/>
          </StackPanel>
          <TextBlock Foreground="#8A94A6" FontSize="12" Margin="0,10,0,0" TextWrapping="Wrap"
                     Text="게임이 이상하게 켜지면 '파일 검사·복구'를 눌러 보세요. 모든 모드를 다시 확인하고 망가진 것만 새로 받아요."/>
        </StackPanel>
      </Border>

      <Border Grid.Row="2" Background="#161C28" CornerRadius="0,0,14,14" BorderBrush="#232C3C" BorderThickness="0,1,0,0">
        <Grid Margin="28,0,28,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,24,0">
            <TextBlock x:Name="Status" Text="준비됐어요" FontSize="15" FontWeight="Bold"/>
            <TextBlock x:Name="Detail" Text="" Foreground="#8A94A6" FontSize="12" Margin="0,4,0,8" TextTrimming="CharacterEllipsis"/>
            <ProgressBar x:Name="Bar" Height="6" Minimum="0" Maximum="100" Value="0" Foreground="#56D364" Background="#263043" BorderThickness="0"/>
          </StackPanel>
          <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnSettings" Style="{StaticResource Btn}" Content="⚙  설정" Height="56" Padding="18,0" Margin="0,0,12,0"/>
            <Button x:Name="BtnPlay" Style="{StaticResource Btn}" Background="#2FA65A" Width="200" Height="56" FontSize="20" FontWeight="Bold" Content="플레이"/>
          </StackPanel>
        </Grid>
      </Border>
    </Grid>
  </Border>
</Window>
'@
    $win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    # 작업 표시줄 아이콘: 받아 둔 실행기 아이콘, 없으면 런처 아이콘
    try {
        $exe = Join-Path (Get-GameDir $st.Values) "prismlauncher.exe"
        if (Test-Path -LiteralPath $IconPath) {
            $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri $IconPath), [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        } elseif (Test-Path -LiteralPath $exe) {
            Add-Type -AssemblyName System.Drawing
            $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($exe)
            $win.Icon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
        }
    } catch { }
    $script:UI = @{ Win = $win; Mem = $mem; Settings = $st.Values; HadSettings = $st.Found; BaseUrl = $baseUrl
                    Worker = $null; Log = ""; LogPos = 0; Pending = (New-Object System.Collections.Generic.List[byte])
                    Fetch = $null; Ping = $null; Move = $null; Busy = $false; Launched = $false; CloseAt = $null
                    Mode = "play"; Server = ""; PingAt = [DateTime]::MinValue; Mods = 0; PackId = ""
                    Send = $null; SendItem = $null; SendAuto = $false; SendTry = @{}; CrashAt = (Get-Date).AddSeconds(5)
                    CrashUrl = $CrashUrl; PackVer = "" }
    foreach ($n in @("TitleBar","BtnMin","BtnClose","LogoBox","LogoText","LogoImg","PackName","PackSub","News","SrvDot","SrvState","SrvDetail","GamePath",
                     "BtnMove","BtnOpen","BtnCrash","BtnSend","Home","SettingsPanel","MemLabel","MemSlider","MemHint","ChkShortcut","ChkJoin","ChkClose",
                     "BtnRepair","BtnLog","BtnModsDir","Status","Detail","Bar","BtnSettings","BtnPlay")) {
        $script:UI[$n] = $win.FindName($n)
    }
    $U = $script:UI
    # 받아 둔 실행기 아이콘이 있으면 왼쪽 위 로고 자리에 그림으로 보여 줌 (가장 큰 크기 사용)
    try {
        if (Test-Path -LiteralPath $IconPath) {
            $dec = New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object System.Uri $IconPath), [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            $U.LogoImg.Source = @($dec.Frames | Sort-Object PixelWidth -Descending)[0]
            $U.LogoImg.Visibility = "Visible"; $U.LogoText.Visibility = "Collapsed"
            $U.LogoBox.Background = [System.Windows.Media.Brushes]::Transparent
        }
    } catch { }
    $brush = { param($hex) (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex) }
    $U.Brush = $brush

    # ---- 화면에 보일 팩 정보 (지난번 기록 -> 인터넷 팩 정보 순으로 덮어씀)
    $U.ShowPack = {
        param($name, $ver, $mc, $mods, $server, $news)
        $U = $script:UI
        if ($name) {
            $U.PackName.Text = $name
            $w = (([string]$name).Trim() -split '\s+')[0]
            if ($w.Length -gt 2) { $w = $w.Substring(0, 2) }
            if ($w) { $U.LogoText.Text = $w }
        }
        if ($mods -gt 0) { $U.Mods = [int]$mods }
        $parts = @()
        if ($mc) { $parts += "마인크래프트 $mc · Fabric" }
        if ($U.Mods -gt 0) { $parts += "모드 $($U.Mods)개" }
        if ($ver) { $parts += "버전 $ver"; $U.PackVer = [string]$ver }
        if ($parts.Count) { $U.PackSub.Text = ($parts -join "   ·   ") }
        if ($null -ne $server) { $U.Server = ([string]$server).Trim() }
        if ($news) { $U.News.Text = [string]$news }
    }
    $U.News.Text = "어서 오세요! '플레이'를 누르면 필요한 것을 알아서 준비하고 서버에 들어가요.`n`n" +
                   "· play.bat은 처음 한 번만 쓰면 돼요. 다음부터는 바탕화면의 '별하네 모드 서버' 아이콘으로 켜세요.`n" +
                   "· 게임이 튕기면 실행기가 튕긴 기록을 운영진에게 자동으로 보내요. 컴퓨터 사용자 이름 같은 정보는 지우고 보내요.`n" +
                   "· 접속이 끊긴 기록은 오른쪽 '보고서 보내기'로 직접 보낼 수 있어요.`n" +
                   "· 처음 한 번은 런처·마인크래프트·자바·모드를 받느라 몇 분 걸려요.`n" +
                   "· 마이크로소프트 계정(마인크래프트를 산 계정)으로 처음 한 번만 로그인하면 돼요.`n" +
                   "· 모든 파일은 오른쪽 '설치 위치' 안에만 생기고, 공식 런처나 다른 모드는 건드리지 않아요."
    if ($last) {
        & $U.ShowPack ([string]$last.name) ([string]$last.version) ([string]$last.minecraft) ([int]$last.mods) $null $null
        $U.PackId = [string]$last.packId
        if ($U.PackId -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$') {
            $sv = Read-FirstLine (Join-Path $Root "packs\$($U.PackId)\server.txt")
            if ($sv) { $U.Server = $sv }
        } else { $U.PackId = "" }
    }
    if (-not $last) { $U.BtnPlay.Content = "설치하고 시작" }
    if ($baseUrl) {
        $U.Fetch = Start-Bg $BgFetch @($baseUrl, $UserAgent)
    } elseif (-not $last) { $U.PackSub.Text = "같은 폴더의 팩 파일로 설치해요" }

    # ---- 설치 위치 표시
    $U.ShowPath = {
        $U = $script:UI
        $U.GamePath.Text = (Get-GameDir $U.Settings)
    }
    & $U.ShowPath

    # ---- 설정 화면 값 채우기 / 저장
    $U.MemSlider.Maximum = [math]::Floor($mem.MaxMb / 512) / 2
    $U.MemSlider.Value = [math]::Round($U.Settings.memoryMb / 512) / 2
    $U.MemHint.Text = "이 PC 메모리 $($mem.TotalGB) GB · 추천 $([math]::Round($mem.RecMb / 1024, 1)) GB. 너무 크게 잡으면 오히려 끊길 수 있어요."
    $U.MemLabel.Text = "게임 메모리: $($U.MemSlider.Value) GB"
    $U.MemSlider.Add_ValueChanged({ $script:UI.MemLabel.Text = "게임 메모리: $($script:UI.MemSlider.Value) GB" })
    $U.ChkShortcut.IsChecked = [bool]$U.Settings.shortcut
    $U.ChkJoin.IsChecked = [bool]$U.Settings.autoJoin
    $U.ChkClose.IsChecked = [bool]$U.Settings.closeOnLaunch
    $U.ApplySettings = {
        $U = $script:UI
        $U.Settings.memoryMb = [int]($U.MemSlider.Value * 1024)
        $U.Settings.shortcut = [bool]$U.ChkShortcut.IsChecked
        $U.Settings.autoJoin = [bool]$U.ChkJoin.IsChecked
        $U.Settings.closeOnLaunch = [bool]$U.ChkClose.IsChecked
        Save-Settings $U.Settings
    }
    $U.ToggleSettings = {
        param([bool]$show)
        $U = $script:UI
        if ($show) {
            $U.Home.Visibility = "Collapsed"; $U.SettingsPanel.Visibility = "Visible"; $U.BtnSettings.Content = "완료"
        } else {
            & $U.ApplySettings
            $U.SettingsPanel.Visibility = "Collapsed"; $U.Home.Visibility = "Visible"; $U.BtnSettings.Content = "⚙  설정"
        }
    }

    # ---- 상태 표시
    $U.SetBusy = {
        param([bool]$busy)
        $U = $script:UI
        $U.Busy = $busy
        foreach ($b in @($U.BtnPlay, $U.BtnRepair, $U.BtnMove)) { $b.IsEnabled = -not $busy }
    }
    $U.SetStatus = {
        param($text, $detail, $color)
        $U = $script:UI
        if ($null -ne $text) { $U.Status.Text = $text }
        if ($null -ne $detail) { $U.Detail.Text = $detail }
        if (-not $color) { $color = "#E8ECF3" }
        $U.Status.Foreground = & $U.Brush $color
    }

    # ---- 설치 작업 시작 (이 실행기를 화면 없이 한 번 더 띄움)
    $U.StartWorker = {
        param([bool]$repair)
        $U = $script:UI
        if ($U.Busy) { return }
        if ($U.SettingsPanel.Visibility -eq "Visible") { & $U.ToggleSettings $false } else { & $U.ApplySettings }
        $U.Log = Join-Path $LogDir ("launcher-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
        [IO.File]::WriteAllText($U.Log, "", $Utf8NoBom)
        $U.LogPos = 0; $U.Pending.Clear(); $U.Launched = $false
        $U.Mode = if ($repair) { "repair" } else { "play" }
        $argStr = "-NoProfile -ExecutionPolicy Bypass -File `"$SelfPath`" -Worker -Parallel $Parallel -PrismVersion $PrismVersion"
        if ($U.BaseUrl) { $argStr += " -Source `"$($U.BaseUrl)`"" }
        if ($repair) { $argStr += " -Repair -NoLaunch" }
        if ($NoSelfUpdate) { $argStr += " -NoSelfUpdate" }
        $env:MC_GUI_LOG = $U.Log
        try {
            $U.Worker = Start-Process -FilePath (Join-Path $PSHOME "powershell.exe") -ArgumentList $argStr -WindowStyle Hidden -PassThru
            $null = $U.Worker.Handle   # 끝난 뒤 종료 코드를 읽으려면 미리 잡아 둬야 함
        } catch {
            & $U.SetStatus "시작하지 못했어요" $_.Exception.Message "#F27474"
            return
        }
        & $U.SetBusy $true
        $U.Bar.IsIndeterminate = $true
        & $U.SetStatus $(if ($repair) { "파일을 검사하는 중…" } else { "준비하는 중…" }) "" $null
    }

    $U.HandleLine = {
        param([string]$line)
        $U = $script:UI
        if ($line.StartsWith("@@PHASE ")) {
            $rest = $line.Substring(8); $sp = $rest.IndexOf(' ')
            $n = 0; [void][int]::TryParse($rest.Substring(0, [math]::Max(0, $sp)), [ref]$n)
            $U.Bar.IsIndeterminate = $false
            $U.Bar.Value = [math]::Min(100, ($n - 1) * 20)
            & $U.SetStatus $rest.Substring($sp + 1) "" $null
        } elseif ($line.StartsWith("@@PROG ")) {
            $p = $line.Substring(7).Split('/')
            $d = 0; $t = 0
            if ($p.Count -eq 2 -and [int]::TryParse($p[0], [ref]$d) -and [int]::TryParse($p[1], [ref]$t) -and $t -gt 0) {
                $U.Bar.IsIndeterminate = $false
                $U.Bar.Value = 40 + [math]::Floor(20 * $d / $t)
                & $U.SetStatus "모드 받는 중  $d / $t" $null $null
            }
        } elseif ($line.StartsWith("@@INFO ")) {
            try {
                $j = $line.Substring(7) | ConvertFrom-Json
                & $U.ShowPack ([string]$j.name) ([string]$j.version) ([string]$j.minecraft) ([int]$j.mods) ([string]$j.server) $null
                $U.PackId = [string]$j.packId
            } catch { }
        } elseif ($line -eq "@@LAUNCHED") {
            $U.Launched = $true
            $U.Bar.Value = 100
            & $U.SetStatus "게임을 켰어요! 즐거운 시간 보내세요" "처음이면 마이크로소프트 로그인 창이 한 번 떠요." "#56D364"
            if ($U.Settings.closeOnLaunch) { $U.CloseAt = (Get-Date).AddSeconds(4) }
        } elseif ($line -eq "@@DONE") {
            $U.Bar.Value = 100
            & $U.SetStatus $(if ($U.Mode -eq "repair") { "검사 끝! 문제 있던 파일은 새로 받았어요" } else { "준비 끝" }) "" "#56D364"
        } elseif ($line -eq "@@BUSY") {
            & $U.SetStatus "이미 다른 창에서 준비 중이에요" "잠시 뒤 다시 눌러 주세요." "#F2C14E"
        } elseif ($line.StartsWith("@@ERROR ")) {
            & $U.SetStatus "문제가 생겼어요" $line.Substring(8) "#F27474"
        } elseif ($line.StartsWith("WARN ")) {
            $U.Detail.Text = "주의: " + $line.Substring(5)
        } elseif ($line) {
            $U.Detail.Text = $line
        }
    }

    $U.ReadLog = {
        $U = $script:UI
        if (-not $U.Log -or -not (Test-Path -LiteralPath $U.Log)) { return }
        try {
            $fs = New-Object IO.FileStream($U.Log, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try {
                if ($fs.Length -le $U.LogPos) { return }
                [void]$fs.Seek($U.LogPos, [IO.SeekOrigin]::Begin)
                $buf = New-Object byte[] ([int]($fs.Length - $U.LogPos))
                $n = $fs.Read($buf, 0, $buf.Length)
                $U.LogPos += $n
                for ($i = 0; $i -lt $n; $i++) {
                    if ($buf[$i] -eq 10) {
                        $text = [Text.Encoding]::UTF8.GetString($U.Pending.ToArray()).Trim()
                        $U.Pending.Clear()
                        & $U.HandleLine $text
                    } else { $U.Pending.Add($buf[$i]) }
                }
            } finally { $fs.Dispose() }
        } catch { }
    }

    # ---- 서버 상태 표시
    $U.ShowPing = {
        param($r)
        $U = $script:UI
        if (-not $U.Server) {
            $U.SrvDot.Fill = & $U.Brush "#6B7385"; $U.SrvState.Text = "주소 준비 중"
            $U.SrvDetail.Text = "서버가 열리면 여기에 접속 인원이 보여요."
        } elseif ($r -and $r.ok -and [int]$r.max -gt 0) {
            $U.SrvDot.Fill = & $U.Brush "#56D364"; $U.SrvState.Text = "온라인  $($r.online) / $($r.max)명"
            $U.SrvDetail.Text = "응답 $($r.ms) ms"
        } elseif ($r -and $r.ok) {
            # 호스팅 중계 장치는 서버가 꺼져 있어도 응답하고 최대 인원을 0으로 알려 줌
            $U.SrvDot.Fill = & $U.Brush "#F27474"; $U.SrvState.Text = "닫혀 있어요"
            $U.SrvDetail.Text = "서버가 꺼져 있어요. 켜지면 여기에 접속 인원이 보여요."
        } else {
            $U.SrvDot.Fill = & $U.Brush "#F27474"; $U.SrvState.Text = "닫혀 있어요"
            $U.SrvDetail.Text = "서버가 꺼져 있거나 인터넷이 끊겼어요. 게임은 켤 수 있어요."
        }
    }

    # ---- 주기적으로 확인 (작업 기록, 인터넷 팩 정보, 서버 핑, 파일 옮기기)
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
        $U = $script:UI
        if ($U.Fetch -and $U.Fetch.Handle.IsCompleted) {
            $fr = @(Get-BgResult $U.Fetch) | Select-Object -Last 1
            $txt = [string]$fr.text
            $U.FetchBase = if ([string]$fr.base) { [string]$fr.base } else { $U.BaseUrl }
            $U.Fetch = $null
            try {
                $m = $txt.TrimStart([char]0xFEFF) | ConvertFrom-Json
                if ([string]$m.formatVersion -eq "1") {
                    $srv = $null
                    if ($m.PSObject.Properties.Name -contains "server") { $srv = [string]$m.server }
                    $news = $null
                    if ($m.PSObject.Properties.Name -contains "news") { $news = [string]$m.news }
                    $mm = 0; if ($m.PSObject.Properties.Name -contains "mods") { $mm = [int]$m.mods }
                    if ($m.PSObject.Properties.Name -contains "crashUrl") {
                        $cu = ([string]$m.crashUrl).Trim()
                        if ($cu -match '^https://[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.workers\.dev/[A-Za-z0-9/_-]*$') { $U.CrashUrl = $cu }
                        elseif (-not $cu) { $U.CrashUrl = "" }   # 비워 두면 보내기를 끔
                    }
                    & $U.ShowPack ([string]$m.name) ([string]$m.version) ([string]$m.minecraft) $mm $srv $news
                    $U.PingAt = [DateTime]::MinValue
                    # 실행기 새 버전이 있으면 창을 띄운 채로 받아 두고, 받으면 새 실행기로 창을 다시 엶
                    $wantL = ([string]$m.launcherSha512).Trim().ToLowerInvariant()
                    if ($wantL -and -not $NoSelfUpdate -and -not $U.SelfUpd -and (Get-Sha $SelfPath "SHA512") -ne $wantL) {
                        $lName = [string]$m.launcher; if (-not $lName) { $lName = "play.ps1" }
                        try { $U.SelfUpd = Start-Bg $BgSelfUpdate @((Resolve-PackUrl $U.FetchBase $lName), $SelfPath, $wantL, $UserAgent) } catch { }
                    }
                }
            } catch { }
        }
        if ($U.SelfUpd -and $U.SelfUpd -isnot [bool] -and $U.SelfUpd.Handle.IsCompleted) {
            $ok = ([string](@(Get-BgResult $U.SelfUpd) -join "")).Trim() -eq "ok"
            $U.SelfUpd = $true   # 한 번만 시도
            if ($ok -and -not $U.Busy -and -not $U.Worker) {
                $script:RelaunchGui = $true
                & $U.SetStatus "실행기를 새 버전으로 바꿨어요" "잠깐 뒤 새 창이 열려요." "#56D364"
                $U.Win.Close()
            }
        }
        if ($U.Ping -and $U.Ping.Handle.IsCompleted) {
            $r = @(Get-BgResult $U.Ping) | Select-Object -Last 1
            $U.Ping = $null
            & $U.ShowPing $r
        }
        if (-not $U.Ping -and (Get-Date) -ge $U.PingAt) {
            $U.PingAt = (Get-Date).AddSeconds(30)
            $h = $U.Server; $port = 25565
            if ($h -match '^([A-Za-z0-9.\-]+)(:(\d{1,5}))?$') {
                $h = $Matches[1]; if ($Matches[3]) { $port = [int]$Matches[3] }
                $U.Ping = Start-Bg $BgPing @($h, $port)
            } else { & $U.ShowPing $null }
        }
        if ($U.Move -and $U.Move.Handle.IsCompleted) {
            $res = [string](@(Get-BgResult $U.Move) | Select-Object -Last 1)
            $U.Move = $null
            $U.Bar.IsIndeterminate = $false; $U.Bar.Value = 0
            & $U.SetBusy $false
            if ($res -eq "OK") {
                $U.Settings.gameDir = $U.MoveTarget
                Save-Settings $U.Settings
                & $U.ShowPath
                & $U.SetStatus "설치 위치를 옮겼어요" $U.MoveTarget "#56D364"
            } else {
                & $U.SetStatus "옮기지 못했어요 (원래 위치는 그대로예요)" ($res -replace '^ERR ', '') "#F27474"
            }
        }
        if ($U.Worker) {
            & $U.ReadLog
            if ($U.Worker.HasExited) {
                & $U.ReadLog
                $code = 0
                try { if ($null -ne $U.Worker.ExitCode) { $code = [int]$U.Worker.ExitCode } } catch { }
                $U.Worker = $null
                & $U.SetBusy $false
                $U.Bar.IsIndeterminate = $false
                if ($code -ne 0 -and -not $U.Launched) {
                    if ($U.Status.Text -ne "문제가 생겼어요") { & $U.SetStatus "문제가 생겼어요" "설정 → 기록 보기에서 자세한 내용을 볼 수 있어요." "#F27474" }
                    $U.BtnPlay.Content = "다시 시도"
                } elseif (-not $U.Launched -and $U.Mode -eq "play" -and $U.Status.Text -notlike "이미*") {
                    & $U.SetStatus "준비 끝" "" "#56D364"
                }
                if ($code -eq 0) { $U.BtnPlay.Content = "플레이" }
            }
        }
        if ($U.Send -and $U.Send.Handle.IsCompleted) {
            $sr = [string](@(Get-BgResult $U.Send) | Select-Object -Last 1)
            $U.Send = $null
            & $U.SendDone $sr
        }
        if (-not $U.Send -and -not $U.Busy -and -not $U.Worker -and (Get-Date) -ge $U.CrashAt) {
            $U.CrashAt = (Get-Date).AddSeconds(60)
            try { & $U.AutoCrash } catch { }
        }
        if ($U.CloseAt -and (Get-Date) -ge $U.CloseAt) { $U.CloseAt = $null; $U.Win.Close() }
    })

    # ---- 버튼
    $U.TitleBar.Add_MouseLeftButtonDown({ try { $script:UI.Win.DragMove() } catch { } })
    $U.BtnMin.Add_Click({ $script:UI.Win.WindowState = "Minimized" })
    $U.BtnClose.Add_Click({ $script:UI.Win.Close() })
    $U.BtnPlay.Add_Click({ & $script:UI.StartWorker $false })
    $U.BtnRepair.Add_Click({ & $script:UI.StartWorker $true })
    $U.BtnSettings.Add_Click({ & $script:UI.ToggleSettings ($script:UI.SettingsPanel.Visibility -ne "Visible") })
    $U.BtnLog.Add_Click({
        $U = $script:UI
        $f = $U.Log
        if (-not $f -or -not (Test-Path -LiteralPath $f)) { $f = @(Get-ChildItem -LiteralPath $LogDir -Filter "launcher-*.log" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1 | ForEach-Object { $_.FullName }) | Select-Object -First 1 }
        if ($f) { Start-Process -FilePath "notepad.exe" -ArgumentList "`"$f`"" } else { & $U.SetStatus $null "아직 기록이 없어요." $null }
    })
    $U.OpenDir = {
        param([string]$sub)
        $U = $script:UI
        $gd = Get-GameDir $U.Settings
        $d = $gd
        if ($U.PackId) {
            $mc = Join-Path $gd "instances\$($U.PackId)\minecraft"
            if (Test-Path -LiteralPath $mc) { $d = $mc; if ($sub -and (Test-Path -LiteralPath (Join-Path $mc $sub))) { $d = Join-Path $mc $sub } }
        }
        if (Test-Path -LiteralPath $d) { Start-Process -FilePath "explorer.exe" -ArgumentList "`"$d`"" }
        else { & $U.SetStatus $null "아직 설치 전이에요. '플레이'를 먼저 눌러 주세요." $null }
    }
    $U.BtnOpen.Add_Click({ & $script:UI.OpenDir "" })
    $U.BtnModsDir.Add_Click({ & $script:UI.OpenDir "mods" })
    # 크래시 보고서: 게임 튕김(crash-reports), 접속 끊김(debug\disconnect-*), 자바 자체 오류(hs_err_pid*) 중 가장 최근 것
    $U.BtnCrash.Add_Click({
        $U = $script:UI
        $gd = Get-GameDir $U.Settings
        $mc = $null
        if ($U.PackId) { $mc = Join-Path $gd "instances\$($U.PackId)\minecraft" }
        if (-not $mc -or -not (Test-Path -LiteralPath $mc)) { & $U.SetStatus $null "아직 설치 전이에요. '플레이'를 먼저 눌러 주세요." $null; return }
        $found = Find-CrashReports $mc $true
        if ($found.Count -eq 0) {
            $d = Join-Path $mc "crash-reports"; if (-not (Test-Path -LiteralPath $d)) { $d = $mc }
            Start-Process -FilePath "explorer.exe" -ArgumentList "`"$d`""
            & $U.SetStatus "크래시 보고서가 없어요" "아직 튕기거나 끊긴 기록이 없어요. 문제가 있었다면 열린 폴더의 logs\latest.log를 보내 주세요." $null
            return
        }
        $pick = @($found | Sort-Object { $_.File.LastWriteTime } -Descending)[0]
        $path = $pick.File.FullName
        $when = $pick.File.LastWriteTime.ToString("M월 d일 HH:mm")
        $copied = $false
        try {
            $text = [IO.File]::ReadAllText($path)
            for ($i = 0; $i -lt 3 -and -not $copied; $i++) {
                try { [System.Windows.Clipboard]::SetText($text); $copied = $true } catch { Start-Sleep -Milliseconds 150 }
            }
        } catch { }
        try { Start-Process -FilePath "notepad.exe" -ArgumentList "`"$path`"" } catch { }
        if ($copied) {
            & $U.SetStatus "최근 보고서를 복사했어요" "$($pick.Kind) · $when · $($pick.File.Name)`n운영진에게 보낼 때 Ctrl+V로 붙여 넣으면 돼요." "#56D364"
        } else {
            & $U.SetStatus "보고서를 열었어요" "$($pick.Kind) · $when · $($pick.File.Name)`n복사가 안 돼서 메모장으로 열었어요. 이 파일을 운영진에게 보내 주세요." $null
        }
    })

    # ---- 크래시 보고서 보내기 (게임 튕김은 자동, 버튼으로는 가장 최근 것 하나를 직접)
    $U.InstanceDir = {
        $U = $script:UI
        if (-not $U.PackId) { return $null }
        $mc = Join-Path (Get-GameDir $U.Settings) "instances\$($U.PackId)\minecraft"
        if (Test-Path -LiteralPath $mc) { return $mc }
        return $null
    }
    $U.StartSend = {
        param($item, [bool]$auto)
        $U = $script:UI
        $id = Get-CrashId $item.File
        try { $bytes = Get-ReportBytes $item.File.FullName } catch {
            if (-not $auto) { & $U.SetStatus "보고서를 읽지 못했어요" $_.Exception.Message "#F27474" }
            $U.SendTry[$id] = 99
            return
        }
        if ($bytes.Length -eq 0) { Add-CrashSent @($id); if (-not $auto) { & $U.SetStatus "보고서가 비어 있어요" "보낼 내용이 없어요." $null }; return }
        $U.SendItem = $item; $U.SendAuto = $auto
        $U.Send = Start-Bg $BgCrashSend @($U.CrashUrl, $UserAgent, $CrashKey, $bytes, $item.Kind, $item.File.Name, $U.PackVer, $auto)
        if (-not $auto) { & $U.SetStatus "보고서를 보내는 중이에요" "$($item.Kind) · $($item.File.Name)" $null }
    }
    $U.SendDone = {
        param([string]$res)
        $U = $script:UI
        $item = $U.SendItem; $auto = $U.SendAuto; $U.SendItem = $null
        if (-not $item) { return }
        $id = Get-CrashId $item.File
        $when = $item.File.LastWriteTime.ToString("M월 d일 HH:mm")
        $code = 0; [void][int]::TryParse(($res -split ' ', 2)[0], [ref]$code)
        $show = -not $U.Busy -and -not $U.Worker
        if ($code -eq 200) {
            Add-CrashSent @($id)
            if ($res -match ' dup$') {
                if (-not $auto) { & $U.SetStatus "이미 보낸 보고서예요" "$($item.Kind) · $when · 운영진이 이미 받았어요." "#56D364" }
            } elseif ($auto) {
                if ($show) { & $U.SetStatus "튕긴 기록을 운영진에게 자동으로 보냈어요" "$($item.Kind) · $when`n컴퓨터 사용자 이름 같은 정보는 지우고 보냈어요." "#56D364" }
            } else {
                & $U.SetStatus "보고서를 운영진에게 보냈어요" "$($item.Kind) · $when`n컴퓨터 사용자 이름 같은 정보는 지우고 보냈어요." "#56D364"
            }
        } elseif ($code -ge 400 -and $code -lt 500) {
            Add-CrashSent @($id)   # 받는 곳이 거절한 건 다시 보내지 않음
            $why = if ($code -eq 429) { "오늘 보낼 수 있는 양을 넘었어요. 내일 다시 보내거나 '크래시 보고서'로 복사해 전해 주세요." }
                   elseif ($code -eq 413) { "보고서가 너무 커요. '크래시 보고서'로 복사해 전해 주세요." }
                   else { "받는 곳이 거절했어요 ($code). '크래시 보고서'로 복사해 전해 주세요." }
            if (-not $auto -or $show) { & $U.SetStatus $(if ($auto) { "튕긴 기록을 보내지 못했어요" } else { "보고서를 보내지 못했어요" }) $why "#F2C14E" }
        } else {
            $n = 1; if ($U.SendTry.ContainsKey($id)) { $n = [int]$U.SendTry[$id] + 1 }
            $U.SendTry[$id] = $n   # 인터넷 문제는 이 창을 켜 둔 동안 3번까지 다시 해 봄
            if (-not $auto) { & $U.SetStatus "보고서를 보내지 못했어요" "인터넷 연결을 확인하고 잠시 뒤 다시 눌러 주세요." "#F2C14E" }
        }
    }
    $U.AutoCrash = {
        $U = $script:UI
        if (-not $U.CrashUrl) { return }
        $mc = & $U.InstanceDir
        if (-not $mc) { return }
        $found = Find-CrashReports $mc $false
        $first = -not (Test-Path -LiteralPath $CrashSentPath)
        $sent = Read-CrashSent
        $now = Get-Date
        if ($first) {
            # 이 기능이 처음 켜질 때: 하루 넘은 옛 기록은 보내지 않음
            $old = @($found | Where-Object { $_.File.LastWriteTime -lt $now.AddDays(-1) } | ForEach-Object { Get-CrashId $_.File })
            Add-CrashSent (@("#") + $old)
            $sent = Read-CrashSent
        }
        $cand = @($found | Where-Object {
            $id = Get-CrashId $_.File
            -not $sent.Contains($id) -and (-not $U.SendTry.ContainsKey($id) -or [int]$U.SendTry[$id] -lt 3) -and
            $_.File.LastWriteTime -ge $now.AddDays(-3) -and $_.File.LastWriteTime -le $now.AddSeconds(-20)
        } | Sort-Object { $_.File.LastWriteTime } -Descending)
        if ($cand.Count -gt 0) { & $U.StartSend $cand[0] $true }
    }
    $U.BtnSend.Add_Click({
        $U = $script:UI
        if ($U.Send) { & $U.SetStatus "보고서를 보내는 중이에요" "잠시만 기다려 주세요." $null; return }
        if (-not $U.CrashUrl) { & $U.SetStatus "지금은 보고서를 보낼 수 없어요" "'크래시 보고서'를 눌러 복사한 뒤 운영진에게 전해 주세요." $null; return }
        $mc = & $U.InstanceDir
        if (-not $mc) { & $U.SetStatus $null "아직 설치 전이에요. '플레이'를 먼저 눌러 주세요." $null; return }
        $found = Find-CrashReports $mc $true
        if ($found.Count -eq 0) { & $U.SetStatus "보낼 보고서가 없어요" "아직 튕기거나 끊긴 기록이 없어요." $null; return }
        $pick = @($found | Sort-Object { $_.File.LastWriteTime } -Descending)[0]
        $when = $pick.File.LastWriteTime.ToString("M월 d일 HH:mm")
        $ok = [System.Windows.MessageBox]::Show("가장 최근 보고서를 운영진에게 보낼까요?`n`n$($pick.Kind) · $when`n$($pick.File.Name)`n`n컴퓨터 사용자 이름 같은 개인 정보는 지우고 보내요.", "보고서 보내기", "YesNo", "Question")
        if ([string]$ok -ne "Yes") { return }
        & $U.StartSend $pick $false
    })

    $U.BtnMove.Add_Click({
        $U = $script:UI
        if ($U.Busy) { return }
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = "게임 파일을 둘 폴더를 고르세요. 고른 폴더 안에 'mc-modpacks-game' 폴더가 생겨요. (영문 경로, 빈 공간 6GB 이상)"
        $dlg.ShowNewFolderButton = $true
        if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        $old = Get-GameDir $U.Settings
        try {
            $sel = [string]$dlg.SelectedPath
            if (-not $sel -or -not $sel.Trim() -or -not [IO.Path]::IsPathRooted($sel) -or -not [IO.Directory]::Exists($sel)) { throw "'내 PC'나 '라이브러리' 같은 특수 항목은 고를 수 없어요. 실제 폴더(예: C:\Games)를 골라 주세요." }
            $target = [IO.Path]::GetFullPath((Join-Path $sel "mc-modpacks-game"))
            if (-not (Test-AsciiPath $target)) { throw "한글이나 특수 문자가 들어간 경로는 마인크래프트가 못 여는 경우가 있어요. 영문 경로를 골라 주세요." }
            foreach ($bad in @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
                if ($bad -and $target.StartsWith($bad.TrimEnd('\') + "\", [StringComparison]::OrdinalIgnoreCase)) { throw "윈도우나 Program Files 폴더 안에는 둘 수 없어요." }
            }
            $o = $old.TrimEnd('\') + "\"; $t = $target.TrimEnd('\') + "\"
            if ($t -ieq $o) { return }
            if ($t.StartsWith($o, [StringComparison]::OrdinalIgnoreCase) -or $o.StartsWith($t, [StringComparison]::OrdinalIgnoreCase)) { throw "지금 위치의 안쪽이나 바깥쪽 폴더는 고를 수 없어요." }
            if ((Test-Path -LiteralPath $target) -and @(Get-ChildItem -LiteralPath $target -Force).Count -gt 0) { throw "고른 곳에 이미 'mc-modpacks-game' 폴더가 있어요. 다른 곳을 골라 주세요." }
            $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($target))
            if ($drive.AvailableFreeSpace -lt 6GB) { throw "그 드라이브의 빈 공간이 6GB 보다 적어요." }
            New-Item -ItemType Directory -Force -Path $target | Out-Null
            $probe = Join-Path $target ".write-test"
            [IO.File]::WriteAllText($probe, "ok"); Remove-Item -LiteralPath $probe -Force
        } catch {
            & $U.SetStatus "그 위치는 쓸 수 없어요" $_.Exception.Message "#F27474"
            return
        }
        if (-not (Test-Path -LiteralPath (Join-Path $old "prismlauncher.exe"))) {
            # 아직 설치 전이면 위치만 바꿈
            $U.Settings.gameDir = $target
            Save-Settings $U.Settings
            & $U.ShowPath
            & $U.SetStatus "설치 위치를 정했어요" $target "#56D364"
            return
        }
        $running = @(Get-Process -Name prismlauncher, javaw, java -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -and $_.Path.StartsWith($o, [StringComparison]::OrdinalIgnoreCase) } catch { $false } })
        if ($running.Count -gt 0) {
            Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
            & $U.SetStatus "게임이 켜져 있어서 옮길 수 없어요" "게임과 런처를 끄고 다시 눌러 주세요." "#F2C14E"
            return
        }
        $ok = [System.Windows.MessageBox]::Show("지금 설치된 게임 파일을 새 위치로 옮길까요?`n다시 받지 않아도 돼요. 몇 분 걸릴 수 있어요.`n`n$old`n→ $target", "설치 위치 바꾸기", "YesNo", "Question")
        if ($ok -ne "Yes") { Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue; return }
        $U.MoveTarget = $target
        & $U.SetBusy $true
        $U.Bar.IsIndeterminate = $true
        & $U.SetStatus "게임 파일을 옮기는 중…" "창을 닫지 말고 기다려 주세요." $null
        $U.Move = Start-Bg $BgMove @($old, $target)
    })

    $win.Add_Closing({
        param($sender, $e)
        $U = $script:UI
        if ($U.Move) { $e.Cancel = $true; & $U.SetStatus $null "파일을 옮기는 중이라 닫을 수 없어요. 끝날 때까지 기다려 주세요." "#F2C14E"; return }
        if ($U.Worker -and -not $U.Worker.HasExited -and -not $U.Launched) {
            $a = [System.Windows.MessageBox]::Show("아직 준비 중이에요. 그만두고 닫을까요?", "모드 서버 실행기", "YesNo", "Question")
            if ($a -ne "Yes") { $e.Cancel = $true; return }
            # 이 창이 띄운 설치 작업(과 그 작업이 다시 띄운 것)만 끝냄
            try { Start-Process -FilePath "taskkill.exe" -ArgumentList "/T /F /PID $($U.Worker.Id)" -WindowStyle Hidden -Wait } catch { }
        }
        if ($U.SettingsPanel.Visibility -eq "Visible") { try { & $U.ApplySettings } catch { } }
    })

    if ($Setup) { & $U.ToggleSettings $true }
    $timer.Start()
    try { [void]$win.ShowDialog() } finally {
        $timer.Stop()
        foreach ($j in @($U.Fetch, $U.Ping)) { if ($j) { try { $j.PS.Stop(); $j.PS.Dispose() } catch { } } }
        $env:MC_GUI_LOG = $null
        try { $guiMutex.ReleaseMutex() } catch { }
        $guiMutex.Dispose()
        if ($script:RelaunchGui) {
            $argStr = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$SelfPath`" -Gui -NoSelfUpdate -Parallel $Parallel -PrismVersion $PrismVersion"
            if ($U.BaseUrl) { $argStr += " -Source `"$($U.BaseUrl)`"" }
            try { Start-Process -FilePath (Join-Path $PSHOME "powershell.exe") -ArgumentList $argStr -WindowStyle Hidden | Out-Null } catch { }
        }
    }
}

# 창 화면으로 켤지 정하기: 설치 작업용(-Worker)이나 시험용 옵션이 없으면 창 화면
$wantGui = -not ($Worker -or $NoGui -or $NoLaunch -or $NoSetup)
if ($wantGui -and -not $Gui) {
    # 검은 창 없이 다시 켜서 창 화면만 보이게 함
    $argStr = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$SelfPath`" -Gui -Parallel $Parallel -PrismVersion $PrismVersion"
    if ($Source) { $argStr += " -Source `"$Source`"" }
    if ($Setup) { $argStr += " -Setup" }
    if ($NoSelfUpdate) { $argStr += " -NoSelfUpdate" }
    try {
        Start-Process -FilePath (Join-Path $PSHOME "powershell.exe") -ArgumentList $argStr -WindowStyle Hidden | Out-Null
        exit 0
    } catch { $Gui = $true }
}
if ($wantGui) {
    $guiFailed = $null
    try { Show-Launcher } catch { $guiFailed = $_.Exception.Message }
    if (-not $guiFailed) { exit 0 }
    # 창 화면을 못 띄우는 PC: 예전 방식(검은 창)으로 계속 진행
    try { [void][System.Windows.Forms.MessageBox]::Show("실행기 화면을 띄우지 못해 기본 방식으로 켭니다.`n($guiFailed)", "모드 서버 실행기") } catch { }
}

# ---------------------------------------------------------------- 1. 어느 팩인지 정하기
Write-Gui "@@PHASE 1 팩 정보를 확인하는 중…"
New-Item -ItemType Directory -Force -Path $Root | Out-Null
$here = $ScriptDir.TrimEnd('\')
$packsRoot = [IO.Path]::GetFullPath((Join-Path $Root "packs")).TrimEnd('\')
$fromInstalled = $here.StartsWith($packsRoot + "\", [StringComparison]::OrdinalIgnoreCase)

# 팩을 받아 올 인터넷 주소: play.bat 이 넘겨 준 값, 없으면 설치된 팩 폴더의 source.txt
$srcLine = $Source
if (-not $srcLine) { $srcLine = Read-FirstLine (Join-Path $here "source.txt") }
$BaseUrl = ""
if ($srcLine) { $BaseUrl = ConvertTo-RawBase $srcLine }
$FetchBase = $BaseUrl   # 실제로 받을 때 쓰는 주소 (최신 커밋 주소). 저장·전달은 $BaseUrl 그대로
if ($BaseUrl) { $FetchBase = Get-PinnedBase $BaseUrl }
$Manifest = $null
if ($BaseUrl) {
    try {
        # 뒤에 붙인 t= 는 오래된 사본을 덜 받게 하려는 것 (GitHub 이 몇 분 동안 예전 파일을 줄 수 있음)
        $Manifest = (Get-RemoteText "$FetchBase/pack.json?t=$([DateTime]::UtcNow.Ticks)") | ConvertFrom-Json
        if ([string]$Manifest.formatVersion -ne "1") { throw "모르는 팩 정보 형식입니다 (formatVersion $($Manifest.formatVersion))" }
        if (-not $Manifest.packId -or -not $Manifest.mrpackSha512) { throw "팩 정보에 packId 나 mrpackSha512 가 없습니다" }
    } catch {
        Write-Warning "인터넷에서 팩 정보를 받지 못했습니다. 받아 둔 팩으로 켭니다. ($($_.Exception.Message))"
        $Manifest = $null
    }
}

if ($Manifest) {
    $PackId = ([string]$Manifest.packId).Trim()
} elseif ($fromInstalled) {
    $PackId = Split-Path $here -Leaf
} else {
    $PackId = Read-FirstLine (Join-Path $here "pack-id.txt")
    if (-not $PackId -and $BaseUrl -and (Test-Path $packsRoot)) {
        # 인터넷이 안 될 때: 같은 주소로 받아 둔 팩을 찾음
        foreach ($d in @(Get-ChildItem -Path $packsRoot -Directory)) {
            if ((Read-FirstLine (Join-Path $d.FullName "source.txt")) -eq $BaseUrl) { $PackId = $d.Name; break }
        }
    }
    if (-not $PackId) { $PackId = "default-pack" }
}
if (-not $PackId -or $PackId -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$') {
    throw "팩 id가 이상합니다 (영문·숫자·.-_ 만, 40자 이하): $PackId"
}
$PackDir    = Join-Path $packsRoot $PackId
$StateDir   = Join-Path $PackDir "state"
$PackCopy   = Join-Path $PackDir "pack.mrpack"
$ServerCopy = Join-Path $PackDir "server.txt"
$installedPs1 = Join-Path $PackDir "play.ps1"
New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

# 같은 팩을 두 번 눌러도 동시에 돌지 않게 함
$script:Mutex = New-Object System.Threading.Mutex($false, "Local\mc-modpacks-$PackId")
$haveLock = $false
try { $haveLock = $script:Mutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $haveLock = $true }   # 예전 실행기가 강제로 꺼진 경우
if (-not $haveLock) {
    $script:Mutex = $null
    Write-Step "이미 실행기가 돌고 있어서 끝냅니다."
    Write-Gui "@@BUSY"
    return
}

$gotRemotePack = $false
if ($Manifest) {
    # ---- 실행기 새 버전이 있으면 받아서 그걸로 다시 시작
    $selfPath = [IO.Path]::GetFullPath($PSCommandPath)
    $selfIsInstalled = ($selfPath -ieq [IO.Path]::GetFullPath($installedPs1))
    $wantLauncher = ([string]$Manifest.launcherSha512).Trim().ToLowerInvariant()
    $restart = $false
    if ($wantLauncher -and -not $NoSelfUpdate -and (Get-Sha $selfPath "SHA512") -ne $wantLauncher) {
        try {
            $lName = [string]$Manifest.launcher
            if (-not $lName) { $lName = "play.ps1" }
            Save-One (Resolve-PackUrl $FetchBase $lName) $installedPs1 $wantLauncher
            $restart = $true
        } catch {
            Write-Warning "실행기 새 버전을 아직 받지 못해 지금 실행기로 계속합니다. ($($_.Exception.Message))"
        }
    }
    if ($restart) {
        Write-Step "실행기를 새 버전으로 바꿨습니다. 새 실행기로 다시 시작합니다."
        $argv = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $installedPs1, "-NoSelfUpdate",
                  "-Source", $BaseUrl, "-Parallel", [string]$Parallel, "-PrismVersion", $PrismVersion)
        if ($NoLaunch) { $argv += "-NoLaunch" }
        if ($Repair)   { $argv += "-Repair" }
        if ($Setup)    { $argv += "-Setup" }
        if ($NoSetup)  { $argv += "-NoSetup" }
        if ($Worker)   { $argv += "-Worker" }
        if ($NoGui)    { $argv += "-NoGui" }
        $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose(); $script:Mutex = $null
        & (Join-Path $PSHOME "powershell.exe") @argv
        exit $LASTEXITCODE
    }
    if (-not $selfIsInstalled -and (-not (Test-Path $installedPs1) -or (Get-Sha $installedPs1 "SHA512") -ne (Get-Sha $selfPath "SHA512"))) {
        Copy-Item -LiteralPath $selfPath -Destination $installedPs1 -Force
    }

    # ---- 실행기 아이콘: 팩 정보에 있고 해시가 다를 때만 받음 (실패해도 계속)
    $wantIcon = ([string]$Manifest.iconSha512).Trim().ToLowerInvariant()
    if ($wantIcon -and [string]$Manifest.icon -and (-not (Test-Path -LiteralPath $IconPath) -or (Get-Sha $IconPath "SHA512") -ne $wantIcon)) {
        try { Save-One (Resolve-PackUrl $FetchBase ([string]$Manifest.icon)) $IconPath $wantIcon }
        catch { Write-Warning "실행기 아이콘을 받지 못했습니다. ($($_.Exception.Message))" }
    }

    # ---- 팩 파일: 해시가 다를 때만 받음
    $wantPack = ([string]$Manifest.mrpackSha512).Trim().ToLowerInvariant()
    $havePack = ""
    if (Test-Path $PackCopy) { $havePack = Get-Sha $PackCopy "SHA512" }
    if ($havePack -eq $wantPack) {
        $gotRemotePack = $true
    } else {
        try {
            $mName = [string]$Manifest.mrpack
            if (-not $mName) { $mName = "pack.mrpack" }
            Write-Step "새 팩을 받는 중: $($Manifest.version)"
            Save-One (Resolve-PackUrl $FetchBase $mName) $PackCopy $wantPack
            $gotRemotePack = $true
        } catch {
            Write-Warning "새 팩을 받지 못했습니다. 몇 분 뒤 다시 켜면 받습니다. ($($_.Exception.Message))"
        }
    }

    # ---- 서버 주소, 다음 실행 때 쓸 팩 주소
    if ($Manifest.PSObject.Properties.Name -contains "server") {
        $srv = ([string]$Manifest.server).Trim()
        if (-not $srv -or $srv -match '^[A-Za-z0-9.\-]+(:\d{1,5})?$') { Write-TextIfChanged $ServerCopy "$srv`r`n" }
        else { Write-Warning "팩 정보의 서버 주소 형식이 이상해서 쓰지 않습니다: $srv" }
    }
    Write-TextIfChanged (Join-Path $PackDir "source.txt") "$BaseUrl`r`n"
}

if (-not $gotRemotePack -and -not $fromInstalled) {
    # 친구가 받은 폴더에서 실행: 그 폴더의 최신 .mrpack, server.txt, 실행기를 팩 폴더로 복사
    $packs = @(Get-ChildItem -Path $here -Filter *.mrpack -File | Sort-Object LastWriteTime -Descending)
    if ($packs.Count -gt 0) {
        Copy-Item -Path $packs[0].FullName -Destination $PackCopy -Force
        foreach ($f in @("server.txt", "play.ps1", "play.bat")) {
            $src = Join-Path $here $f
            if (Test-Path $src) { Copy-Item -Path $src -Destination (Join-Path $PackDir $f) -Force }
        }
        Write-Step "팩 파일: $($packs[0].Name) (팩 id: $PackId)"
    } elseif (-not $BaseUrl) {
        throw "이 폴더에 .mrpack 파일이 없습니다. 받은 파일을 play.bat 과 같은 폴더에 두세요."
    }
}
if (-not (Test-Path $PackCopy)) {
    if ($BaseUrl) { throw "인터넷에서 팩을 받지 못했고, 받아 둔 팩도 없습니다. 인터넷 연결을 확인하고 몇 분 뒤 다시 실행하세요." }
    throw "팩 파일이 없습니다. 받은 폴더의 play.bat 을 먼저 실행하세요."
}

# ---------------------------------------------------------------- 1-1. 처음 설정 (처음 한 번, 또는 -Setup)
$mem = Get-MemInfo
$totalGB = $mem.TotalGB; $recMb = $mem.RecMb; $maxAllowMb = $mem.MaxMb
$stRead = Read-Settings $mem
$Settings = $stRead.Values
$haveSettings = $stRead.Found
# 예전 실행기가 팩 폴더에 둔 설정이 있으면 이어서 씀
$oldSettings = Join-Path $StateDir "settings.json"
if (-not $haveSettings -and (Test-Path -LiteralPath $oldSettings)) {
    try {
        $o = [IO.File]::ReadAllText($oldSettings) | ConvertFrom-Json
        if ($o.memoryMb) { $Settings.memoryMb = [math]::Max(2048, [math]::Min($maxAllowMb, [int]$o.memoryMb)) }
        if ($null -ne $o.shortcut) { $Settings.shortcut = [bool]$o.shortcut }
        if ($null -ne $o.autoJoin) { $Settings.autoJoin = [bool]$o.autoJoin }
        $haveSettings = $true
        Save-Settings $Settings
    } catch { }
}
$PrismHome = Get-GameDir $Settings

if ((-not $haveSettings -or $Setup) -and -not $NoSetup -and -not $Worker) {
    $shown = $false
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        [System.Windows.Forms.Application]::EnableVisualStyles()
        $form = New-Object System.Windows.Forms.Form
        $form.Text = "모드 서버 처음 설정"
        $form.StartPosition = "CenterScreen"
        $form.FormBorderStyle = "FixedDialog"
        $form.MaximizeBox = $false; $form.MinimizeBox = $false
        $form.TopMost = $true
        $form.ClientSize = New-Object System.Drawing.Size(440, 300)
        $form.Font = New-Object System.Drawing.Font("Malgun Gothic", 9)

        $y = 14
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = "추천값이 채워져 있어요. 그대로 쓰려면 엔터를 누르세요."
        $lbl.SetBounds(16, $y, 410, 20); $form.Controls.Add($lbl); $y += 34

        $lblMem = New-Object System.Windows.Forms.Label
        $lblMem.Text = "게임 메모리 (MB)   PC 메모리 $totalGB GB, 추천 $recMb"
        $lblMem.SetBounds(16, $y + 3, 290, 20); $form.Controls.Add($lblMem)
        $num = New-Object System.Windows.Forms.NumericUpDown
        $num.Minimum = 2048; $num.Maximum = $maxAllowMb; $num.Increment = 512
        $num.Value = $Settings.memoryMb
        $num.SetBounds(312, $y, 110, 24); $form.Controls.Add($num); $y += 36

        $chkSc = New-Object System.Windows.Forms.CheckBox
        $chkSc.Text = "바탕화면에 바로가기 만들기 (다음부터 이걸 누르면 켜짐)"
        $chkSc.Checked = $Settings.shortcut
        $chkSc.SetBounds(16, $y, 410, 22); $form.Controls.Add($chkSc); $y += 28

        $chkJoin = New-Object System.Windows.Forms.CheckBox
        $chkJoin.Text = "게임이 켜지면 서버에 바로 들어가기"
        $chkJoin.Checked = $Settings.autoJoin
        $chkJoin.SetBounds(16, $y, 410, 22); $form.Controls.Add($chkJoin); $y += 34

        $info = New-Object System.Windows.Forms.Label
        $info.Text = "설치 위치: $Root`r`n(공식 런처·다른 모드 서버와 섞이지 않는 전용 폴더)`r`n`r`n처음 켜면 Prism 첫 화면에서 언어를 고르고, 마이크로소프트 계정으로 한 번 로그인하면 돼요."
        $info.SetBounds(16, $y, 410, 84); $form.Controls.Add($info)

        $ok = New-Object System.Windows.Forms.Button
        $ok.Text = "확인"; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $ok.SetBounds(256, 258, 80, 28); $form.Controls.Add($ok)
        $cancel = New-Object System.Windows.Forms.Button
        $cancel.Text = "그만두기"; $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $cancel.SetBounds(342, 258, 80, 28); $form.Controls.Add($cancel)
        $form.AcceptButton = $ok; $form.CancelButton = $cancel
        $form.Add_Shown({ $ok.Focus() })

        $res = $form.ShowDialog()
        $shown = $true
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) {
            Write-Step "설정 창을 닫아서 끝냅니다. 다시 하려면 play.bat 을 실행하세요."
            $script:Mutex.ReleaseMutex()
            return
        }
        $Settings.memoryMb = [int]$num.Value
        $Settings.shortcut = $chkSc.Checked
        $Settings.autoJoin = $chkJoin.Checked
        $form.Dispose()
    } catch {
        Write-Warning "설정 창을 띄우지 못해 추천값으로 계속합니다. ($($_.Exception.Message))"
    }
    Save-Settings $Settings
    if ($shown) { Write-Step "설정: 메모리 $($Settings.memoryMb) MB, 바로가기 $($Settings.shortcut), 자동 접속 $($Settings.autoJoin)" }
}

# ---------------------------------------------------------------- 2. Prism Launcher (공식 휴대용판, 모든 팩이 같이 씀)
Write-Gui "@@PHASE 2 런처를 준비하는 중…"
New-Item -ItemType Directory -Force -Path (Split-Path $PrismHome -Parent) | Out-Null
$prismExe = Join-Path $PrismHome "prismlauncher.exe"
if (-not (Test-Path $prismExe)) {
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    if ($arch -eq "ARM64") { $asset = "PrismLauncher-Windows-MSVC-arm64-Portable-$PrismVersion.zip" }
    else                    { $asset = "PrismLauncher-Windows-MinGW-w64-Portable-$PrismVersion.zip" }
    $url = "https://github.com/PrismLauncher/PrismLauncher/releases/download/$PrismVersion/$asset"
    Write-Step "Prism Launcher $PrismVersion 내려받는 중 (처음 한 번)"
    $zipPath = Join-Path $Root $asset
    Save-One $url $zipPath ""
    # 설치 위치가 다른 드라이브여도 옮길 수 있게 압축은 설치 위치 안에서 풂
    New-Item -ItemType Directory -Force -Path $PrismHome | Out-Null
    $tmpDir = Join-Path $PrismHome ".unpack"
    if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
    [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $tmpDir)
    $found = Get-ChildItem -Path $tmpDir -Filter prismlauncher.exe -File -Recurse | Select-Object -First 1
    if (-not $found) { throw "받은 Prism Launcher 압축 파일에 prismlauncher.exe 가 없습니다." }
    New-Item -ItemType Directory -Force -Path $PrismHome | Out-Null
    Get-ChildItem -Path $found.DirectoryName -Force | ForEach-Object { Move-Item -Path $_.FullName -Destination $PrismHome -Force }
    Remove-Item $tmpDir -Recurse -Force
    Remove-Item $zipPath -Force
    if (-not (Test-Path $prismExe)) { throw "Prism Launcher 를 풀지 못했습니다." }
}
# portable.txt 가 있으면 Prism 이 모든 데이터를 이 폴더 안에 둠 (공식 런처·다른 런처와 따로)
$portable = Join-Path $PrismHome "portable.txt"
if (-not (Test-Path $portable)) { [IO.File]::WriteAllText($portable, "", $Utf8NoBom) }
# Prism 첫 설정 화면을 줄임: 한국어, 자바 자동 받기, 테마를 미리 정해 두면 로그인 화면만 남음 (친구가 바꾼 값은 그대로 둠)
$prismCfg = Join-Path $PrismHome "prismlauncher.cfg"
$prismWant = [ordered]@{ Language = "ko"; AutomaticJavaDownload = "true"; AutomaticJavaSwitch = "true"
                         UserAskedAboutAutomaticJavaDownload = "true"; ApplicationTheme = "dark"; IconTheme = "flat_white" }
try {
    if (-not (Test-Path -LiteralPath $prismCfg)) {
        $lines = @("[General]") + @($prismWant.Keys | ForEach-Object { "$_=$($prismWant[$_])" })
        [IO.File]::WriteAllText($prismCfg, ($lines -join "`r`n") + "`r`n", $Utf8NoBom)
    } else {
        $cfgText = [IO.File]::ReadAllText($prismCfg)
        $missing = @($prismWant.Keys | Where-Object { $cfgText -notmatch ("(?m)^" + [regex]::Escape($_) + "=") })
        if ($missing.Count -gt 0) {
            $add = (@($missing | ForEach-Object { "$_=$($prismWant[$_])" }) -join "`r`n")
            $rx = New-Object System.Text.RegularExpressions.Regex('(?m)^\[General\]\r?$')
            if ($rx.IsMatch($cfgText)) { $cfgText = $rx.Replace($cfgText, "[General]`r`n$add`r", 1) }
            else { $cfgText = "[General]`r`n$add`r`n" + $cfgText }
            [IO.File]::WriteAllText($prismCfg, $cfgText, $Utf8NoBom)
        }
    }
} catch { Write-Warning "런처 기본 설정을 쓰지 못했습니다: $($_.Exception.Message)" }
$InstDir = Join-Path $PrismHome "instances\$PackId"
$GameDir = Join-Path $InstDir "minecraft"

# ---------------------------------------------------------------- 3. 팩 읽기
$packHash = Get-Sha $PackCopy "SHA256"
$lastHashFile = Join-Path $StateDir "pack.sha256"
$lastHash = if (Test-Path $lastHashFile) { ([IO.File]::ReadAllText($lastHashFile)).Trim() } else { "" }
$packChanged = ($packHash -ne $lastHash) -or -not (Test-Path $GameDir)
$fullCheck = $packChanged -or $Repair

$zip = [IO.Compression.ZipFile]::OpenRead($PackCopy)
try {
    $indexText = Read-ZipText $zip "modrinth.index.json"
    if (-not $indexText) { throw "팩 파일 안에 modrinth.index.json 이 없습니다. 올바른 .mrpack 인지 확인하세요." }
    $index = $indexText | ConvertFrom-Json
    $mcVer = [string]$index.dependencies.minecraft
    $loaderVer = [string]$index.dependencies.'fabric-loader'
    if (-not $mcVer -or -not $loaderVer) { throw "팩에 마인크래프트 또는 Fabric 버전 정보가 없습니다." }
    $packName = [string]$index.name
    if (-not $packName) { $packName = $PackId }
    $packName = ($packName -replace '[\r\n=\[\]]', ' ').Trim()
    Write-Step "팩: $packName $($index.versionId) / 마인크래프트 $mcVer / Fabric $loaderVer"
    $modCount = @($index.files | Where-Object { ([string]$_.path) -like "mods/*" -and -not ($_.env -and [string]$_.env.client -eq "unsupported") }).Count
    $info = [ordered]@{ packId = $PackId; name = $packName; version = [string]$index.versionId; minecraft = $mcVer
                        loader = $loaderVer; mods = $modCount; server = (Read-FirstLine $ServerCopy) }
    Write-Gui ("@@INFO " + ($info | ConvertTo-Json -Compress))
    try { [IO.File]::WriteAllText((Join-Path $Root "last-pack.json"), ($info | ConvertTo-Json), $Utf8NoBom) } catch { }

    # ------------------------------------------------------------ 4. 인스턴스 설정
    New-Item -ItemType Directory -Force -Path $GameDir | Out-Null
    $cfgPath = Join-Path $InstDir "instance.cfg"
    $maxMb = [int]$Settings.memoryMb
    if (-not (Test-Path $cfgPath)) {
        $cfg = "[General]`r`nConfigVersion=1.2`r`nInstanceType=OneSix`r`nname=$packName`r`niconKey=default`r`nOverrideMemory=true`r`nMinMemAlloc=1024`r`nMaxMemAlloc=$maxMb`r`n"
        [IO.File]::WriteAllText($cfgPath, $cfg, $Utf8NoBom)
        Write-Step "게임 메모리: $maxMb MB"
    } else {
        # 설정 창에서 고른 메모리를 반영 (다른 줄은 Prism 이 쓴 그대로 둠)
        $cfgOld = [IO.File]::ReadAllText($cfgPath)
        $cfgNew = $cfgOld
        foreach ($kv in @(@("OverrideMemory", "true"), @("MaxMemAlloc", [string]$maxMb), @("name", $packName))) {
            $pat = "(?m)^" + $kv[0] + "=[^\r\n]*"
            $val = $kv[0] + "=" + $kv[1]
            if ($cfgNew -match $pat) { $cfgNew = [regex]::Replace($cfgNew, $pat, { param($m) $val }) }
            else { $cfgNew = $cfgNew.TrimEnd("`r", "`n") + "`r`n" + $val + "`r`n" }
        }
        if ($cfgNew -ne $cfgOld) { [IO.File]::WriteAllText($cfgPath, $cfgNew, $Utf8NoBom); Write-Step "게임 설정: 메모리 $maxMb MB, 이름 $packName" }
    }
    # 버전이 바뀌었을 때만 다시 씀 (Prism 이 자동으로 붙인 구성요소를 매번 지우지 않도록)
    $mmcPath = Join-Path $InstDir "mmc-pack.json"
    $needWrite = $true
    if (Test-Path $mmcPath) {
        try {
            $cur = [IO.File]::ReadAllText($mmcPath) | ConvertFrom-Json
            $curMc = (@($cur.components | Where-Object { $_.uid -eq "net.minecraft" }) | Select-Object -First 1).version
            $curLd = (@($cur.components | Where-Object { $_.uid -eq "net.fabricmc.fabric-loader" }) | Select-Object -First 1).version
            if ($curMc -eq $mcVer -and $curLd -eq $loaderVer) { $needWrite = $false }
        } catch { }
    }
    if ($needWrite) {
        $pack = [ordered]@{
            components = @(
                [ordered]@{ important = $true; uid = "net.minecraft"; version = $mcVer },
                [ordered]@{ uid = "net.fabricmc.fabric-loader"; version = $loaderVer }
            )
            formatVersion = 1
        }
        [IO.File]::WriteAllText($mmcPath, ($pack | ConvertTo-Json -Depth 5), $Utf8NoBom)
    }

    # ------------------------------------------------------------ 5. 모드 맞추기
    Write-Gui "@@PHASE 3 모드를 확인하는 중…"
    $managedFile = Join-Path $StateDir "managed-files.txt"
    $oldManaged = @()
    if (Test-Path $managedFile) { $oldManaged = @([IO.File]::ReadAllLines($managedFile) | Where-Object { $_ }) }
    $newManaged = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $todo = New-Object System.Collections.ArrayList
    $kept = 0
    foreach ($f in @($index.files)) {
        $clientEnv = "required"
        if ($f.env -and $f.env.client) { $clientEnv = [string]$f.env.client }
        if ($clientEnv -eq "unsupported") { continue }
        $rel = [string]$f.path
        if (-not (Test-SafeRelPath $rel)) { Write-Warning "이상한 경로라서 건너뜀: $rel"; continue }
        $sha512 = [string]$f.hashes.sha512
        if (-not $sha512) { Write-Warning "해시가 없는 파일이라 건너뜀: $rel"; continue }
        $url = [string](@($f.downloads) | Where-Object { Test-AllowedUrl $_ } | Select-Object -First 1)
        if (-not $url) { Write-Warning "허용된 내려받기 주소가 없어 건너뜀: $rel"; continue }
        $dest = Join-Path $GameDir ($rel -replace '/', '\')
        [void]$newManaged.Add($rel)
        $ok = $false
        if (Test-Path -LiteralPath $dest) {
            if ($fullCheck -or -not $f.fileSize) { $ok = ((Get-Sha $dest "SHA512") -eq $sha512.ToLowerInvariant()) }
            else { $ok = ((Get-Item -LiteralPath $dest).Length -eq [long]$f.fileSize) }
        }
        if ($ok) { $kept++; continue }
        [void]$todo.Add([pscustomobject]@{ Rel = $rel; Url = $url; Dest = $dest; Sha512 = $sha512 })
    }
    if ($todo.Count -gt 0) {
        Write-Step "받을 파일 $($todo.Count)개 (동시에 $Parallel 개씩)"
        Save-Many $todo
    }
    # 예전 팩에 있었지만 이번 팩에 없는 파일만 지움 (친구가 직접 넣은 파일은 건드리지 않음)
    $removed = 0
    foreach ($rel in $oldManaged) {
        if ($newManaged.Contains($rel) -or -not (Test-SafeRelPath $rel)) { continue }
        $p = Join-Path $GameDir ($rel -replace '/', '\')
        if (Test-Path -LiteralPath $p) {
            try { Remove-Item -LiteralPath $p -Force; $removed++ }
            catch { Write-Warning "게임이 켜져 있어서 지우지 못함: $rel (게임을 끄고 다시 실행하세요)" }
        }
    }
    [IO.File]::WriteAllLines($managedFile, [string[]]@($newManaged), $Utf8NoBom)
    # 중간에 끊겨 남은 임시 파일 정리 (팩 파일이 들어가는 폴더만 봄, 월드 폴더는 뒤지지 않음)
    $dirs = @{}
    foreach ($rel in $newManaged) { $dirs[(Split-Path (Join-Path $GameDir ($rel -replace '/', '\')) -Parent)] = $true }
    foreach ($d in $dirs.Keys) {
        if (Test-Path $d) { Get-ChildItem -Path $d -Filter *.part -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue }
    }
    Write-Step "모드: 새로 받음 $($todo.Count), 그대로 $kept, 정리 $removed"

    # ------------------------------------------------------------ 6. 설정 파일 (팩이 바뀌었을 때만)
    Write-Gui "@@PHASE 4 설정을 맞추는 중…"
    if ($fullCheck) {
        $copied = 0
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName -replace '\\', '/'
            $rel = $null
            if ($name.StartsWith("overrides/")) { $rel = $name.Substring(10) }
            elseif ($name.StartsWith("client-overrides/")) { $rel = $name.Substring(17) }
            if (-not $rel -or $name.EndsWith("/") -or -not (Test-SafeRelPath $rel)) { continue }
            $dest = Join-Path $GameDir ($rel -replace '/', '\')
            # options.txt 는 친구가 바꾼 키·화면 설정을 지키려고 처음 한 번만 넣음
            if ($rel -ieq "options.txt" -and (Test-Path -LiteralPath $dest)) { continue }
            New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
            $copied++
        }
        Write-Step "설정 파일 $copied 개 적용"
    }
} finally { $zip.Dispose() }

# ---------------------------------------------------------------- 6-2. 한 번만 바꾸는 게임 설정 (pack.json 의 onceOptions)
# 친구가 나중에 다시 바꾸면 그대로 두려고, 항목마다 한 번만 적용하고 state\once-options.txt 에 적어 둠
try {
    $onceList = @($Manifest.onceOptions | Where-Object { $_ -and $_.id })
    if ($onceList.Count -gt 0) {
        $onceFile = Join-Path $StateDir "once-options.txt"
        $doneIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        if (Test-Path -LiteralPath $onceFile) { foreach ($l in [IO.File]::ReadAllLines($onceFile)) { if ($l) { [void]$doneIds.Add($l.Trim()) } } }
        $optPath = Join-Path $GameDir "options.txt"
        $optLines = New-Object System.Collections.Generic.List[string]
        if (Test-Path -LiteralPath $optPath) { foreach ($l in [IO.File]::ReadAllLines($optPath, [Text.Encoding]::UTF8)) { $optLines.Add($l) } }
        $changedOpt = $false
        foreach ($o in $onceList) {
            $id = [string]$o.id
            if ($doneIds.Contains($id)) { continue }
            $applied = $false
            if ($o.key) {
                $k = [string]$o.key; $v = [string]$o.value; $found = $false
                for ($i = 0; $i -lt $optLines.Count; $i++) {
                    if ($optLines[$i].StartsWith("$k" + ":")) { $optLines[$i] = "$k" + ":" + $v; $found = $true }
                }
                if (-not $found) { $optLines.Add("$k" + ":" + $v) }
                $applied = $true
            } elseif ($o.addResourcePack) {
                $rp = [string]$o.addResourcePack
                $rpFile = Join-Path $GameDir ("resourcepacks\" + ($rp -replace '^file/', ''))
                if (Test-Path -LiteralPath $rpFile) {
                    $idx = -1
                    for ($i = 0; $i -lt $optLines.Count; $i++) { if ($optLines[$i].StartsWith("resourcePacks:")) { $idx = $i } }
                    $packs = @("vanilla")
                    if ($idx -ge 0) { try { $packs = @(($optLines[$idx].Substring(14) | ConvertFrom-Json) | ForEach-Object { [string]$_ }) } catch { $packs = $null } }
                    if ($null -ne $packs -and -not ($packs -contains "vanilla")) { $packs = @("vanilla") + $packs }
                    if ($null -ne $packs) {
                        if (-not ($packs -contains $rp)) { $packs = @($packs) + $rp }
                        $line = "resourcePacks:" + (ConvertTo-Json -InputObject @($packs) -Compress)
                        if ($idx -ge 0) { $optLines[$idx] = $line } else { $optLines.Add($line) }
                        $applied = $true
                    }
                }
            }
            if ($applied) { [void]$doneIds.Add($id); $changedOpt = $true; Write-Step "기본 설정 적용: $id" }
        }
        if ($changedOpt) {
            [IO.File]::WriteAllLines($optPath, $optLines.ToArray(), $Utf8NoBom)
            [IO.File]::WriteAllLines($onceFile, [string[]]@($doneIds), $Utf8NoBom)
        }
    }
} catch { Write-Warning "한 번만 바꾸는 설정을 적용하지 못함: $($_.Exception.Message)" }

[IO.File]::WriteAllText($lastHashFile, $packHash, $Utf8NoBom)

# ---------------------------------------------------------------- 7. 바탕화면 바로가기 (팩마다 하나)
try {
$desktop = Get-DesktopDir
$lnkName = ($packName -replace '[\\/:*?"<>|]', '_').Trim()
if (-not $lnkName) { $lnkName = "mc-modpack" }
$lnkPath = if ($desktop) { Join-Path $desktop "$lnkName.lnk" } else { $null }
if (-not $desktop) {
    if ($Settings.shortcut) { Write-Warning "바탕화면 폴더를 찾지 못해 바로가기는 건너뜁니다. 다음부터도 play.bat 으로 켜면 돼요." }
} elseif (-not $Settings.shortcut -and (Test-Path -LiteralPath $lnkPath)) {
    # 설정에서 바로가기를 끈 경우: 이 실행기를 가리키는 바로가기만 지움
    try {
        $old = (New-Object -ComObject WScript.Shell).CreateShortcut($lnkPath)
        if ([string]$old.Arguments -and ([string]$old.Arguments).Contains($installedPs1)) { Remove-Item -LiteralPath $lnkPath -Force; Write-Step "바탕화면 바로가기를 지웠습니다." }
    } catch { }
} elseif ($Settings.shortcut -and (Test-Path -LiteralPath $installedPs1)) {
    try {
        $lnk = $lnkPath
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($lnk)
        $wantArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$installedPs1`" -Gui"
        $wantIconLoc = if (Test-Path -LiteralPath $IconPath) { "$IconPath,0" } else { "$prismExe,0" }
        if (-not (Test-Path -LiteralPath $lnk) -or $sc.Arguments -ne $wantArgs -or $sc.IconLocation -ne $wantIconLoc -or $sc.WindowStyle -ne 7) {
            $sc.TargetPath = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
            $sc.Arguments = $wantArgs
            $sc.WorkingDirectory = $PackDir
            $sc.IconLocation = $wantIconLoc
            $sc.WindowStyle = 7   # 최소화로 시작 -> 검은 창이 번쩍이지 않음
            $sc.Save()
            Write-Step "바탕화면에 '$lnkName' 바로가기를 만들었습니다."
        }
        # 팩 이름이 바뀌었을 때: 이 실행기를 가리키는 다른 이름의 바탕화면 바로가기(예전 이름)를 지움
        foreach ($f in @(Get-ChildItem -LiteralPath $desktop -Filter "*.lnk" -File -ErrorAction SilentlyContinue)) {
            if ($f.FullName -ieq $lnk) { continue }
            try {
                $o = $ws.CreateShortcut($f.FullName)
                if ([string]$o.Arguments -and ([string]$o.Arguments).Contains("-File `"$installedPs1`"")) {
                    Remove-Item -LiteralPath $f.FullName -Force
                    Write-Step "예전 이름의 바로가기 '$($f.BaseName)'를 지웠습니다."
                }
            } catch { }
        }
    } catch { Write-Warning "바로가기를 만들지 못했습니다: $($_.Exception.Message)" }
}
} catch { Write-Warning "바로가기를 정리하지 못했습니다: $($_.Exception.Message)" }

# ---------------------------------------------------------------- 8. 실행
if ($NoLaunch) {
    Write-Step "설치·갱신 끝 (게임은 켜지 않음)"
    Write-Gui "@@DONE"
} else {
    $server = $null
    if (Test-Path $ServerCopy) {
        $server = @([IO.File]::ReadAllLines($ServerCopy) | Where-Object { $_.Trim() -and -not $_.TrimStart().StartsWith("#") }) | Select-Object -First 1
        if ($server) { $server = $server.Trim() }
    }
    $argLine = "--launch $PackId"
    if (-not $Settings.autoJoin) { $server = $null }
    if ($server -and $server -match '^[A-Za-z0-9.\-]+(:\d{1,5})?$') { $argLine += " --server $server" }
    elseif ($server) { Write-Warning "server.txt 의 주소 형식이 이상해서 자동 접속은 빼고 켭니다: $server" }
    Write-Gui "@@PHASE 5 게임을 켜는 중…"
    Write-Step "게임을 켭니다. (처음이면 마이크로소프트 로그인 창이 한 번 나옵니다)"
    Start-Process -FilePath $prismExe -ArgumentList $argLine -WorkingDirectory $PrismHome
    Write-Gui "@@LAUNCHED"
}
$script:Mutex.ReleaseMutex()
