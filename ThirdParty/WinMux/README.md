# WinMux in CreatWall

CreatWall embeds the [WinMux](https://github.com/ZimengXiong/WinMux) window-management engine through the `CreatWallWindowManagement` Swift package product. The engine runs inside CreatWall and manages macOS windows through Accessibility. The `creatwall-windows` executable is built from the same package for command-line access to the running app.

From the CreatWall repository root:

```sh
swift build --package-path ThirdParty/WinMux --product creatwall-windows
swift test --package-path ThirdParty/WinMux --no-parallel
```

The vendored baseline is WinMux 0.5.7 at commit `b03256ddd1edeeb33166ff7ff784f04ed3e5d86f`. CreatWall keeps local changes for embedding, including its own settings, lifecycle, and window restoration.

See the [MIT license](LICENSE.txt) and [upstream notices](legal/third-party-license).
