# CreatWall

**A native macOS desktop toolkit for getting to the apps, windows, and information you need.**

CreatWall puts quick actions and glanceable widgets in a compact panel at the top of your screen. Expand it to launch apps, grab a staged file, or check your system. Open the workbench to configure your tools, or use the window sidebar to move between projects and workspaces.

[![The expanded CreatWall panel and its configuration workbench](docs/screenshots/workbench.webp)](docs/screenshots/workbench.webp)

## What you can do

- **Make the panel your own.** Choose a notch-aligned panel or floating capsule, then arrange widgets for weather, app shortcuts, system usage, photos, and more.
- **Keep everyday tools close.** Stage files, jot down notes, use translation and read-aloud, or set a focus timer. Access calendar events, reminders, and macOS Shortcuts from the same workbench.
- **Organize windows by project.** Group running windows into workspaces, switch from the sidebar, and use tiling where it helps. CreatWall embeds the WinMux window-management engine.
- **Personalize the desktop.** Import image and video wallpapers and add desktop components such as a calendar or live typography. Open the system status panel for a closer look at device and connectivity indicators.

## Screenshots

| Workspace sidebar | Project view |
| --- | --- |
| [![Workspace groups and their running windows](docs/screenshots/workspace-sidebar.webp)](docs/screenshots/workspace-sidebar.webp) | [![Project view and a desktop space with a running app](docs/screenshots/project-view.webp)](docs/screenshots/project-view.webp) |
| **Wallpaper library** | **System status** |
| [![Wallpaper library with imported image and video previews](docs/screenshots/wallpaper-library.webp)](docs/screenshots/wallpaper-library.webp) | [![Expanded CreatWall panel next to the system status popover](docs/screenshots/system-status.webp)](docs/screenshots/system-status.webp) |

The screenshots show the Simplified Chinese interface. Third-party apps, websites, artwork, and trademarks appear as part of the demonstration and remain subject to their respective rights.

## Build from source

Use macOS 15 or later and a macOS SDK with Swift 6.2 or later, such as the toolchain included with Xcode 26.

```sh
git clone https://github.com/Alibiner11/CreatWall.git
cd CreatWall
swift build
swift test --no-parallel
```

To run the macOS app bundle, open `CreatWall.xcodeproj` in Xcode, select the **CreatWall** scheme and **My Mac**, and configure Debug signing for your machine before running. The bundled app supplies the identity and privacy descriptions used by macOS. The `start.command` and packaging scripts use a locally installed signing certificate.

Window management requires Accessibility permission. Camera, location, calendar, and reminders use the corresponding macOS permissions when enabled.

## Contributing and security

Use GitHub Issues for bugs and feature requests. See [CONTRIBUTING.md](CONTRIBUTING.md) for the pull request workflow and [SECURITY.md](SECURITY.md) for private vulnerability reporting.

## License

CreatWall's own source code is available for noncommercial use under the [CreatWall Noncommercial License](LICENSE). **You must obtain a separate written license from the CreatWall maintainer before using the project commercially.** This includes paid products or services, commercial redistribution, client work, and internal business use.

For a commercial license, open a [licensing inquiry](https://github.com/Alibiner11/CreatWall/issues/new?template=commercial-license.md) to arrange a private discussion. Third-party code and adapted portions retain their own licenses. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
