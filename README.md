<p align="center">
  <img src="docs/icon.png" width="128" alt="Task Manager icon">
</p>

<h1 align="center">Task Manager for Mac</h1>

<p align="center">A native Windows 11-style Task Manager for macOS.<br>Universal app for Apple Silicon and Intel.</p>

<p align="center"><a href="https://github.com/mellodjpt/Task-Manager-for-Mac/releases/latest"><b>Download the latest release</b></a></p>

![Processes tab](docs/screenshots/processes.png)

![Performance tab](docs/screenshots/performance.png)

*The app in Portuguese. Process names are blurred for privacy.*

## About

The tabs, menus and commands follow the Windows 11 Task Manager, in a native Mac window. It is written in Swift with SwiftUI and AppKit, and shows real data from your Mac. In the app itself the name is simply **Task Manager**, translated into your language.

## Features

| Tab | What it does |
| --- | --- |
| **Processes** | Apps, background processes and system processes with CPU, memory, disk, network and GPU use. Helper processes are grouped under their app. End a task or turn on efficiency mode. |
| **Performance** | Live graphs for CPU (overall or per logical processor), memory, disks, network and GPU, with details such as speed, cores, caches, swap and link speed. |
| **App history** | CPU time and network use per app, counted only while Task Manager is open. |
| **Startup apps** | Launch agents that start with your session. Enable or disable them, or open the macOS login items. |
| **Users** | Processes and resource use per user. |
| **Details** | Every process with PID, status, user, CPU time, memory, threads, handles, architecture and path. Set the priority or end a whole process tree. |
| **Services** | launchd services. Start, stop or restart those of your user. |
| **Settings** | Start page, update speed, language, app name, theme, always on top and grouping. |

Also included:

- Search by name or PID.
- Run a new task by app name, path or address.
- A confirmation before any task is ended or any app is closed.
- **Clean RAM**, which empties the macOS file cache and then lists the apps using the most memory, so that you can choose which ones to close.
- Light and dark themes.

## Languages

English, Portuguese, French, Spanish, German and Italian. The app follows the language of macOS and falls back to English.

In **Settings › Language and name** you can choose the language and the name of the app independently of each other and of macOS. For example, on a Mac in French you can use the app in English, named "Task Manager". The language, and the name in the menu bar, change when the app is reopened. macOS decides the name shown in the Finder, the Dock and other parts of the system.

## Requirements

- macOS 13 Ventura or later
- A Mac with Apple Silicon or Intel

## Installation

1. Download `Task-Manager-1.0.0.zip` from the [latest release](https://github.com/mellodjpt/Task-Manager-for-Mac/releases/latest) and open it to unzip the app.
2. Move **Task Manager** to your **Applications** folder.
3. Open it. The app is not notarised by Apple, so macOS blocks it the first time:
   - **macOS 15 or later:** close the warning, open **System Settings › Privacy & Security**, scroll down to **Security**, click **Open Anyway** and confirm.
   - **macOS 13 and 14:** Control-click the app in the Finder, choose **Open**, and click **Open** again.

You only need to do this once. Each release lists the SHA-256 of the zip, which you can compare with:

```bash
shasum -a 256 ~/Downloads/Task-Manager-1.0.0.zip
```

## Building from source

You need Apple's Command Line Tools (`xcode-select --install`) with Swift 6. There are no other dependencies.

```bash
git clone https://github.com/mellodjpt/Task-Manager-for-Mac.git
cd Task-Manager-for-Mac
./build.sh
```

The universal app is created at `build/Task Manager.app`.

## Known limitations

- The app has an ad hoc signature. It is not signed with a Developer ID and is not notarised.
- The Intel version was tested only under Rosetta on an Apple Silicon Mac, not on a real Intel Mac.
- It was tested on macOS 15. macOS 13 and 14 are supported by the build but were not tested.
- On Intel Macs some values are not available, such as the current CPU speed and the GPU use of each process. They are hidden or shown as "—".
- **Clean RAM** only empties the file cache, using the macOS `purge` tool, and needs an administrator password, which macOS itself asks for. It does not reduce the memory that apps are using.
- System processes, and those of other users, may refuse to be ended. System services can be viewed but not changed.
- Disk use and handles are only available for your own processes.
- Efficiency mode is only shown for processes where it was turned on in this app.
- Some readings rely on system interfaces that Apple does not document, and may change in future versions of macOS.

## Disclaimer

This is an independent project. It is not affiliated with, endorsed by or sponsored by Microsoft or Apple. Windows is a trademark of Microsoft. macOS, Mac and Finder are trademarks of Apple Inc.
