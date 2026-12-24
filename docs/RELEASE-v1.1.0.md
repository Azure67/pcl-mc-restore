# v1.1.0

支持 PCL **2.99.1+** 的新限制方式（已在 2.99.2.0 上实测）。

---

## 背景

2.99.1.0 重做更新流程后，限制不再用编译期常量：

- 2.99.0.0：`Const RestrictMcDownload = True`，编译器把 `Else` 分支整段删掉
- 2.99.1+：改成运行时判断 `ModSecret.get_HasDeveloperKey`，旧字段和「为遵守相关法律法规」文案都没了

所以旧版判据会误报“无需修复”，补丁也不再生效。

## 本版改动

按方法名找到 `get_HasDeveloperKey`，扫描所有方法体里的 `call` 指令，命中且后接
条件分支的共 **6 处**，逐处替换为 `ldc.i4.1`（恒真）：

| # | 方法 | 所属 |
|---|---|---|
| 1 | `ModpackInstall`（选压缩文件） | ModModpack |
| 2 | `ModpackInstall`（安装主体） | ModModpack |
| 3 | `LoaderInit`（下载页加载器） | PageDownloadInstall |
| 4 | `LoadInstanceFinished`（修改版本） | PageDownloadModify |
| 5 | `InitializeStackResourceVersions`（资源详情） | PageDownloadResourceDetail |
| 6 | `_Lambda$__0`（拖拽处理） | FormMain |

只改调用点，不改方法体；每处 5 字节 `28 <token>` → `17 00 00 00 00`。

## 实测

- **2.99.2.0 正式版**（6,042,624 字节，`8799C6F7…`）→ 修复后 `1183B46E…`：
  启动日志 `程序版本：正式版 2.99.2.0 (421)`，`DlClientList Mojang` 正常加载，无「关闭下载」报错
- **2.99.2.0 快照版**（6,047,232 字节，`E06BBAF5…`）→ 修复后 `7BFC649C…`：
  启动日志不再出现「关闭下载」报错，`DlClientList Mojang` 正常加载，
  UI「下载 → 原版游戏」列出 26.4.1 等版本
- **2.99.0.0**（旧逻辑）回归通过：原版仍识别为 6 处未修复，已修复版识别为已修复

> 正式版与快照版同为 2.99.2.0，但构建不同（exe 大小/哈希不同，补丁点偏移也不同）。
> 工具按方法名 `get_HasDeveloperKey` + 调用点指令形态定位，两版都自动找到 6 处。

正式版来源（来自 PCL 服务器 `ServerConfig.json` 的 `Update.Release.DownloadUrls`）：
`https://github.com/Meloong-Git/PCL/raw/main/最新正式版.zip`
V1.1.0 实测时对应 VersionCode 421，Zip SHA256 `94222DAD…`。

## 升级须知

- 直接覆盖旧版脚本即可，无需重新下载 exe
- PCL 更新后仍需重新运行本工具
- `-Check` / `-Report` / `-Restore` 用法不变

---

**完整说明见 [README](../README.md)**
