# Windows

Tokenmeter's **service** runs on Windows 10 and 11. There is no Tokenmeter window on Windows: the service watches the inference servers on the PC and you see it from Tokenmeter on a Mac or a Linux desktop, as a member of the [mesh](Mesh.md), or from a terminal with `tokenmeter status`.

> This is new and has been compiled on very few machines. The service was written on Linux, where the parts that read Windows' own commands are tested, but the calls into Windows itself can only be checked by building on Windows. If the build fails, [open an issue](https://github.com/tokenmeter1/Tokenmeter/issues) with the file `Windows\build.ps1` writes.

## 1. Build it

You need the [Swift toolchain for Windows](https://www.swift.org/install/windows) (`winget install --id Swift.Toolchain -e`, which brings Visual Studio's build tools and the Windows SDK) and Git. In a new terminal:

```powershell
git clone https://github.com/tokenmeter1/Tokenmeter.git
cd Tokenmeter
powershell -ExecutionPolicy Bypass -File Windows\build.ps1
```

The first build takes several minutes. It leaves the service at `.build\release\tokenmeter.exe`. When the build fails, the script writes every different error to `windows-build-errors.txt` in the same folder: that file is what to send.

## 2. Install it

```powershell
powershell -ExecutionPolicy Bypass -File Windows\install.ps1
```

This copies the service to `%LOCALAPPDATA%\Tokenmeter`, starts it, and makes it start when you log in (a scheduled task named Tokenmeter, or a shortcut in your Startup folder where Windows won't let your account make a task). No administrator rights are needed.

- The service answers on port 7733 and lets your other machines read it. The first time, Windows asks whether to let it through the firewall: allow it on private networks. Add `-LocalOnly` to keep it to the PC.
- `-Uninstall` removes the service and keeps the usage history.
- Check it with `%LOCALAPPDATA%\Tokenmeter\tokenmeter.exe status`.

The PC that built the service has Swift's own libraries. To run it on another PC, install the Swift toolchain there too, or copy the Swift runtime's DLLs beside `tokenmeter.exe`.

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

Not read yet on Windows: AMD and Intel graphics cards, load of each core, temperatures other than the NVIDIA cards', traffic of disks and network cards, the processor's own watts, and how much of the processor each program uses. A Windows PC can't yet be updated or installed from another machine of the mesh: run `Windows\build.ps1` and `Windows\install.ps1` again for a new version.
