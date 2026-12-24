# Oceana

Oceana puts https://oceana3d.vercel.app/ on your Mac's desktop as a live wallpaper. The menu bar, widgets and desktop icons stay on top of it, and clicks go straight through to the desktop.

Needs macOS 13 or later and the Xcode Command Line Tools. You don't need admin rights.

## Build and run

```sh
xcode-select --install   # only if swiftc isn't installed yet
cd ~/Downloads/oceana
chmod +x install.sh
./install.sh
```

The script downloads the page into the app so it works offline, compiles `Oceana.swift`, signs the app, installs it to `~/Applications/Oceana.app` and opens it. Look for 🌊 in the menu bar:

- **Reload** reloads the wallpaper on every screen.
- **Open at Login** turns starting at login on or off. If macOS asks, switch Oceana on in System Settings > General > Login Items.
- **Quit Oceana** quits it.

## Refresh the offline copy

```sh
./install.sh --refresh
```

This downloads the page again into the installed app, re-signs it and restarts it. Running `./install.sh` again also works.

## Uninstall

1. Click 🌊 and untick **Open at Login**.
2. Click **Quit Oceana**.
3. Run `rm -rf ~/Applications/Oceana.app`.
