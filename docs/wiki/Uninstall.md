# Uninstall

Your usage history is kept unless you delete it yourself (paths below).

## macOS

1. Quit Tokenmeter (menu bar panel › **Quit**, or `pkill -x Tokenmeter`).
2. If it opens at login, switch off **Open at Login** in Settings › General first.
3. Drag `/Applications/Tokenmeter.app` to the Trash.
4. If you linked the command: `sudo rm /usr/local/bin/tokenmeter`.
5. If you installed a coding-agent reporter, remove it in Settings › Agents before step 3 (or delete `~/.omp/agent/extensions/tokenmeter.ts`).

To delete your history and settings too:

```sh
rm -rf ~/Library/Application\ Support/Tokenmeter
defaults delete io.github.tokenmeter1.tokenmeter
```

## Linux, installed with the script

From the release folder or the clone you installed from:

```sh
Linux/install.sh --uninstall      # or ./install.sh --uninstall in a release folder
```

This removes the service, the app, the menu entry and the widget, and keeps your usage history. To delete that too:

```sh
rm -rf ~/.local/share/Tokenmeter
```

## Linux, Flatpak

Remove the service and widget it set up outside the sandbox first, then the app:

```sh
flatpak run io.github.tokenmeter1.tokenmeter --remove-host
flatpak uninstall io.github.tokenmeter1.tokenmeter
```
