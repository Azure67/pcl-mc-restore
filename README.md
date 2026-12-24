# PCL MC Restore

> 恢复 PCL 2.99.0.0 中被移除的 **Minecraft 下载** 与 **整合包安装** 功能。
> 不修改 PCL 源码，只在你本机的 exe 上做几处等价代码还原。

> [!IMPORTANT]
> **本项目是第三方独立工具，与 PCL 作者（龙腾猫跃 / LTCat）无关，未经其背书。**
> PCL 官方仓库：<https://github.com/Meloong-Git/PCL>
>
> 本项目**不包含** PCL 的任何源代码或二进制文件，也不分发修改后的 PCL。
> 所有修改都在用户本机执行，使用前请自行备份，风险自负。

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 这是什么

PCL（Plain Craft Launcher 2）在 **2.99.0.0**（2026-10-20 发布）这一版移除了 MC 下载功能，官方 release note 原文：

> 为遵守相关法律法规，PCL 不再提供 MC 下载功能，非常抱歉 qwq……
> 注：与网易微软麻将无关，中国式家长很神奇吧

受影响的是下载入口和整合包安装。本项目通过修改**你本机**的 PCL 程序文件，把这两条路径接回去。

**只有 2.99.0.0 需要它。** 2.14.0.0 及更早版本功能正常，装了反而是多余的。

## 快速开始

1. **完全退出 PCL**（包括右下角托盘图标，右键 → 退出）
2. 下载 `tools/` 下的三个文件，放进同一个文件夹
3. 双击 `PCL修复.bat`

看到「修复完成，共 6 处」就成功了，打开 PCL 正常使用。

> exe 不在工具旁边也没关系：把 `Plain Craft Launcher 2.exe` **拖到 `PCL修复.bat` 上**即可。

**要求**：Windows + PowerShell（系统自带，无需安装任何东西）+ PCL 2.99.0.0

## 下载

| 方式 | 操作 |
|---|---|
| 只要工具 | 进 [`tools/`](tools/)，分别下载 `PCLFix.ps1`、`PCL修复.bat`、`使用说明.txt` |
| 整包 | 页面右上 `Code` → `Download ZIP`，解压后用 `tools/` 里的文件 |

## 它具体改了什么（2.99.0.0）

源码里有一个 `Const RestrictMcDownload As Boolean = True` 的编译期常量，于是所有
`If RestrictMcDownload Then ... Else ...` 的 **Else 分支被编译器整段删除**，
`ModpackInstall` 退化成一个直接 `Throw` 的桩函数。

本工具用等价的 IL 把那部分接回去，共 6 处：

| # | 位置 | 改动 |
|---|---|---|
| 1 | `LoaderInit` | 把「构造一个必然抛异常的假加载器」换回挂载真实的 `DlClientListLoader` |
| 2 | `ModpackInstall` 末尾 | `Throw` → 调用格式分发器 |
| 3 | `ModpackInstall` 的 `finally` | 取消提前 `Dispose`（否则分发器拿到已释放的 zip） |
| 4 | `ModpackInstall` 异常表 | 收窄外层 `try` 范围（IL 规范禁止保护区内 `ret`） |
| 5 | `InstallPackLauncherPack` 方法头 | 方法体尺寸 219 → 123 字节 |
| 6 | `InstallPackLauncherPack` 方法体 | 写入按 zip 根目录标记分派的格式识别器 |

不改版本号，不动皮肤、Mod 管理、启动等任何其它功能。

整合包格式分派规则：

```
mcbbs.packmeta      → InstallPackMCBBS
mmc-pack.json       → InstallPackMMC
modrinth.index.json → InstallPackModrinth
manifest.json       → InstallPackCurseForge
modpack.json        → InstallPackHMCL
（都不匹配）        → InstallPackCompress
```

代价：`InstallPackLauncherPack` 原本的语义（zip 里再套 `modpack.zip` 的罕见格式）被占用，
那类包今后走解压兜底，其余 6 种格式全部正常。

## 2.99.1 之后：限制方式变了

2.99.1.0 重做了更新流程，还顺手把限制从「编译期常量」改成了**运行时判断**：

```vb
If HasDeveloperKey Then
    ' 正常流程：显示下载页 / 安装整合包 / 修改版本
Else
    加载线程「关闭下载」出错：PCL 不再提供 MC 下载功能，非常抱歉 qwq……
End If
```

`RestrictMcDownload` 常量和「为遵守相关法律法规」那句话都没了，所以旧判据会误报“无需修复”。

现在的做法是：按方法名找到 `ModSecret.get_HasDeveloperKey`，把它被调用的 **6 处** `call`
指令替换成 `ldc.i4.1`（恒真）：

| # | 调用点 | 所属 |
|---|---|---|
| 1 | `ModpackInstall`（选择压缩文件） | ModModpack |
| 2 | `ModpackInstall`（安装主体） | ModModpack |
| 3 | `LoaderInit`（下载页加载器） | PageDownloadInstall |
| 4 | `LoadInstanceFinished`（修改版本） | PageDownloadModify |
| 5 | `InitializeStackResourceVersions`（资源详情） | PageDownloadResourceDetail |
| 6 | `_Lambda$__0`（拖拽处理器） | FormMain |

即 `call get_HasDeveloperKey`（5 字节）→ `ldc.i4.1; nop; nop; nop; nop`。
只改调用点，不动方法体（方法体带异常表，整段改写容易出问题）。

`get_HasDeveloperKey` 正常用户返回 false——所以限制生效。改成恒真后，所有下载相关入口放行。
## 兼容性设计：不靠文件偏移

**这是本项目最关键的设计。** 早期版本按固定偏移改字节，一旦对方不是同一个构建就全部失效
（同版本号的「快照版」和「普通版」体积差 5120 字节，所有偏移都不同）。

现在改成运行时解析 exe 自己的 .NET 元数据：

```
PE → CLI header → metadata → #~ / #Strings / #US 表
  ├─ 在 #US 字符串堆里按内容定位「为遵守相关法律法规」/「关闭下载」
  ├─ 反查引用它们的 ldstr 指令，按后续指令骨架区分角色
  ├─ 解析 MethodDef 表按方法名拿 token / RVA
  ├─ 解析异常处理表，按 IL 偏移现算 try 范围
  └─ 用动态取到的 token 现场装配分发器 IL
```

**一个写死的偏移都没有。** 因此同版本号的不同构建（快照版 / 普通版）都能处理。

### 判据：先判断需不需要修

| 检测结果 | 行为 |
|---|---|
| 没有禁用标记 | 提示「本来就能用」，**一个字节都不写** |
| 已经修过 | 提示「补丁已生效」，不重复写 |
| 检测到限制 | 定位并修复 |
| 结构不认识 | 输出诊断信息，**不改文件** |

判据分两层，先用稳定的、再用易变的：

- **主判据（2.99.1+）**：是否存在 `get_HasDeveloperKey` 方法
- **主判据（2.99.0.0）**：源码常量字段 `RestrictMcDownload` 是否存在（改了提示文案也还在）
- **兜底判据**：中文提示文本（「为遵守相关法律法规」或「不再提供 MC 下载功能」）

## 支持的版本

| 情况 | 支持 | 说明 |
|---|---|---|
| 2.99.2.0（正式版） | ✅ 已实测 | 6,042,624 字节，`8799C6F7…` → `1183B46E…`，`get_HasDeveloperKey` 门控 6 处 |
| 2.99.2.0（快照版） | ✅ 已实测 | 6,047,232 字节，`E06BBAF5…` → `7BFC649C…`，`get_HasDeveloperKey` 门控 6 处 |
| 2.99.1.x | ⚠️ 预期支持 | 同为 `get_HasDeveloperKey` 门控（未实测） |
| 2.99.0.0（快照版） | ✅ 已实测 | 5,985,280 字节，`RestrictMcDownload` 常量，改 6 处 |
| 2.99.0.0（正式版） | ✅ 预期支持 | 5,980,160 字节，结构一致即可定位 |
| 2.14.0.0 及更早 | — 无需 | 本来功能正常 |
| 未来小版本 | ⚠️ 大概率 | 方法结构不变即可 |
| 未来大版本 | ❌ 可能不行 | 见下 |

### 已知边界

`LoaderInit` 的补丁点依赖 VB.NET 生成匿名委托缓存的固定 IL 骨架：

```
ldstr; ldsfld; brfalse.s 07; ldsfld; br.s 16; ldsfld; ldftn; newobj;
dup; stsfld; ldnull; ldc.i4.2; newobj
```

若该段改用其它写法重写，工具会报「未能在 N 处引用中识别出 IL 骨架」并跳过。
这种情况下**不会弄坏文件**。

以上是 2.99.0.0 的边界。2.99.1+ 只依赖方法名 `get_HasDeveloperKey` 和调用点的指令形态，对结构变化更宽容。

## 命令行

```powershell
# 只看状态（只读，不改文件）
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -Check

# 输出诊断报告（反馈问题时用这个）
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -Report

# 回滚到修复前
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -Restore

# 手动指定 exe
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -ExePath "D:\path\to\PCL.exe"
```

## 实测记录

工具在以下内容上验证过（修复后均能正常安装）：

| 内容 | 格式 | 结果 |
|---|---|---|
| Minecraft 26.3 | 原版 | 安装成功，`26.3.jar` 41,483,720 字节与 json 一致 |
| 我的暮色超能力 | Modrinth（MC 1.7.10 + Forge） | 20 mod / 309.7 MB，overrides 完整 |
| 愚者 0.3.0 | Modrinth（692 MB） | 正确路由到 Modrinth 分支 |
| VanillaEra:FaresChron | CurseForge（MC 1.20.1 + Forge 47.3.22） | 334 mod 正常下载 |
| REA Test Pack | CurseForge | overrides 内 config/mods 正确解压 |
| 2.99.2.0 快照版 下载页 | — | 补丁后「下载 → 原版游戏」列出 26.4.1 版本列表 |
| 2.99.2.0 正式版 启动日志 | — | 程序版本：正式版 2.99.2.0 (421)，DlClientList Mojang 正常加载 |

## 常见问题

**双击 bat 一闪而过**
PCL 还在运行。任务管理器确认没有 `Plain Craft Launcher 2.exe` 后重试。

**提示「字节不匹配」或「不在已知适配列表」**
版本不是 2.99.0.0，或结构已变化。工具没动你的文件。见下方「遇到问题怎么反馈」。

**装整合包时弹「输入版本名称」**
正常，CurseForge 格式的包都会问，随便起个名字。

**拖整合包提示「无法确定适合的操作」**
检查你拖的是不是整合包本体。有些「发布包」外面套了好几层文件夹
（同时含客户端、服务端、说明文档），要拖最里面那个整合包 zip。

**PCL 升级后又不能用了**
重新运行一次本工具。

**杀毒软件报警**
脚本类文件（`.bat` + `.ps1`）的常见误报。被拦时右键属性勾「解除锁定」，
或直接跑 `PCLFix.ps1 -Check`（只读，不写文件）。

## 遇到问题怎么反馈

工具会自己判断能不能处理，**不会瞎改**。如果它说处理不了，请按下面步骤收集信息：

### 1. 运行诊断

```powershell
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -Report
```

### 2. 复制输出

会打印类似这样的内容：

```
=== 诊断报告 ===
  version              2.99.0.0
  size                 5980160
  sha256               CB4FA96A2CCCB1D111372E8F05CCD9CA7621097D57C343B70FAB6F420CC9C945
  tokRestrict          0x700045EB
  tokClose             0x7001498A
  restrictField        存在(Literal=True)
  loaderInit           0x2C79E
  throwAt              0x105F6
  launcherPackToken    0x060001F9
  dispatcherLen        123
  MC 下载（LoaderInit）        @0x2C79E  未修复
  ...
```

### 3. 开 issue 并粘贴

新建 issue，标题写上版本号，正文贴诊断报告，再补充一句：

- 你的 PCL 从哪下载的（官网 / 快照通道 / 别人发的）
- 是快照版还是普通版（PCL 设置 → 关于里能看到）

### 反馈模板

```markdown
**PCL 版本**：2.99.0.0（快照版 / 普通版）
**文件大小**：5980160 字节
**问题**：运行工具后提示 ____

<details>
<summary>诊断报告</summary>

（粘贴 -Report 的完整输出）

</details>
```

之所以只要这些：所有定位结果都在报告里，有它们就能判断是「结构变了需要加适配」
还是「版本本来就不用修」。**定位逻辑是模块化的（找字符串 → 找引用 → 认骨架），
加适配通常只改一个判断，不需要重写。**

仓库里也有现成的 issue 模板（[新建 issue](../../issues/new/choose) 时自动出现），
填好环境信息就行。

## 安全性

- 改动前自动生成 `Plain Craft Launcher 2.exe.orig` 备份，另存一份带时间戳的到 `_备份/`
- 每处修改前逐字节校验，位置不符即跳过
- 检测到「无限制版本」或「已修复」时**不写入任何字节**
- PCL 正在运行时拒绝执行
- 随时可用 `-Restore` 还原

## 免责声明

本工具仅修改**你本机上的** PCL 程序文件，用于恢复其原有功能。

- 不包含 PCL 的任何源代码或二进制文件
- 与 PCL 作者 **龙腾猫跃 / LTCat** 无关，未经其背书。
  PCL 项目地址：<https://github.com/Meloong-Git/PCL>
- 使用前请自行备份，使用风险自负

请遵守你所在地区的法律法规与软件许可协议。

## 许可

[MIT](LICENSE)

---

## English

A patcher that restores the Minecraft download and modpack-install features
removed in PCL 2.99.0.0.

It does **not** rely on hardcoded file offsets — it parses the assembly's own
.NET metadata at runtime (`#US` / `#~` / `#Strings` heaps, MethodDef table,
exception-handler table) to locate the patch sites, so different builds sharing
the same version number are handled correctly.

The tool first decides whether a patch is needed at all (by checking for the
`RestrictMcDownload` constant field and its user-facing message), and writes
nothing when the target is already fine or unrecognized.

No PCL source code or binaries are included. Tested on PCL 2.99.0.0 (snapshot
build), Minecraft 26.3, and several CurseForge / Modrinth modpacks.

Use at your own risk; always keep a backup. Licensed under MIT.
