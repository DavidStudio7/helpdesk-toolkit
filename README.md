![PowerShell](https://img.shields.io/badge/PowerShell-5.1+-5391FE?logo=powershell&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows&logoColor=white)

# helpdesk-toolkit

A PowerShell script that collects the diagnostic data a Tier 1 technician gathers by hand when a Windows ticket comes in, and exports it as HTML or CSV ready to attach to the ticket.

One run instead of ten minutes of clicking through Settings, `ipconfig` and Event Viewer.

[Versión en español](README.es.md)

---

## Why This Exists

In Tier 1 support, most Windows tickets start with the same checklist: disk space, memory, network configuration, connectivity, the default printer, pending updates and recent errors in Event Viewer. Done by hand, it is slow and easy to skip a step.

Uptime is the one most often missed. With Fast Startup enabled, shutting down is not restarting, so "I already restarted it" is frequently not true. The report shows it on the first screen.

---

## What It Checks

| Section | Data collected | Source |
| --- | --- | --- |
| Sistema | Hostname, user, domain, model, Windows version, last boot, uptime | `Win32_OperatingSystem`, `Win32_ComputerSystem`, registry |
| Disco | Total, used and free space per fixed drive, with a threshold warning | `Win32_LogicalDisk` |
| Memoria | Total, used and available RAM | `Win32_OperatingSystem` |
| Red | Active adapters, IPv4 address, gateway, DNS servers | `Get-NetIPConfiguration` |
| Conectividad | Gateway, a public IP and a DNS name, tested separately | `Test-Connection`, `Resolve-DnsName` |
| Impresoras | Installed printers, default printer, status | `Get-Printer`, `Win32_Printer` |
| Actualizaciones | Pending Windows updates | Windows Update Agent COM API |
| ReinicioPendiente | Whether Windows is waiting for a restart | Registry |
| Eventos | Critical and error events from System and Application | `Get-WinEvent -FilterHashtable` |

Testing the gateway, a public IP and a DNS name separately tells you which layer is failing. If the IP answers and the name does not, the problem is DNS, not "the internet".

---

## Prerequisites

- Windows 10 or 11.
- Windows PowerShell 5.1, included with Windows.
- No external modules and no administrator rights.
- Network access for the connectivity tests and the update search.

---

## Installation

```powershell
git clone https://github.com/DavidStudio7/helpdesk-toolkit.git
cd helpdesk-toolkit
```

If you downloaded the ZIP instead, unblock the script first:

```powershell
Unblock-File .\Get-HelpdeskReport.ps1
```

---

## Configuration

There is no configuration file. Everything is set through parameters, and invalid values are rejected before anything runs.

| Parameter | Description | Default |
| --- | --- | --- |
| `-Export` | `Html`, `Csv` or both | Console only |
| `-OutputPath` | Folder for exported reports | User's Desktop (follows OneDrive redirection) |
| `-DiskWarningPercent` | Free space percentage that triggers a warning (1 to 99) | `15` |
| `-ConnectivityTarget` | Targets for the connectivity test | `1.1.1.1`, `www.microsoft.com` |
| `-EventHours` | How far back to search Event Viewer, in hours (1 to 168) | `24` |
| `-MaxEvents` | Maximum events per log (1 to 100) | `20` |

Full help is built in:

```powershell
Get-Help .\Get-HelpdeskReport.ps1 -Full
```

---

## Usage

```powershell
# Console only
.\Get-HelpdeskReport.ps1

# Console, plus HTML and CSV on the Desktop
.\Get-HelpdeskReport.ps1 -Export Html,Csv

# Save to another folder and look back three days in Event Viewer
.\Get-HelpdeskReport.ps1 -Export Html -OutputPath C:\Temp -EventHours 72
```

If the execution policy blocks the script, allow it for that run only instead of changing the machine's policy:

```powershell
powershell -ExecutionPolicy Bypass -File .\Get-HelpdeskReport.ps1
```

---

## Example Output

Abridged, with made-up data. The script's output labels are in Spanish.

```text
==============================================
 INFORME HELPDESK
 Equipo : PC-RECEPCION-01
 Fecha  : 01/12/2026 09:42:10
 Admin  : No
==============================================

--- Sistema ---

Equipo         : PC-RECEPCION-01
Usuario        : HOTELDEMO\jgarcia
Dominio        : hoteldemo.local
SistemaOp      : Microsoft Windows 11 Pro
VersionWindows : 24H2
UltimoArranque : 19/11/2026 08:15:02
Uptime         : 12d 1h 27m

--- Disco ---

Unidad Etiqueta TotalGB UsadoGB LibreGB LibrePct Estado
------ -------- ------- ------- ------- -------- ------
C:     Sistema    237,9   221,6    16,3      6,9 AVISO: poco espacio
D:     Datos      465,8   120,4   345,4     74,2 OK

--- Conectividad ---

Tipo             Destino           DNS   Ping
----             -------           ---   ----
Puerta de enlace 10.20.30.1        N/A   OK
Externo          1.1.1.1           N/A   OK
Externo          www.microsoft.com FALLA FALLA

--- ReinicioPendiente ---

PorWindowsUpdate : True
PorComponentes   : False
Resumen          : SÍ - reiniciar el equipo

Todas las comprobaciones se completaron sin errores.

Informe HTML: C:\Users\jgarcia\Desktop\HelpdeskReport_PC-RECEPCION-01_20261201_094210.html
Informe CSV : C:\Users\jgarcia\Desktop\HelpdeskReport_PC-RECEPCION-01_20261201_094210.csv
```

This one report already points at three likely causes: drive C: almost full, DNS resolution failing while the public IP answers, and twelve days of uptime with a restart pending.

The CSV is flattened to `Seccion;Elemento;Campo;Valor` because each section has different columns. It uses the regional list separator and number format, so Excel in a Spanish locale opens it in columns with `471,4` rather than `471.4`.

---

## How Failures Are Handled

Every check runs through one function, `Invoke-Check`, inside a `try/catch`. Cmdlets are called with `-ErrorAction Stop`, because `try/catch` does not see non-terminating errors otherwise. A failed check is recorded under "Comprobaciones con incidencias" and the script moves on to the next one.

---

## Limitations

- Runs on the local machine only. There is no remote execution yet.
- The connectivity test uses ICMP. On networks that block ping it reports `FALLA` even when HTTPS works.
- The network section reports IPv4 only.
- The update search can take from 30 seconds to two minutes. On machines managed by WSUS, results reflect the WSUS server, not Microsoft Update.
- Only the first line of each event message is kept.
- The `-RequiresAdmin` mechanism exists, but no current check needs elevation. The Security log, for example, is not read.
- Tested on one machine: Windows 11 Pro 25H2 with Windows PowerShell 5.1. Not yet tested on PowerShell 7 or Windows 10.

---

## Dependencies and Supported Environments

| Component | Role |
| --- | --- |
| Windows PowerShell 5.1 | Runtime |
| CIM (`root\cimv2`) | System, disk, memory and default printer data |
| `NetTCPIP` module | Network configuration |
| `DnsClient` module | Name resolution test |
| `PrintManagement` module | Printer list and status |
| Windows Update Agent | Pending updates search |

All of these ship with Windows 10 and 11.

---

## License

[MIT](LICENSE)

---

## Author

David

[GitHub](https://github.com/DavidStudio7)