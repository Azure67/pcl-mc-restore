# v1.0.0

首个公开发布版本。

恢复 PCL **2.99.0.0** 中被移除的 **Minecraft 下载** 与 **整合包安装** 功能。

---

## 功能

- **下载 → 原版游戏**：恢复列出并安装 Minecraft 各版本
- **整合包安装**：把 `.zip` / `.mrpack` 拖进窗口即可
- **格式自动识别**：CurseForge / Modrinth / HMCL / MMC / MCBBS

## 核心设计：不靠文件偏移

早期内部版本按固定偏移改字节，同一个版本号的不同构建（快照版 5,985,280 字节 / 普通版 5,980,160 字节）偏移全都不同，直接失效。

本版改成运行时解析 exe 自己的 .NET 元数据定位：

```
PE → CLI header → metadata → #~ / #Strings / #US
  ├─ 按字符串内容定位 → 反查 ldstr 引用 → 按指令骨架识别角色
  ├─ MethodDef 表按方法名取 token / RVA
  ├─ 异常处理表按 IL 偏移现算 try 范围
  └─ 动态 token 现场装配分发器 IL
```

## 会先判断需不需要修

| 检测结果 | 行为 |
|---|---|
| 没有禁用标记 | 提示「本来就能用」，**一个字节都不写** |
| 已经修过 | 提示「补丁已生效」，不重复写 |
| 检测到限制 | 定位并修复 6 处 |
| 结构不认识 | 输出诊断报告，**不改文件** |

判据先用稳定的、再用易变的：主判据是源码常量字段 `RestrictMcDownload` 是否存在，
兜底判据是中文提示文本。即使官方改了提示措辞，只要字段还在也能识别出来。

## 用法

1. 完全退出 PCL（含托盘图标）
2. 下载 `tools/` 下三个文件放到同一文件夹
3. 双击 `PCL修复.bat`

exe 不在旁边时，把 `Plain Craft Launcher 2.exe` 拖到 bat 上。

## 实测

| 内容 | 结果 |
|---|---|
| Minecraft 26.3 | 安装成功，jar 大小与 version json 一致 |
| 我的暮色超能力（Modrinth, 1.7.10+Forge） | 20 mod / 309.7 MB |
| 愚者 0.3.0（Modrinth, 692 MB） | 正确路由 |
| VanillaEra:FaresChron（CurseForge, 1.20.1+Forge 47.3.22） | 334 mod 正常下载 |
| REA Test Pack（CurseForge） | overrides 正确解压 |

修复后的 exe SHA256：`7230E52FC9427263CBB6FDB979006C35B8805E641E23242FD2CA9F618F91DEEB`
（对应官方原版 `5B64D6D540C376390470CEA3AB99D47661E8BCA81BE2BA647EA83E7D2E9428FA`）

## 已知限制

- `InstallPackLauncherPack` 的原语义（zip 里套 `modpack.zip` 的罕见格式）被分发器占用，
  那类包改走解压兜底，其余 6 种格式正常
- `LoaderInit` 的补丁点依赖 VB.NET 匿名委托缓存的固定 IL 骨架，
  若该段被重写会识别失败（**不会弄坏文件**）
- 只对 2.99.0.0 有意义。2.14.0.0 及更早版本功能本来就正常

## 安全性

- 改动前生成 `.orig` 备份 + 带时间戳的 `_备份/` 副本
- 每处修改前逐字节校验，不符即跳过
- 「无需修复」和「已修复」两种情况都不写入
- 随时可用 `-Restore` 回滚

## 注意

本项目是**第三方独立工具**，与 PCL 作者（龙腾猫跃 / LTCat）无关，未经其背书。
不包含 PCL 的任何源代码或二进制文件，也不分发修改后的 PCL。
所有修改都在用户本机执行，使用前请自行备份，风险自负。

PCL 官方仓库：<https://github.com/Meloong-Git/PCL>

## 反馈

如果工具提示「未能识别」，请跑 `PCLFix.ps1 -Report` 并**新建 issue 附上完整输出**，
说明是快照版还是普通版。定位逻辑是模块化的，加适配通常只改一个判断。

---

**完整说明见 [README](README.md)**
