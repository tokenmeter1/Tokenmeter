# Windows

Tokenmeter's **service** runs on Windows 10 and 11. There is no Tokenmeter window on Windows: the service watches the inference servers on the PC and you see it from Tokenmeter on a Mac or a Linux desktop, as a member of the [mesh](Mesh.md), or from a terminal with `tokenmeter status`.

> This is new and has been compiled on very few machines. The service was written on Linux, where the parts that read Windows' own commands are tested, but the calls into Windows itself can only be checked by building on Windows. If the build fails, [open an issue](https://github.com/tokenmeter1/Tokenmeter/issues) with the file `Windows\build.ps1` writes.

## Install it from a release

From 0.9.17 a release can carry `Tokenmeter-<version>-windows-x64.msi`. Open it, or run `msiexec /i Tokenmeter-<version>-windows-x64.msi`. It installs for your account only and asks for no administrator rights: the service, Swift's runtime libraries and Microsoft's C++ runtime go to `%LOCALAPPDATA%\Tokenmeter`, and it starts the service and makes it start when you log in, just as `Windows\install.ps1` does (below). Nothing else needs to be installed on the PC.

- `msiexec /i Tokenmeter-<version>-windows-x64.msi LOCALONLY=1` keeps the service to the PC (as `-LocalOnly` does). Give it again with each new version, or the new one lets other machines read it again.
- A newer MSI installs over the old one, and over a service that `install.ps1` installed.
- Uninstall it from **Settings > Apps** (it is listed as **Tokenmeter Service**). The usage history is kept.
- The MSI isn't signed, so Windows SmartScreen may warn the first time: choose **More info**, then **Run anyway**.
- When something goes wrong, `msiexec /i Tokenmeter-<version>-windows-x64.msi /l*v install.log` writes what happened to `install.log`.

Then [add it to your mesh](#3-add-it-to-your-mesh).

## 1. Build it

You need the [Swift toolchain for Windows](https://www.swift.org/install/windows) (`winget install --id Swift.Toolchain -e`, which brings Visual Studio's build tools and the Windows SDK) and Git. In a new terminal:

```powershell
git clone https://github.com/tokenmeter1/Tokenmeter.git
cd Tokenmeter
powershell -ExecutionPolicy Bypass -File Windows\build.ps1
```

The first build takes several minutes. It leaves the service at `.build\release\tokenmeter.exe` (with Swift 6.4, in a `Release` folder under `.build\out\Products` when Windows won't let it make the `.build\release` link; the scripts look in both). When the build fails, the script writes every different error to `windows-build-errors.txt` in the same folder: that file is what to send.

## 2. Install it

```powershell
powershell -ExecutionPolicy Bypass -File Windows\install.ps1
```

This copies the service to `%LOCALAPPDATA%\Tokenmeter`, starts it, and makes it start when you log in (a scheduled task named Tokenmeter, or a shortcut in your Startup folder where Windows won't let your account make a task). No administrator rights are needed.

- The service answers on port 7733 and lets your other machines read it. The first time, Windows asks whether to let it through the firewall: allow it on private networks. Add `-LocalOnly` to keep it to the PC.
- `-Uninstall` removes the service and keeps the usage history.
- Check it with `%LOCALAPPDATA%\Tokenmeter\tokenmeter.exe status`.

The PC that built the service has Swift's own libraries. To run it on another PC, install the MSI there (next section), or install the Swift toolchain there too, or copy the Swift runtime's DLLs beside `tokenmeter.exe`.

## The icon beside the clock

From 0.9.23 the install (the MSI and `install.ps1` alike) puts Tokenmeter's icon in the notification area, so you can see that the service runs. Windows tucks new icons under the **^** arrow: drag it out beside the clock to keep it in view.

- **Green** dial: the service is running. The needle swings over while a server is writing. **Grey**: the service isn't answering.
- Rest the pointer on it and it says whether the service is running or stopped, with the number of servers and the tokens a second.
- **Click** it to open the dashboard in your browser (the same pages a phone sees, read from this PC).
- **Right-click** for **Start**, **Stop** or **Restart the Service**, and **Hide This Icon**.

The icon is a small script (`tray.ps1`, beside the service) that asks the service on this PC every five seconds; it starts when you log in, from a shortcut named **Tokenmeter Icon** in your Startup folder. Install with `install.ps1 -NoIcon` to leave it out, or delete that shortcut. It only shows the service: closing or hiding it doesn't stop the service.

## Make the MSI (for a release)

`Windows\build.ps1 -Msi` builds the service and packs it as `dist\Tokenmeter-<version>-windows-x64.msi` (`-arm64` on an Arm PC); `Windows\package.ps1` packs a service that is already built. The version is the one the service reports (`App\StatusJSON.swift`), or give another with `Windows\package.ps1 -Version 0.9.17`. It needs WiX Toolset 5, a .NET tool, installed once:

```powershell
winget install Microsoft.DotNet.SDK.8
dotnet tool install --global wix --version 5.0.2
```

The script adds WiX's Util extension itself the first time. The MSI holds `tokenmeter.exe`, any DLLs the build left beside it, every DLL of the Swift runtime the build used (the folder of `swiftCore.dll` in `PATH`) and Microsoft's C++ runtime from the Visual Studio build tools that Swift installed. What it installs and runs is in `Windows\Tokenmeter.wxs`; the start at login is `install.ps1 -Msi`, installed beside the service.

Copy the MSI into the `dist` folder on the machine you release from, and `scripts/release.sh dist` uploads it with the other packages ([Releases](Development.md#releases)).

Signing is optional. With a code-signing certificate, sign the MSI before it is uploaded (`signtool sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 /f cert.pfx /p <password> Tokenmeter-<version>-windows-x64.msi`), and SmartScreen stops warning once the certificate has a reputation.

## 3. Add it to your mesh

On your Mac or Linux desktop the PC shows up on the **Mesh** page by itself when both are on the same network (allow it there once). Otherwise add its address: `tokenmeter mesh add <address>:7733`.

## What is read on Windows

| | |
|---|---|
| Inference servers | Every engine Tokenmeter knows that answers over HTTP on the PC (llama.cpp, Ollama, LM Studio, vLLM, LiteLLM and the others), as on Linux. The engines for Apple silicon only are left out. |
| NVIDIA cards | Load, memory, temperature, power, fan, clocks and the processes on each card, from `nvidia-smi.exe`, which the NVIDIA driver installs. |
| Memory | Total, in use, and the page file, from Windows itself. |
| Processor | Load of the whole processor (every core shows the same figure), its name, and the number of cores. |
| Processes and ports | Which program listens on which port and how much memory it uses, from `tasklist` and `netstat`. |
| Engine Proxy, MCP Proxy, agents' reports, the mesh, alerts | As on Linux. |

Not read yet on Windows: AMD and Intel graphics cards, load of each core, temperatures other than the NVIDIA cards', traffic of disks and network cards, the processor's own watts, and how much of the processor each program uses. A Windows PC can't yet be updated or installed from another machine of the mesh: install the new version's MSI, or run `Windows\build.ps1` and `Windows\install.ps1` again.
