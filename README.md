# 快捷中枢 / Quick Hub

快捷中枢是一个给 Windows 使用的个人程序组启动工具。它把常用软件、文件夹和网址整理成一个个按钮，点击一个按钮就能一次打开整组内容。

Quick Hub is a personal Windows launcher for program groups. It lets you organize apps, folders, files, and websites into buttons, then open a whole group with one click.

## 适合做什么 / What It Is For

- 按工作场景启动软件，例如写作、剪辑、办公、学习、游戏。
- 把程序、文件夹、网页、系统命令放进同一个程序组。
- 延迟启动某个程序组，例如 10 分钟后打开或执行。
- 把常用的 Windows 快捷操作集中到一个小工具里。

- Launch apps by work scenario, such as writing, editing, office work, study, or gaming.
- Put apps, folders, web links, and system commands into one group.
- Start a group after a delay, such as 10 minutes later.
- Keep common Windows shortcuts in one small personal hub.

## 使用方式 / How To Use

下载 Release 里的压缩包，解压后双击：

Download the zip file from Releases, extract it, then double-click:

```text
打开快捷中枢.exe
```

备用入口：

Backup launchers:

```text
打开快捷中枢.vbs
打开快捷中枢.bat
```

## 主要功能 / Features

- 新建、编辑、删除程序组。
- 程序组可以添加 exe、快捷方式、文件夹、文件、网址。
- 支持拖入桌面快捷方式、exe 和文件夹。
- 支持从开始菜单选择应用，适合 Windows 商店应用和开始菜单应用。
- 支持启动参数，可用于锁屏、关机、打开系统设置等命令。
- 支持立即执行或延迟执行，延迟选项包括 1、5、10、20、30、60、120、180、240、300 分钟。
- 支持延迟启动提醒，适合关机、重启等容易误点的任务。
- 最近任务记录会显示已执行和延迟执行的程序组。
- 未执行的延迟任务可以在任务记录里右键取消。
- 支持上方区域和下方区域显示程序组按钮。
- 支持浅色按钮颜色，方便区分不同程序组。
- 支持编辑模式，打开后点击按钮只编辑不执行。
- 支持窗口置顶。
- 支持关闭到托盘。
- 支持随 Windows 启动。
- 支持 `Ctrl + Alt + Q` 显示或最小化主窗口。
- 只允许打开一个主程序，避免重复托盘图标和热键冲突。

- Create, edit, and delete program groups.
- Add exe files, shortcuts, folders, files, and URLs to a group.
- Drag desktop shortcuts, exe files, and folders into the editor.
- Pick apps from the Start Menu, useful for Microsoft Store apps and Start Menu apps.
- Use launch arguments for commands such as lock screen, shutdown, or Windows settings pages.
- Run immediately or after a delay: 1, 5, 10, 20, 30, 60, 120, 180, 240, or 300 minutes.
- Enable delay reminders for risky actions such as shutdown or restart.
- Show recent task records for executed and delayed groups.
- Cancel pending delayed tasks from the task record list.
- Place group buttons in the top or bottom area.
- Use light button colors to distinguish groups.
- Enable edit mode so clicking a group edits it instead of running it.
- Keep the window always on top.
- Minimize to the system tray.
- Start with Windows.
- Use `Ctrl + Alt + Q` to show or minimize the main window.
- Allow only one running instance to avoid duplicate tray icons and hotkey conflicts.

## 常用命令示例 / Command Examples

锁屏 / Lock screen:

```text
程序路径 / Target: rundll32.exe
启动参数 / Arguments: user32.dll,LockWorkStation
```

立即关机 / Shutdown now:

```text
程序路径 / Target: shutdown.exe
启动参数 / Arguments: /s /t 0
```

取消定时关机 / Cancel scheduled shutdown:

```text
程序路径 / Target: shutdown.exe
启动参数 / Arguments: /a
```

打开显示设置 / Open display settings:

```text
程序路径 / Target: ms-settings:display
启动参数 / Arguments:
```

更多示例可以在软件里的“常用命令说明”里查看和修改。

More examples can be viewed and edited from "Command Tips" inside the app.

## 文件说明 / Files

- `打开快捷中枢.exe`: 推荐启动入口 / Recommended launcher.
- `打开快捷中枢.vbs`: 备用隐藏窗口入口 / Backup hidden-window launcher.
- `打开快捷中枢.bat`: 备用批处理入口 / Backup batch launcher.
- `QuickHub/QuickHub.ps1`: 主程序 / Main app script.
- `QuickHub/groups.example.json`: 示例配置 / Example configuration.
- `QuickHub/groups.json`: 本机私人配置，默认不提交到公开仓库 / Local private configuration, ignored by default.
- `QuickHub/command-tips.txt`: 常用命令说明 / Editable command tips.
- `QuickHub/logo.png`: 窗口和托盘图标 / Window and tray icon source.
- `QuickHub/logo.ico`: exe 图标 / exe icon.

## 隐私说明 / Privacy

`QuickHub/groups.json` 里可能包含你的本机路径、网址和个人工作习惯，所以默认已经放进 `.gitignore`，不建议上传到公开仓库。

`QuickHub/groups.json` may contain local paths, URLs, and personal workflow details. It is ignored by default and should not be uploaded to a public repository.
