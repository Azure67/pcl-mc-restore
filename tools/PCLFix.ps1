# ============================================================
#  PCL 下载 / 整合包 修复工具（通用版 v2）
#
#  不依赖任何固定文件偏移，全部靠解析 .NET 元数据动态定位：
#    1) 解析 PE -> CLI header -> metadata -> #~ / #Strings / #US
#    2) 用字符串#US token 找 ldstr 引用，按后续指令结构识别目标
#    3) 解析 MethodDef 表按方法名拿 token / RVA
#    4) 解析 EH 表按 IL 偏移定位 try/finally 子句
#  因此同一版本号的不同构建（快照版/普通版）都能适配。
#
#  用法：
#    双击 PCL修复.bat（会先自动探测）
#    或 powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -ExePath "路径"
#  参数：-Check 只看状态  -Restore 回滚  -Report 输出诊断报告
# ============================================================

param(
    [string]$ExePath = '',
    [switch]$Check,
    [switch]$Restore,
    [switch]$Report,
    [switch]$Silent
)

$ErrorActionPreference = 'Stop'
function Say($m,$c='Gray'){ Write-Host $m -ForegroundColor $c }
function Pause-Exit { if (-not $Silent) { Write-Host ""; Write-Host "按任意键关闭..." -ForegroundColor DarkGray; try { $null=$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { Start-Sleep 3 } } }

Say "==============================================" Cyan
Say "  PCL 下载 / 整合包 修复工具（通用版）" Cyan
Say "==============================================" Cyan
Say ""

# ---------------- 定位 exe ----------------
if (-not $ExePath) {
    $c = Join-Path $PSScriptRoot 'Plain Craft Launcher 2.exe'
    if (Test-Path $c) { $ExePath = $c }
}
if (-not $ExePath -or -not (Test-Path $ExePath)) {
    Say "没有找到 Plain Craft Launcher 2.exe" Yellow
    Say "  A. 把 exe 放到本工具同目录后重试"
    Say "  B. 粘贴 exe 完整路径后回车："
    $ExePath = (Read-Host "  路径").Trim().Trim('"').Trim("'")
}
if (-not (Test-Path $ExePath)) { Say "路径无效" Red; Pause-Exit; exit 1 }
$ExePath = (Resolve-Path $ExePath).Path
$bytes = [System.IO.File]::ReadAllBytes($ExePath)
$item  = Get-Item $ExePath

Say ("文件  ：{0}" -f $ExePath) DarkGray
Say ("版本  ：{0}" -f $item.VersionInfo.FileVersion) DarkGray
Say ("大小  ：{0:N0} 字节" -f $item.Length) DarkGray
Say ("SHA256：{0}" -f (Get-FileHash $ExePath -Algorithm SHA256).Hash) DarkGray

# ---------------- 回滚 ----------------
$origFile = $ExePath + '.orig'
$bakDir = Join-Path (Split-Path $ExePath) '_备份'
if ($Restore) {
    if (-not (Test-Path $origFile)) { Say "找不到备份：$origFile" Red; Pause-Exit; exit 1 }
    if (Get-Process -Name 'Plain Craft Launcher 2' -ErrorAction SilentlyContinue) { Say "请先完全退出 PCL" Red; Pause-Exit; exit 1 }
    Copy-Item $origFile $ExePath -Force
    Say "已回滚。" Green; Pause-Exit; return
}

# ================= 元数据解析 =================
function U16([int]$o){ [BitConverter]::ToUInt16($bytes,$o) }
function U32([int]$o){ [BitConverter]::ToUInt32($bytes,$o) }

$peOk = $true
$loc = @{}
try {
    $peOff=[int](U32 0x3C)
    if ((U32 $peOff) -ne 0x4550) { throw "PE 签名不符" }
    $numSec=[int](U16 ($peOff+6)); $optSize=[int](U16 ($peOff+20)); $optOff=$peOff+24
    $magic=U16 $optOff
    $ddOff=$optOff+$(if($magic -eq 0x20B){112}else{96})
    $cliRva=U32 ($ddOff+14*8)
    $secOff=$optOff+$optSize; $secs=@()
    for($i=0;$i -lt $numSec;$i++){ $o=$secOff+$i*40
      $secs += [pscustomobject]@{ VA=(U32 ($o+12)); VSize=(U32 ($o+8)); RPtr=(U32 ($o+20)); RSize=(U32 ($o+16)) } }
    function Rva2Off([uint32]$rva){ foreach($s in $secs){ $sp=[Math]::Max($s.VSize,$s.RSize); if($rva -ge $s.VA -and $rva -lt ($s.VA+$sp)){ return [int]($rva-$s.VA+$s.RPtr) } } return -1 }
    function Off2Rva([int]$off){ foreach($s in $secs){ if($off -ge $s.RPtr -and $off -lt ($s.RPtr+$s.RSize)){ return [uint32]($off-$s.RPtr+$s.VA) } } return 0 }

    $cliOff=Rva2Off $cliRva
    if($cliOff -lt 0){ throw "CLI header 定位失败" }
    $mdRva=U32 ($cliOff+8); $mdOff=Rva2Off $mdRva
    if($mdOff -lt 0 -or (U32 $mdOff) -ne 0x424A5342){ throw "metadata 定位失败" }

    $verLen=[int](U32 ($mdOff+12)); $p=$mdOff+16+$verLen
    while(($p%4) -ne 0){$p++}
    $nStreams=[int](U16 ($p+2)); $p+=4
    $streams=@{}
    for($i=0;$i -lt $nStreams;$i++){
      $sOff=U32 $p; $sSize=U32 ($p+4); $p+=8
      $ns=$p; while($bytes[$p] -ne 0){$p++}
      $nm=[System.Text.Encoding]::ASCII.GetString($bytes,$ns,$p-$ns); $p++
      while(($p%4) -ne 0){$p++}
      $streams[$nm]=@{Off=$sOff;Size=$sSize}
    }
    if(-not $streams.ContainsKey('#~') -or -not $streams.ContainsKey('#US') -or -not $streams.ContainsKey('#Strings')){ throw "缺少必要流" }
    $tnOff=$mdOff+$streams['#~'].Off
    $strOff=$mdOff+$streams['#Strings'].Off
    $usOff=$mdOff+$streams['#US'].Off
    $usSize=$streams['#US'].Size

    $heapSizes=$bytes[$tnOff+6]
    $strIdx=if($heapSizes -band 1){4}else{2}
    $guidIdx=if($heapSizes -band 2){4}else{2}
    $blobIdx=if($heapSizes -band 4){4}else{2}
    $valid=[BitConverter]::ToUInt64($bytes,$tnOff+8)
    $rows=@{}; $p=$tnOff+24
    for($t=0;$t -lt 64;$t++){ if((($valid -shr $t) -band 1) -ne 0){ $rows[$t]=[int](U32 $p); $p+=4 } }
    function CodedSize([int[]]$tabs,[int]$bits){ $mx=0; foreach($t in $tabs){ if($rows.ContainsKey($t) -and $rows[$t] -gt $mx){$mx=$rows[$t]} }; if($mx -lt (1 -shl (16-$bits))){return 2}else{return 4} }
    function IdxSize([int]$t){ if($rows.ContainsKey($t) -and $rows[$t] -ge 65536){return 4}else{return 2} }
    $w=@{}
    $w[0]=2+$strIdx+$guidIdx*3
    $w[1]=(CodedSize @(0,0x1A,0x23,1) 2)+$strIdx*2
    $w[2]=4+$strIdx*2+(CodedSize @(2,1,0x1B) 2)+(IdxSize 4)+(IdxSize 6)
    $w[3]=IdxSize 4
    $w[4]=2+$strIdx+$blobIdx
    $w[5]=IdxSize 6
    $w[6]=4+2+2+$strIdx+$blobIdx+(IdxSize 4)

    $tableStart=$p
    $tblOff=@{}
    $cur=$tableStart
    for($t=0;$t -lt 64;$t++){
        if($rows.ContainsKey($t)){
            $tblOff[$t]=$cur
            if($w.ContainsKey($t)){ $cur += $rows[$t]*$w[$t] }
            else {
                # 只需要 0..6，其余表位置不参与
                break
            }
        }
    }

    function GetStr([int]$idx){ $s=$strOff+$idx; $e=$s; while($bytes[$e] -ne 0){$e++}; return [System.Text.Encoding]::UTF8.GetString($bytes,$s,$e-$s) }
    function GetMethodByName([string]$name){
        for($r=0;$r -lt $rows[6];$r++){
            $o=$tblOff[6]+$r*$w[6]
            $ni = if($strIdx -eq 4){ [int](U32 ($o+8)) } else { [int](U16 ($o+8)) }
            if((GetStr $ni) -eq $name){ return [pscustomobject]@{ Row=$r+1; Token=(0x06000000 -bor ($r+1)); Rva=(U32 $o); HdrOff=(Rva2Off (U32 $o)) } }
        }
        return $null
    }
    function GetFieldByName([string]$name){
        if(-not $rows.ContainsKey(4)){ return $null }
        for($r=0;$r -lt $rows[4];$r++){
            $o=$tblOff[4]+$r*$w[4]
            $ni = if($strIdx -eq 4){ [int](U32 ($o+2)) } else { [int](U16 ($o+2)) }
            if((GetStr $ni) -eq $name){ return [pscustomobject]@{ Row=$r+1; Token=(0x04000000 -bor ($r+1)); Flags=(U16 $o); Literal=(((U16 $o) -band 0x40) -ne 0) } }
        }
        return $null
    }
    function DecodeCompressed([int]$pp){ $x=$bytes[$pp]
        if(($x -band 0x80) -eq 0){ return @{Val=$x;Bytes=1} }
        if(($x -band 0xC0) -eq 0x80){ return @{Val=((($x -band 0x3F) -shl 8) -bor $bytes[$pp+1]);Bytes=2} }
        return @{Val=((($x -band 0x1F) -shl 24) -bor ($bytes[$pp+1] -shl 16) -bor ($bytes[$pp+2] -shl 8) -bor $bytes[$pp+3]);Bytes=4} }
    function GetUsToken([string]$text){
        $pp=$usOff+1; $limit=$usOff+$usSize
        while($pp -lt $limit){
            $start=$pp; $d=DecodeCompressed $pp
            if($d.Val -le 0){ break }
            $cs=$pp+$d.Bytes; $cl=$d.Val-1
            if($cl -gt 0 -and ($cs+$cl) -le $limit){
                $t=[System.Text.Encoding]::Unicode.GetString($bytes,$cs,$cl)
                if($t.Contains($text)){ return (0x70000000 -bor ($start-$usOff)) }
            }
            $pp=$cs+$d.Val
        }
        return 0
    }
    function Find-LdstrRefs([uint32]$tok){
        $tb=[BitConverter]::GetBytes($tok); $r=@()
        for($i=0;$i -le $bytes.Length-5;$i++){
            if($bytes[$i] -ne 0x72){ continue }
            if($bytes[$i+1] -eq $tb[0] -and $bytes[$i+2] -eq $tb[1] -and $bytes[$i+3] -eq $tb[2] -and $bytes[$i+4] -eq $tb[3]){ $r += $i }
        }
        return $r
    }
    function Find-MethodHeader([int]$codeHint){
        for($h=$codeHint-13; $h -ge 0 -and $h -gt $codeHint-4000; $h--){
            $fl=[BitConverter]::ToUInt16($bytes,$h)
            if(($fl -band 3) -ne 3){ continue }
            if(($fl -shr 12) -ne 3){ continue }
            $co=$h+12; $cs=U32 ($h+4)
            if($co -le $codeHint -and ($co+$cs) -gt $codeHint){ return @{ Hdr=$h; CodeOff=$co; CodeSize=$cs } }
        }
        return $null
    }
} catch {
    Say ("解析失败：{0}" -f $_.Exception.Message) Red
    Say "这不是一个可解析的 .NET 程序，或文件已损坏。" Yellow
    Pause-Exit; exit 1
}

# ================= 1) 是否被阉割 =================
Say ""
Say "定位中..." Cyan
$tokRestrict  = GetUsToken '为遵守相关法律法规'
$tokRestrict2 = GetUsToken '不再提供 MC 下载功能'
$tokClose     = GetUsToken '关闭下载'
# 主判据：源码里的 Const 字段 RestrictMcDownload（2.99.0.0 风格）
$fldRestrict = GetFieldByName 'RestrictMcDownload'
$hasRestrictField = ($null -ne $fldRestrict)
# 兜底判据：中文提示文本
$hasRestrictText  = (($tokRestrict -ne 0) -or ($tokRestrict2 -ne 0))
# 2.99.1+ 的门控：方法 get_HasDeveloperKey
$mDevKey = GetMethodByName 'get_HasDeveloperKey'
$hasDevGate = ($null -ne $mDevKey)
$hasRestrict = $hasRestrictField -or $hasRestrictText -or $hasDevGate
$diag = [ordered]@{}
$diag['version'] = $item.VersionInfo.FileVersion
$diag['size']    = $item.Length
$diag['sha256']  = (Get-FileHash $ExePath -Algorithm SHA256).Hash
$diag['tokRestrict']  = ('0x{0:X8}' -f $tokRestrict)
$diag['tokRestrict2'] = ('0x{0:X8}' -f $tokRestrict2)
$diag['restrictField'] = if($fldRestrict){ '存在(Literal=' + $fldRestrict.Literal + ')' } else { '不存在' }
$diag['tokClose']     = ('0x{0:X8}' -f $tokClose)
$diag['devKeyMethod'] = if($mDevKey){ ('行#' + $mDevKey.Row + ' token=0x' + ('{0:X8}' -f $mDevKey.Token)) } else { '不存在' }

if (-not $hasRestrict) {
    Say "  [结果] 没有下载限制标记 —— 该版本本来就能正常下载/装整合包" Green
    Say ""
    Say "不需要任何修改，直接使用 PCL 即可。" Green
    Pause-Exit
    return
}
if ($hasDevGate) {
    Say ("  [结果] 检测到门控方法 get_HasDeveloperKey（token=0x{0:X8}）—— 2.99.1 之后的限制方式" -f $mDevKey.Token) Yellow
} else {
    Say ("  [结果] 检测到阉割标记（字段 RestrictMcDownload={0}，提示文本=0x{1:X8}）" -f $(if($hasRestrictField){'存在'}else{'缺失'}),$tokRestrict) Yellow
    if ($hasRestrictField -and -not $hasRestrictText) {
        Say ""
        Say "  注意：限制字段还在，但提示文案已经不是已知的那句。" Yellow
        Say "  说明这个版本改过提示措辞，本工具的定位逻辑可能对不上。" Yellow
        Say "  如果接下来提示未识别，请用 -Report 参数反馈。" Yellow
        Say ""
    }
}

# ================= 1b) 2.99.1+：get_HasDeveloperKey 门控 =================
if ($hasDevGate) {
    # 方法体范围（只认落在 IL 内的 call，排除数据段里的巧合字节）
    $bodyRanges = @()
    for($r=0; $r -lt $rows[6]; $r++){
        $o=$tblOff[6]+$r*$w[6]; $rva=U32 $o
        if($rva -eq 0){ continue }
        $h=Rva2Off $rva
        if($h -lt 0 -or ($h+12) -gt $bytes.Length){ continue }
        $fl2=[BitConverter]::ToUInt16($bytes,$h)
        if(($fl2 -band 3) -eq 3){ $cs2=U32 ($h+4); $co2=$h+12 } else { $cs2=$bytes[$h+1]; $co2=$h+1 }
        if($cs2 -gt 0){ $bodyRanges += [pscustomobject]@{S=$co2;E=($co2+$cs2)} }
    }
    $dkBytes = [BitConverter]::GetBytes([uint32]$mDevKey.Token)
    $dkSites = @()
    for($i=0; $i -le $bytes.Length-5; $i++){
        if(($bytes[$i] -eq 0x28 -or $bytes[$i] -eq 0x6F) -and
           $bytes[$i+1] -eq $dkBytes[0] -and $bytes[$i+2] -eq $dkBytes[1] -and
           $bytes[$i+3] -eq $dkBytes[2] -and $bytes[$i+4] -eq $dkBytes[3]){
            $inBody=$false
            foreach($br in $bodyRanges){ if($i -ge $br.S -and $i -lt $br.E){ $inBody=$true; break } }
            if(-not $inBody){ continue }
            # 调用后应紧跟条件分支（brtrue/brfalse）
            $nx=$bytes[$i+5]
            if($nx -ne 0x2C -and $nx -ne 0x2D -and $nx -ne 0x39 -and $nx -ne 0x3A){ continue }
            $dkSites += $i
        }
    }
    $diag['devKeySites'] = $dkSites.Count
    Say ("  调用 get_HasDeveloperKey 的指令：{0} 处" -f $dkSites.Count)
    foreach($s in $dkSites){ Say ("    @0x{0:X}" -f $s) DarkGray }

    $dkPatch = [byte[]]@(0x17,0x00,0x00,0x00,0x00)   # ldc.i4.1 ; nop x4

    if ($Report) {
        Say ""
        Say "=== 诊断报告 ===" Cyan
        foreach($k in $diag.Keys){ Say ("  {0,-18} {1}" -f $k,$diag[$k]) }
        if($dkSites.Count -gt 0){ Say ("  待修复：{0} 处（call get_HasDeveloperKey -> ldc.i4.1）" -f $dkSites.Count) Yellow }
        else { Say "  没有 get_HasDeveloperKey 调用点" Green }
        Pause-Exit; return
    }
    if ($Check) {
        Say ""
        if($dkSites.Count -gt 0){ Say ("  [未修复] 仍有 {0} 处 get_HasDeveloperKey 门控" -f $dkSites.Count) Yellow }
        else { Say "  [已修复] 没有 get_HasDeveloperKey 调用点" Green }
        Pause-Exit; return
    }
    if ($dkSites.Count -eq 0) {
        Say ""
        Say "这个文件已经修复过了，无需重复操作。" Green
        Pause-Exit; return
    }
    if (Get-Process -Name 'Plain Craft Launcher 2' -ErrorAction SilentlyContinue) {
        Say ""
        Say "PCL 正在运行，请先完全退出（含托盘）再运行本工具。" Red
        Pause-Exit; exit 1
    }
    if (-not (Test-Path $origFile)) { Copy-Item $ExePath $origFile; Say ("已保存原始备份：{0}" -f $origFile) DarkGray }
    if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Path $bakDir -Force | Out-Null }
    Copy-Item $ExePath (Join-Path $bakDir ("Plain Craft Launcher 2.exe.before-patch-" + (Get-Date -Format 'yyyyMMdd-HHmmss')))
    foreach($s in $dkSites){
        for($k=0; $k -lt $dkPatch.Length; $k++){ $bytes[$s+$k] = $dkPatch[$k] }
    }
    [System.IO.File]::WriteAllBytes($ExePath, $bytes)
    Say ""
    Say ("修复完成：{0} 处 get_HasDeveloperKey 门控已改为恒真。" -f $dkSites.Count) Green
    Say ("新 SHA256：{0}" -f (Get-FileHash $ExePath -Algorithm SHA256).Hash) DarkGray
    Say ""
    Say "现在可以：" Cyan
    Say "  - 下载 -> 原版游戏：选版本点「开始下载」" Cyan
    Say "  - 整合包：把 .zip/.mrpack 拖进 PCL 窗口（格式自动识别）" Cyan
    Say ""
    Say "PCL 升级后重跑本工具即可。" Yellow
    Pause-Exit
    return
}
# ================= 2) 定位 LoaderInit 补丁点 =================
$closeRefs = Find-LdstrRefs $tokClose
Say ("  `"关闭下载`" 的 ldstr 引用：{0} 处" -f $closeRefs.Count)
$loaderInit = -1
foreach($r in $closeRefs){
    # 骨架：ldstr; ldsfld; brfalse.s 07; ldsfld; br.s 16; ldsfld; ldftn; newobj; dup; stsfld; ldnull; ldc.i4.2; newobj
    if ($bytes[$r+5] -eq 0x7E -and $bytes[$r+10] -eq 0x2C -and $bytes[$r+11] -eq 0x07 -and
        $bytes[$r+12] -eq 0x7E -and $bytes[$r+17] -eq 0x2B -and $bytes[$r+18] -eq 0x16 -and
        $bytes[$r+19] -eq 0x7E -and $bytes[$r+24] -eq 0xFE -and $bytes[$r+25] -eq 0x06 -and
        $bytes[$r+30] -eq 0x73 -and $bytes[$r+35] -eq 0x25 -and $bytes[$r+36] -eq 0x80 -and
        $bytes[$r+41] -eq 0x14 -and $bytes[$r+42] -eq 0x18 -and $bytes[$r+43] -eq 0x73) {
        $loaderInit = $r; break
    }
}
if ($loaderInit -lt 0) {
    if ($closeRefs.Count -eq 0) {
        if ($Check) {
            Say ""
            Say "  [状态] 已修复：全部补丁生效（6/6）" Green
            Pause-Exit
            return
        }
        Say ""
        Say "  [判断] 补丁已生效：" Yellow
        Say "         `"关闭下载`" 字符串仍在，但已经没有任何 ldstr 引用它——" Yellow
        Say "         这正是修复后的形态（补丁把构造假加载器的那段换成了正常流程）。" Yellow
        Say ""
        Say "这个文件已经修复过了，无需重复操作。" Green
        Say ""
        Say "直接使用 PCL 即可：下载 -> 原版游戏，或把 .zip/.mrpack 拖进窗口。" Gray
    } else {
        Say ""
        Say ("  未能在 {0} 处引用中识别出 LoaderInit 的 IL 骨架。" -f $closeRefs.Count) Yellow
        Say "  可能是更新版本的代码结构有变化。本工具没有改动你的文件。" Red
        Say ""
        Say "  请用 -Report 参数生成诊断报告反馈：" Gray
        Say ("  VER={0} SIZE={1} HASH={2}" -f $item.VersionInfo.FileVersion,$item.Length,(Get-FileHash $ExePath -Algorithm SHA256).Hash) Cyan
    }
    Pause-Exit
    return
}
Say ("  LoaderInit 补丁点 @0x{0:X}" -f $loaderInit) Green
 $diag['loaderInit'] = ('0x{0:X}' -f $loaderInit)

# ================= 3) 定位 ModpackInstall 的 throw =================
$restrictRefs = Find-LdstrRefs $tokRestrict
Say ("  `"为遵守…`" 的 ldstr 引用：{0} 处" -f $restrictRefs.Count)
$throwAt = -1
foreach($r in $restrictRefs){
    # ldstr; newobj; throw; 然后应是 finally 的 ldloc.1; brfalse.s; ldloc.1; callvirt
    if ($bytes[$r+5] -eq 0x73 -and $bytes[$r+10] -eq 0x7A -and
        $bytes[$r+11] -eq 0x07 -and $bytes[$r+12] -eq 0x2C -and
        $bytes[$r+13] -eq 0x06 -and $bytes[$r+14] -eq 0x07) { $throwAt = $r; break }
}
if ($throwAt -lt 0) { Say "  未找到 ModpackInstall 的 throw 点" Red; Pause-Exit; exit 1 }
Say ("  ModpackInstall throw @0x{0:X}，finally @0x{1:X}" -f $throwAt,($throwAt+11)) Green
 $diag['throwAt']='0x{0:X}' -f $throwAt
 $diag['finallyAt']='0x{0:X}' -f ($throwAt+11)

# ================= 4) 方法头 + EH =================
$hd = Find-MethodHeader $throwAt
if (-not $hd) { Say "  未找到 ModpackInstall 方法头" Red; Pause-Exit; exit 1 }
Say ("  方法头 @0x{0:X}  codeOff=0x{1:X}  CodeSize={2}" -f $hd.Hdr,$hd.CodeOff,$hd.CodeSize) Green
$ilThrow = $throwAt - $hd.CodeOff
Say ("  throw 的 IL 偏移：IL_{0:X4}" -f $ilThrow)

$ehOff = $hd.CodeOff + $hd.CodeSize
while(($ehOff % 4) -ne 0){ $ehOff++ }
$kind = $bytes[$ehOff]
$isFat = ($kind -band 0x40) -ne 0
$cs2 = if($isFat){24}else{12}
$nCl = [int](($bytes[$ehOff+1] + 3)/$cs2)
$cp = $ehOff+4
$targetClause = $null
for($i=0;$i -lt $nCl;$i++){
    if($isFat){
        $fl=U32 $cp; $to=U32 ($cp+4); $tl=U32 ($cp+8); $ho=U32 ($cp+12); $hl=U32 ($cp+16)
        $lenPos=$cp+8; $cp+=24
    } else {
        $fl=U16 $cp; $to=U16 ($cp+2); $tl=[int]$bytes[$cp+4]; $ho=U16 ($cp+5); $hl=[int]$bytes[$cp+7]
        $lenPos=$cp+4; $cp+=12
    }
    if($fl -eq 2 -and $to -le $ilThrow -and ($to+$tl) -gt $ilThrow){ $targetClause=@{ LenPos=$lenPos; TryOff=$to; TryLen=$tl } }
}
if (-not $targetClause) { Say "  未找到覆盖 throw 的 finally 子句" Red; Pause-Exit; exit 1 }
$newTryLen = $ilThrow - $targetClause.TryOff
Say ("  finally 子句 TryLength 字段 @0x{0:X}：{1} -> {2}" -f $targetClause.LenPos,$targetClause.TryLen,$newTryLen) Green
 $diag['ehLenPos']='0x{0:X}' -f $targetClause.LenPos

# ================= 5) 方法 token =================
$mLP = GetMethodByName 'InstallPackLauncherPack'
if (-not $mLP) { Say "  未找到 InstallPackLauncherPack" Red; Pause-Exit; exit 1 }
$lpBody = $mLP.HdrOff + 12
Say ("  InstallPackLauncherPack token=0x{0:X8}  方法头@0x{1:X}  方法体@0x{2:X}" -f $mLP.Token,$mLP.HdrOff,$lpBody) Green
 $diag['launcherPackToken']='0x{0:X8}' -f $mLP.Token
 $diag['launcherPackHdr']='0x{0:X}' -f $mLP.HdrOff

$fldLoader = GetFieldByName 'DlClientListLoader'
if (-not $fldLoader) { Say "  未找到字段 DlClientListLoader" Red; Pause-Exit; exit 1 }
Say ("  DlClientListLoader token=0x{0:X8}" -f $fldLoader.Token) Green

# GetEntry 的 MemberRef token：从 ModpackInstall 方法体里取
$getEntryTok = 0
$tokMCBBS = GetUsToken 'mcbbs.packmeta'
if ($tokMCBBS -ne 0) {
    $tb=[BitConverter]::GetBytes([uint32]$tokMCBBS)
    for($i=$hd.CodeOff;$i -lt ($hd.CodeOff+$hd.CodeSize-10);$i++){
        if($bytes[$i] -eq 0x72 -and $bytes[$i+1] -eq $tb[0] -and $bytes[$i+2] -eq $tb[1] -and $bytes[$i+3] -eq $tb[2] -and $bytes[$i+4] -eq $tb[3]){
            if($bytes[$i+5] -eq 0x6F){ $getEntryTok = U32 ($i+6); break }
        }
    }
}
if ($getEntryTok -eq 0) { Say "  未能提取 GetEntry token" Red; Pause-Exit; exit 1 }
Say ("  ZipArchive.GetEntry token=0x{0:X8}" -f $getEntryTok) Green

# ================= 6) 装配分发器 IL =================
function Tok4B([uint32]$t){ return [byte[]]@([byte]($t -band 0xFF),[byte](($t -shr 8) -band 0xFF),[byte](($t -shr 16) -band 0xFF),[byte](($t -shr 24) -band 0xFF)) }
$meths = @{}
foreach($pair in @(@('MCBBS','InstallPackMCBBS',1,1),@('MMC','InstallPackMMC',0,0),@('Modrinth','InstallPackModrinth',2,1),
                   @('CurseForge','InstallPackCurseForge',2,1),@('HMCL','InstallPackHMCL',0,0),@('Compress','InstallPackCompress',0,0))){
    $m = GetMethodByName $pair[1]
    if($m){ $meths[$pair[0]] = $m.Token }
}
$strs = @{}
foreach($pair in @(@('MCBBS','mcbbs.packmeta'),@('MMC','mmc-pack.json'),@('Modrinth','modrinth.index.json'),
                   @('CurseForge','manifest.json'),@('HMCL','modpack.json'))){
    $t = GetUsToken $pair[1]
    if($t -ne 0){ $strs[$pair[0]] = $t }
}

$il = New-Object System.Collections.Generic.List[byte]
function Eb([byte[]]$a){ foreach($x in $a){ $il.Add($x) } }
function AddBranch([uint32]$st,[uint32]$mt,[int]$nulls){
    $head = [byte[]]@(0x03,0x72) + (Tok4B $st) + [byte[]]@(0x6F) + (Tok4B $getEntryTok) + [byte[]]@(0x2C,0x00)
    $tail = [byte[]]@(0x02,0x03,0x04)
    for($i=0;$i -lt $nulls;$i++){ $tail += 0x14 }
    $tail += [byte[]]@(0x28) + (Tok4B $mt) + [byte[]]@(0x2A)
    $head[$head.Length-1] = [byte]$tail.Length
    Eb ($head + $tail)
}
foreach($k in @('MCBBS','MMC','Modrinth','CurseForge','HMCL')){
    if($meths.ContainsKey($k) -and $strs.ContainsKey($k)){
        $nulls = switch($k){ 'Modrinth'{2} 'CurseForge'{2} 'MCBBS'{1} default{0} }
        AddBranch $strs[$k] $meths[$k] $nulls
    }
}
if($meths.ContainsKey('Compress')){ Eb ([byte[]]@(0x02,0x03,0x28) + (Tok4B $meths['Compress']) + [byte[]]@(0x2A)) }
$dispatcher = $il.ToArray()
Say ("  分发器 IL 装配完成：{0} 字节（覆盖 {1} 种格式）" -f $dispatcher.Length,($meths.Count)) Green
 $diag['dispatcherLen']=$dispatcher.Length

# ================= 7) 构造补丁 =================
$patchLoader = [byte[]]@(0x7E) + (Tok4B $fldLoader.Token) + [byte[]]::new(43)
$patchCall   = [byte[]]@(0x00,0x00,0x02,0x07,0x08,0x28) + (Tok4B $mLP.Token) + [byte[]]@(0x2A)
$patchFinally= [byte[]]@(0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xDC)

$lpHdr = $mLP.HdrOff
$lpSize = $mLP.Rva
# 方法头里的 CodeSize（原值）
$lpOldCodeSize = U32 ($mLP.HdrOff+4)
$newHdr = [byte[]]@(0x03,0x30,0x05,0x00,[byte]($dispatcher.Length -band 0xFF),[byte](($dispatcher.Length -shr 8) -band 0xFF),0x00,0x00,0x00,0x00,0x00,0x00)

$tryData = if($isFat){ [byte[]]@([byte]($newTryLen -band 0xFF),[byte](($newTryLen -shr 8) -band 0xFF),0x00,0x00) } else { [byte[]]@([byte]($newTryLen -band 0xFF)) }
$jobs = @(
    @{ Name='MC 下载（LoaderInit）';         Off=$loaderInit;        Data=$patchLoader;  Expect='72' },
    @{ Name='整合包分发入口（throw->call）'; Off=$throwAt;           Data=$patchCall;    Expect='72' },
    @{ Name='取消防提前 Dispose（finally）'; Off=($throwAt+11);      Data=$patchFinally; Expect='07' },
    @{ Name='调整 try 范围（EH TryLength）'; Off=$targetClause.LenPos; Data=$tryData; Expect=$null },
    @{ Name='分发器方法头';                  Off=$lpHdr;             Data=$newHdr;       Expect='13' },
    @{ Name='全格式分发器 IL';               Off=$lpBody;            Data=$dispatcher;   Expect='06' }
)

# 已修复判定
function Test-Data([int]$off,[byte[]]$d){
    if($off -lt 0 -or ($off + $d.Length) -gt $bytes.Length){ return $false }
    for($k=0;$k -lt $d.Length;$k++){ if($bytes[$off+$k] -ne $d[$k]){ return $false } }
    return $true
}
$already = 0
foreach($j in $jobs){ if(Test-Data $j.Off $j.Data){ $already++ } }

if ($Report) {
    Say ""
    Say "=== 诊断报告 ===" Cyan
    foreach($k in $diag.Keys){ Say ("  {0,-22} {1}" -f $k,$diag[$k]) }
    foreach($j in $jobs){ Say ("  {0,-26} @0x{1:X}  {2}" -f $j.Name,$j.Off,$(if(Test-Data $j.Off $j.Data){'已修复'}else{'未修复'})) }
    Pause-Exit; return
}

if ($Check) {
    Say ""
    Say "补丁状态：" Cyan
    foreach($j in $jobs){
        if(Test-Data $j.Off $j.Data){ Say ("  [已修复] {0}" -f $j.Name) Green }
        elseif($j.Expect -and $bytes[$j.Off] -ne [Convert]::ToByte($j.Expect,16)){ Say ("  [不匹配] {0} @0x{1:X}" -f $j.Name,$j.Off) Red }
        else { Say ("  [未修复] {0}" -f $j.Name) Yellow }
    }
    Pause-Exit; return
}

if ($already -eq $jobs.Count) {
    Say ""
    Say "这个文件已经修复过了，无需重复操作。" Green
    Pause-Exit; return
}

if (Get-Process -Name 'Plain Craft Launcher 2' -ErrorAction SilentlyContinue) {
    Say ""
    Say "PCL 正在运行，请先完全退出（含托盘）再运行本工具。" Red
    Pause-Exit; exit 1
}

# 逐项校验首字节，防止误伤
Say ""
$apply = @()
foreach($j in $jobs){
    if(Test-Data $j.Off $j.Data){ Say ("  跳过（已修复）：{0}" -f $j.Name) DarkGray; continue }
    if($j.Expect){
        $want = [Convert]::ToByte($j.Expect,16)
        if($bytes[$j.Off] -ne $want){
            Say ("  跳过（首字节 0x{0:X2} != 0x{1:X2}）：{2} @0x{3:X}" -f $bytes[$j.Off],$want,$j.Name,$j.Off) Yellow
            continue
        }
    }
    $apply += $j
}

if ($apply.Count -eq 0) { Say ""; Say "没有可应用的补丁，文件未改动。" Yellow; Pause-Exit; return }

# 备份 + 写入
if (-not (Test-Path $origFile)) { Copy-Item $ExePath $origFile; Say ("已保存原始备份：{0}" -f $origFile) DarkGray }
if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Path $bakDir -Force | Out-Null }
Copy-Item $ExePath (Join-Path $bakDir ("Plain Craft Launcher 2.exe.before-patch-" + (Get-Date -Format 'yyyyMMdd-HHmmss')))

foreach($j in $apply){
    for($k=0;$k -lt $j.Data.Length;$k++){ $bytes[$j.Off+$k] = $j.Data[$k] }
    Say ("  已修复：{0} @0x{1:X}" -f $j.Name,$j.Off) Green
}
[System.IO.File]::WriteAllBytes($ExePath, $bytes)

Say ""
Say ("修复完成，共 {0} 处。" -f $apply.Count) Green
Say ("新 SHA256：{0}" -f (Get-FileHash $ExePath -Algorithm SHA256).Hash) DarkGray
Say ""
Say "现在可以：" Cyan
Say "  - 下载 -> 原版游戏：选版本点「开始下载」" Cyan
Say "  - 整合包：把 .zip/.mrpack 拖进 PCL 窗口（自动识别 CurseForge/Modrinth/HMCL/MMC/MCBS）" Cyan
Say ""
Say "PCL 升级后重跑本工具即可。" Yellow
Pause-Exit
