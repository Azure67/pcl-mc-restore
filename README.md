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

## 背景

PCL（Plain Craft Launcher 2）在 **2.99.0.0**（2026-10-20 发布）这一版移除了 MC 下载功能，
官方 release note 原文：

> 为遵守相关法律法规，PCL 不再提供 MC 下载功能，非常抱歉 qwq……
> 注：与网易微软麻将无关，中国式家长很神奇吧

受影响的版本只有 **2.99.0.0**。2.14.0.0 及更早的版本功能正常，不需要本工具。

## 它做什么

| 功能 | 状态 |
|---|---|
| 下载 → 原版游戏（列出并安装 MC 各版本） | 恢复 |
| 拖入 `.zip` / `.mrpack` 安装整合包 | 恢复 |
| 整合包格式自动识别 | CurseForge / Modrinth / HMCL / MMC / MCBBS |

## 原理

PCL 源码里有一个 `Const RestrictMcDownload As Boolean = True` 的编译期常量，
于是所有 `If RestrictMcDownload Then ... Else ...` 的 **Else 分支被编译器整段删除**，
`ModpackInstall` 退化成一个直接 `Throw` 的桩函数。

本工具用等价的 IL 把那部分代码接回去：

1. **LoaderInit** —— 把"构造一个必然抛异常的假加载器"换回挂载真实的 `DlClientListLoader`
2. **ModpackInstall** —— 把 `Throw` 换成对格式分发器的调用
3. **finally** —— 取消提前 `Dispose`（否则分发器拿到的是已释放的 zip）
4. **异常表** —— 收窄外层 `try` 范围（IL 规范禁止保护区内 `ret`）
5. **分发器** —— 复用原本闲置的 `InstallPackLauncherPack` 方法体，
   写入按 zip 根目录标记分派到 6 种格式的识别逻辑

全部改动共 6 处，不改版本号、不动其它任何功能。

## 兼容性设计

**不依赖任何写死的文件偏移。** 运行时解析 exe 自己的 .NET 元数据：

```
PE → CLI header → metadata → #~ / #Strings / #US 表
  ├─ 在 #US 字符串堆按内容定位 "为遵守相关法律法规" / "关闭下载"
  ├─ 反查引用它们的 ldstr 指令，按后续指令骨架区分角色
  ├─ 解析 MethodDef 表按方法名拿 token / RVA
  ├─ 解析异常处理表，按 IL 偏移现算 try 范围
  └─ 用动态取到的 token 现场装配分发器 IL
```

因此同一版本号的不同构建（快照版 / 普通版）都能处理。

**判据分两层：**

- 主判据：源码常量字段 `RestrictMcDownload` 是否存在（改提示文案也还在）
- 兜底判据：中文提示文本

### 已知边界

| 情况 | 结果 |
|---|---|
| 同版本号不同构建 | 支持 |
| 小版本更新（结构未变） | 大概率支持 |
| 官方解除限制 | 正确识别为"无需修复" |
| 大版本重构 | 可能定位失败 —— **但不会改动文件** |

`LoaderInit` 的补丁点依赖 VB.NET 生成匿名委托缓存的固定 IL 骨架
（`ldstr; ldsfld; brfalse.s; ldsfld; br.s; ldsfld; ldftn; newobj; dup; stsfld; ldnull; ldc.i4.2; newobj`）。
若该段改用其它写法重写，工具会报"未识别"并跳过。

## 下载

- **只要工具**：进入 [`tools/`](tools/) 目录，分别下载 `PCLFix.ps1`、`PCL修复.bat`、`使用说明.txt`，放进同一个文件夹
- **整包下载**：页面右上角 `Code` → `Download ZIP`，解压后用 `tools/` 里的文件

不需要安装任何东西，Windows 自带的 PowerShell 就能跑。

## 用法

**要求**：Windows + PCL 2.99.0.0

1. **完全退出 PCL**（含右下角托盘图标）
2. 双击 `PCL修复.bat`
3. 看到"修复完成"即可

exe 不在工具旁边时，把 `Plain Craft Launcher 2.exe` **拖到 `PCL修复.bat` 上**。

### 命令行

```powershell
# 只看状态
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -Check

# 输出诊断报告（排错用）
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -Report

# 回滚到修复前
powershell -ExecutionPolicy Bypass -File PCLFix.ps1 -Restore
```

## 安全性

- 改动前自动生成 `Plain Craft Launcher 2.exe.orig` 备份
- 每处修改前逐字节校验，位置不符即跳过
- 检测到"无限制版本"或"已修复"时**不写入任何字节**
- 随时可用 `-Restore` 还原

## 常见问题

**双击 bat 一闪而过**
PCL 还在运行。任务管理器确认没有 `Plain Craft Launcher 2.exe` 后重试。

**装整合包时弹"输入版本名称"**
正常，CurseForge 格式的包都会问，随便起个名字。

**拖整合包提示"无法确定适合的操作"**
检查你拖的是不是整合包本体。有些"发布包"外面套了好几层文件夹
（同时含客户端、服务端、说明文档），要拖最里面那个整合包 zip。

**PCL 升级后又不能用了**
重新运行一次本工具。

## 免责声明

本工具仅修改**你本机上的** PCL 程序文件，用于恢复其原有功能。

- 不包含 PCL 的任何源代码或二进制文件
- 与 PCL 作者 **龙腾猫跃 / LTCat** 无关，未经其背书。PCL 项目地址：<https://github.com/Meloong-Git/PCL>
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

No PCL source code or binaries are included. Tested on PCL 2.99.0.0 (snapshot
build). Use at your own risk; always keep a backup.
