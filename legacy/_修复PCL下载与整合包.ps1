# ============================================================
#  PCL 2.99.0.0 功能恢复补丁
#    [1] 下载 -> 原版游戏：恢复列出/安装 MC 版本
#    [2] 整合包：恢复安装，并自动识别 CurseForge / Modrinth /
#        HMCL / MMC / MCBBS 全部格式（不需要再选类型）
#
#  原理（对照 GitHub 开源源码 Meloong-Git/PCL）：
#    RestrictMcDownload 被编译成 Const=True（metadata 中是 LITERAL 字段），
#    于是源码里所有 If RestrictMcDownload Then ... Else ... 的 Else 分支
#    都被编译器整段删除。补丁把被删掉的那部分代码用等价的 IL 接回去。
#
#  用法：
#    powershell -ExecutionPolicy Bypass -File 修复PCL.ps1
#    powershell -ExecutionPolicy Bypass -File 修复PCL.ps1 -Check     # 只检查状态
#    powershell -ExecutionPolicy Bypass -File 修复PCL.ps1 -Restore   # 回滚到原版
#
#  注意：运行前请先完全退出 PCL。
#  适用版本：2.99.0.0（其他版本偏移不同，脚本会安全跳过）
# ============================================================

param(
    [string]$ExePath = "D:\minecraft\pcl\Plain Craft Launcher 2.exe",
    [switch]$Check,
    [switch]$Restore,
    [switch]$Silent
)

$ErrorActionPreference = 'Stop'
function Say($msg,$color='Gray'){ if(-not $Silent){ Write-Host $msg -ForegroundColor $color } }

if (-not (Test-Path $ExePath)) { throw "找不到文件：$ExePath" }
$dir = Split-Path $ExePath
$origFile = Join-Path $dir 'Plain Craft Launcher 2.exe.orig'
$bakDir = Join-Path $dir '_备份'

# ---------------- 回滚 ----------------
if ($Restore) {
    if (-not (Test-Path $origFile)) { throw "找不到官方原版备份：$origFile" }
    if (Get-Process -Name 'Plain Craft Launcher 2' -ErrorAction SilentlyContinue) { throw "请先完全退出 PCL 再回滚" }
    Copy-Item $origFile $ExePath -Force
    Say "已回滚到官方原版。" Green
    return
}

# ---------------- 版本校验 ----------------
$ver = (Get-Item $ExePath).VersionInfo.FileVersion
if ($ver -ne '2.99.0.0') {
    Say "警告：文件版本为 $ver，本脚本针对 2.99.0.0 的固定偏移。若偏移不符会自动跳过。" Yellow
}

$bytes = [System.IO.File]::ReadAllBytes($ExePath)
function Test-At([int]$off,[byte[]]$pattern){
    if ($off -lt 0 -or $off + $pattern.Length -gt $bytes.Length) { return $false }
    for ($k=0; $k -lt $pattern.Length; $k++) { if ($bytes[$off+$k] -ne $pattern[$k]) { return $false } }
    return $true
}

# ---------------- 补丁定义（2.99.0.0 固定偏移） ----------------
# [1] PageDownloadInstall.LoaderInit：构造抛异常的假 LoaderTask(关闭下载)
$P1_ORIG = [byte[]]@(
 0x72,0x8A,0x49,0x01,0x70, 0x7E,0xFD,0x09,0x00,0x04, 0x2C,0x07,
 0x7E,0xFD,0x09,0x00,0x04, 0x2B,0x16, 0x7E,0xFB,0x09,0x00,0x04,
 0xFE,0x06,0x67,0x14,0x00,0x06, 0x73,0x8E,0x05,0x00,0x0A, 0x25,
 0x80,0xFD,0x09,0x00,0x04, 0x14, 0x18, 0x73,0x8F,0x05,0x00,0x0A)
$P1_NEW  = [byte[]]@(0x7E,0x0F,0x04,0x00,0x04) + [byte[]]::new(43)

# [2] ModModpack.ModpackInstall 末尾的 throw -> call 分发器
$P2_ORIG = [byte[]]@(0x72,0xEB,0x45,0x00,0x70, 0x73,0xA6,0x01,0x00,0x0A, 0x7A)
$P2_NEW  = [byte[]]@(0x00,0x00,0x02,0x07,0x08,0x28,0xF9,0x01,0x00,0x06,0x2A)

# [3] ModpackInstall 的 finally：取消提前 Dispose（否则 InstallPack* 拿到已释放的 zip）
$P3_ORIG = [byte[]]@(0x07,0x2C,0x06,0x07,0x6F,0x6A,0x03,0x00,0x0A,0xDC)
$P3_NEW  = [byte[]]@(0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xDC)

# [4] ModpackInstall 外层 try 的范围：让 IL_02DA 之后的 ret 落在保护区外（IL 规范禁止 try 内 ret）
$P4_ORIG = [byte[]]@(0xBE,0x02,0x00,0x00)
$P4_NEW  = [byte[]]@(0xB3,0x02,0x00,0x00)

# [5] InstallPackLauncherPack 的方法头 + 方法体，改造成「全格式自动分发器」
#     原方法（"带启动器的压缩包"）体积 219 字节，"带启动器"类型今后走兜底解压
$P5H_ORIG = [byte[]]@(0x13,0x30,0x0B,0x00,0xDB,0x00,0x00,0x00,0x6F,0x00,0x00,0x11)
# flags=0x0003(Fat,无InitLocals) MaxStack=5 CodeSize=123 LVTok=0
$P5H_NEW  = [byte[]]@(0x03,0x30,0x05,0x00,0x7B,0x00,0x00,0x00,0x00,0x00,0x00,0x00)

$DISPATCHER = [byte[]]@(
 # mcbbs.packmeta -> InstallPackMCBBS(File,Archive,Base,Nothing)
 0x03,0x72,0x42,0x47,0x00,0x70, 0x6F,0x5F,0x03,0x00,0x0A, 0x2C,0x0A, 0x02,0x03,0x04,0x14, 0x28,0xF8,0x01,0x00,0x06, 0x2A,
 # mmc-pack.json  -> InstallPackMMC(File,Archive,Base)
 0x03,0x72,0x60,0x47,0x00,0x70, 0x6F,0x5F,0x03,0x00,0x0A, 0x2C,0x09, 0x02,0x03,0x04, 0x28,0xF7,0x01,0x00,0x06, 0x2A,
 # modrinth.index.json -> InstallPackModrinth(File,Archive,Base,Nothing,Nothing)
 0x03,0x72,0x7C,0x47,0x00,0x70, 0x6F,0x5F,0x03,0x00,0x0A, 0x2C,0x0B, 0x02,0x03,0x04,0x14,0x14, 0x28,0xF5,0x01,0x00,0x06, 0x2A,
 # manifest.json  -> InstallPackCurseForge(File,Archive,Base,Nothing,Nothing)
 0x03,0x72,0xA4,0x47,0x00,0x70, 0x6F,0x5F,0x03,0x00,0x0A, 0x2C,0x0B, 0x02,0x03,0x04,0x14,0x14, 0x28,0xF4,0x01,0x00,0x06, 0x2A,
 # modpack.json   -> InstallPackHMCL(File,Archive,Base)
 0x03,0x72,0xCE,0x47,0x00,0x70, 0x6F,0x5F,0x03,0x00,0x0A, 0x2C,0x09, 0x02,0x03,0x04, 0x28,0xF6,0x01,0x00,0x06, 0x2A,
 # 兜底 -> InstallPackCompress(File,Archive)
 0x02,0x03, 0x28,0xFA,0x01,0x00,0x06, 0x2A)

$P5I_ORIG_HEAD = [byte[]]@(0x06,0x73,0xEF,0x12,0x00,0x06)   # 原方法开头：ldloc.0; newobj 0x060012EF; stloc.0

# ---------------- 应用 ----------------
$plan = @(
    @{ Name='[1] MC 下载（LoaderInit）';        Off=0x2C79E;  Orig=$P1_ORIG;  New=$P1_NEW  },
    @{ Name='[2] 整合包分发入口';               Off=0x105F6;  Orig=$P2_ORIG;  New=$P2_NEW  },
    @{ Name='[3] 取消防提前 Dispose';           Off=0x10601;  Orig=$P3_ORIG;  New=$P3_NEW  },
    @{ Name='[4] 调整 try 范围';                Off=0x10648;  Orig=$P4_ORIG;  New=$P4_NEW  },
    @{ Name='[5a] 分发器方法头';                Off=0x124EC;  Orig=$P5H_ORIG; New=$P5H_NEW },
    @{ Name='[5b] 全格式分发器 IL';             Off=0x124F8;  Orig=$P5I_ORIG_HEAD; New=$DISPATCHER }
)

if ($Check) {
    Say "检查状态：$ExePath" Cyan
    foreach ($p in $plan) {
        if (Test-At $p.Off $p.New) { Say ("  [已修复] {0}" -f $p.Name) Green }
        elseif (Test-At $p.Off $p.Orig) { Say ("  [待修复] {0}" -f $p.Name) Yellow }
        else { Say ("  [不匹配] {0}  @0x{1:X}" -f $p.Name,$p.Off) Red }
    }
    return
}

$running = Get-Process -Name 'Plain Craft Launcher 2' -ErrorAction SilentlyContinue
if ($running) { throw "PCL 正在运行，请先完全退出（托盘也要退出）再运行本脚本。" }

$changed = 0
foreach ($p in $plan) {
    if (Test-At $p.Off $p.New) { Say ("  跳过（已修复）：{0}" -f $p.Name) DarkGray; continue }
    if (-not (Test-At $p.Off $p.Orig)) {
        Say ("  跳过（字节不匹配，可能版本不同）：{0} @0x{1:X}" -f $p.Name,$p.Off) Yellow
        continue
    }
    for ($k=0; $k -lt $p.New.Length; $k++) { $bytes[$p.Off+$k] = $p.New[$k] }
    Say ("  已应用：{0} @0x{1:X}" -f $p.Name,$p.Off) Green
    $changed++
}

if ($changed -eq 0) {
    Say "`n文件已是最新修复状态，无需改动。" Green
} else {
    # 补丁前状态备份（带时间戳，不覆盖历史）
    if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Path $bakDir -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $bak = Join-Path $bakDir ("Plain Craft Launcher 2.exe.before-patch-$stamp")
    Copy-Item $ExePath $bak
    [System.IO.File]::WriteAllBytes($ExePath, $bytes)
    Say ("`n补丁写入完成（{0} 处）。" -f $changed) Green
    Say ("SHA256: {0}" -f (Get-FileHash $ExePath -Algorithm SHA256).Hash) DarkGray
}

Say ""
Say "现在可以直接用 PCL：下载 -> 原版游戏 可装版本；把 .zip/.mrpack 拖进窗口即可装整合包。" Cyan
Say ("回滚：连同参数 -Restore 再运行一次，或把 {0} 覆盖回 exe。" -f $origFile) DarkGray
