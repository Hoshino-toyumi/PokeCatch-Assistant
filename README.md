# PokeCatch 挂机助手

Windows 10/11 下的 PokeCatch 挂机辅助工具：独立浏览器目录、系统托盘运行、自动备份与恢复。当前版本为 **v1.2.4（托盘优化版）**。

**[前往 GitHub Releases 下载最新版本](https://github.com/Hoshino-toyumi/PokeCatch-Assistant/releases/latest)**

> 可执行文件和源码归档均作为 Release 附件发布，不在 README 中内嵌打包内容。源码仓库只保存可读源码、构建脚本和测试。

## v1.2.4 更新重点

- **快速唤起已有实例**：挂机进行中再次运行新版 exe，只会请求显示当前游戏窗口，不重启浏览器，也不会替换正在运行的程序。
- **托盘菜单直接响应**：常规挂机时，右键菜单由 Windows 消息循环直接处理，不再等待旧循环的固定睡眠。
- **后台任务串行执行**：自动备份和托盘注册表检查在后台串行执行，不阻塞界面响应。
- **及时释放锁**：仅当 `instance.lock` 确实被运行时占用时才视作已有实例；已退出的旧进程留下的锁文件不会阻止冷启动。

## 下载 v1.2.4

请从 [v1.2.4 Release 页面](https://github.com/Hoshino-toyumi/PokeCatch-Assistant/releases/tag/v1.2.4) 下载以下附件：

| Release 附件 | 说明 |
| --- | --- |
| `PokeCatch.exe`（中文显示标签 `PokeCatch挂机.exe`） | Windows 可执行程序，下载后直接运行 |
| `PokeCatch-Assistant-1.2.4-source.zip`（中文显示标签 `PokeCatch挂机助手-1.2.4-源码.zip`） | 与 v1.2.4 标签一致的完整源码归档，包含构建脚本、使用说明和测试 |
| `SHA256SUMS.txt` | 上述附件的 SHA-256 校验值 |

GitHub 会过滤 Release 附件文件名中的非 ASCII 字符，因此附件本体使用上面的 ASCII 文件名，并在 Release 中设置了中文显示标签。`PokeCatch.exe` 就是原始构建产物 `PokeCatch挂机.exe`，内容逐字节一致；它由本仓库的 `Launcher.cs`、`payload.ps1` 和 `build.ps1` 编译生成。源码归档是完整文件本体，不是 README 内的代码片段或内嵌数据。

## 从旧版切换

1. 想继续当前挂机时，不需要立刻更新。新版发现同一数据目录已有助手运行时，只会发送显示窗口请求，不会替换正在运行的程序。
2. 要启用新托盘菜单，请先用旧托盘菜单的「退出（停止挂机）」正常退出一次，等备份完成，再运行新版。**只需换 exe，不要删除配置、内核或浏览器目录。**
3. 如果任务栏固定的是旧 exe，建议在旧版退出后把新版放回原快捷方式指向的位置；如果决定放到新位置，则重新固定新程序。使用开机自启时也应更新旧快捷方式。

## 操作

- 单击托盘图标左键，或再次运行新版 exe：显示现有游戏窗口，不重启正在挂机的浏览器。如果游戏窗口已关闭，则请求重新打开。
- 右键托盘图标：打开菜单。在常规挂机期间，菜单由 Windows 消息循环直接响应，不再等待旧循环的固定睡眠。自动备份与托盘注册表检查在后台串行执行。
- 「重新打开游戏窗口」「恢复最近备份」「退出」仍然是会影响当前游戏的显式操作，与单击显示不同。

更详细的原始说明见 [使用说明](使用说明.md)。

## 运行时数据

- 默认数据目录：`%LOCALAPPDATA%\PokeCatch\PokeCatch-Data`。
- 此前设置了 `POKECATCH_DATA` 时，请继续使用相同设置。
- 程序使用独立浏览器配置，不会改动系统默认浏览器；首次运行会把独立 Chrome 内核下载到数据目录（约 175 MB）。
- 使用说明和源码包不包含个人配置、游戏存档、登录信息或浏览器内核。

## 从源码构建与测试

环境：Windows、Windows PowerShell 5.1、.NET Framework 4.x（使用系统自带的 C# 编译器，无需还原第三方包）。

在项目目录运行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\test-launcher.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\instance.ps1
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File .\tests\tray.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\packaged-instance.ps1 -Exe .\PokeCatch挂机.exe
```

测试使用临时数据目录，不操作当前挂机会话。构建生成的 `PokeCatch挂机.exe` 和源码压缩包不提交进 Git，而是以 `PokeCatch.exe`、`PokeCatch-Assistant-1.2.4-source.zip` 的文件名作为 Release 附件上传。

## 项目结构

| 路径 | 作用 |
| --- | --- |
| `Launcher.cs` | 启动器：实例检测、数据目录迁移、负载解包与启动业务脚本 |
| `payload.ps1` | 业务脚本：挂机窗口、托盘、备份等 |
| `build.ps1` | 使用 .NET Framework `csc.exe` 生成可执行文件 |
| `app.ico`、`app.manifest` | 程序图标与普通权限清单 |
| `test-launcher.ps1`、`tests/` | 启动器与关键逻辑的隔离回归测试 |
| `使用说明.md` | 原版使用与升级说明 |

## 校验下载

下载后可在 PowerShell 中计算并核对附件哈希：

```powershell
Get-FileHash -Algorithm SHA256 .\PokeCatch.exe
Get-FileHash -Algorithm SHA256 .\PokeCatch-Assistant-1.2.4-source.zip
```

校验值以 Release 中的 `SHA256SUMS.txt` 为准。
