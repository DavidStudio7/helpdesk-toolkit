#Requires -Version 5.1
<#
.SYNOPSIS
    Genera un informe de diagnóstico de un equipo Windows para adjuntar a un ticket.

.DESCRIPTION
    Recopila en una sola ejecución lo que se pide al abrir una incidencia:
    sistema, disco, memoria, red, impresoras, actualizaciones pendientes y
    errores recientes del visor de eventos. Si una comprobación falla, el
    script continúa y deja el error anotado en el informe.
    Funciona sin permisos de administrador; lo que necesite elevación se indica.

.PARAMETER Export
    Formatos de exportación además de la consola: Html, Csv o ambos.

.PARAMETER OutputPath
    Carpeta donde se guardan los informes. Por defecto, el Escritorio del
    usuario (respeta la redirección de OneDrive).

.PARAMETER DiskWarningPercent
    Porcentaje de espacio libre por debajo del cual se avisa. Por defecto, 15.

.PARAMETER ConnectivityTarget
    Destinos para la prueba de conectividad (IP o nombre DNS).
    La puerta de enlace se prueba siempre.

.PARAMETER EventHours
    Horas hacia atrás para buscar errores en el visor de eventos. Por defecto, 24.

.PARAMETER MaxEvents
    Número máximo de eventos por registro. Por defecto, 20.

.EXAMPLE
    .\Get-HelpdeskReport.ps1
    Muestra el informe solo por consola.

.EXAMPLE
    .\Get-HelpdeskReport.ps1 -Export Html
    Muestra el informe y lo guarda en HTML en el Escritorio.

.EXAMPLE
    .\Get-HelpdeskReport.ps1 -Export Html,Csv -OutputPath C:\Temp -EventHours 72
    Exporta a HTML y CSV en C:\Temp y revisa los eventos de las últimas 72 horas.

.NOTES
    Autor    : David (DavidStudio7)
    Versión  : 0.1.0
    Requiere : Windows 10/11, PowerShell 5.1 o superior.
#>
[CmdletBinding()]
param(
    [ValidateSet('Html', 'Csv')]
    [string[]]$Export,

    [ValidateNotNullOrEmpty()]
    [string]$OutputPath = [Environment]::GetFolderPath('Desktop'),

    [ValidateRange(1, 99)]
    [int]$DiskWarningPercent = 15,

    [ValidateNotNullOrEmpty()]
    [string[]]$ConnectivityTarget = @('1.1.1.1', 'www.microsoft.com'),

    [ValidateRange(1, 168)]
    [int]$EventHours = 24,

    [ValidateRange(1, 100)]
    [int]$MaxEvents = 20
)

Set-StrictMode -Version Latest

Write-Verbose "Export             : $($Export -join ', ')"
Write-Verbose "OutputPath         : $OutputPath"
Write-Verbose "DiskWarningPercent : $DiskWarningPercent"
Write-Verbose "ConnectivityTarget : $($ConnectivityTarget -join ', ')"
Write-Verbose "EventHours         : $EventHours"
Write-Verbose "MaxEvents          : $MaxEvents"

# --- ¿Se ejecuta como administrador? ---
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Verbose "Ejecutando como administrador: $IsAdmin"

# --- Dónde se guardan los resultados y los errores ---
$Report      = [ordered]@{}
$CheckErrors = New-Object System.Collections.Generic.List[object]

function Invoke-Check {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock,

        [switch]$RequiresAdmin
    )

    if ($RequiresAdmin -and -not $IsAdmin) {
        Write-Warning "[$Name] Requiere permisos de administrador. Se omite."
        $CheckErrors.Add([pscustomobject]@{ Check = $Name; Error = 'Requiere permisos de administrador' })
        return
    }

    Write-Verbose "Ejecutando comprobación: $Name"
    try {
        $Report[$Name] = & $ScriptBlock
    }
    catch {
        Write-Warning "[$Name] Error: $($_.Exception.Message)"
        $CheckErrors.Add([pscustomobject]@{ Check = $Name; Error = $_.Exception.Message })
    }
}

# --- Bloque 3: Sistema ---
Invoke-Check -Name 'Sistema' -ScriptBlock {
    $os  = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $cs  = Get-CimInstance -ClassName Win32_ComputerSystem  -ErrorAction Stop
    $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    $uptime = (Get-Date) - $os.LastBootUpTime

    [pscustomobject]@{
        Equipo         = $env:COMPUTERNAME
        Usuario        = "$env:USERDOMAIN\$env:USERNAME"
        Dominio        = $cs.Domain
        Fabricante     = $cs.Manufacturer
        Modelo         = $cs.Model
        SistemaOp      = $os.Caption
        VersionWindows = $reg.DisplayVersion
        Compilacion    = $os.BuildNumber
        UltimoArranque = $os.LastBootUpTime
        Uptime         = '{0}d {1}h {2}m' -f $uptime.Days, $uptime.Hours, $uptime.Minutes
    }
}

# --- Bloque 4: Disco ---
Invoke-Check -Name 'Disco' -ScriptBlock {
    Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop |
        ForEach-Object {
            $freePct = if ($_.Size) { [math]::Round(($_.FreeSpace / $_.Size) * 100, 1) } else { 0 }

            [pscustomobject]@{
                Unidad   = $_.DeviceID
                Etiqueta = $_.VolumeName
                TotalGB  = [math]::Round($_.Size / 1GB, 1)
                UsadoGB  = [math]::Round(($_.Size - $_.FreeSpace) / 1GB, 1)
                LibreGB  = [math]::Round($_.FreeSpace / 1GB, 1)
                LibrePct = $freePct
                Estado   = if ($freePct -lt $DiskWarningPercent) { 'AVISO: poco espacio' } else { 'OK' }
            }
        }
}

# --- Bloque 5: Memoria ---
Invoke-Check -Name 'Memoria' -ScriptBlock {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop

    $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $freeGB  = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
    $usedPct = [math]::Round((($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / $os.TotalVisibleMemorySize) * 100, 1)

    [pscustomobject]@{
        TotalGB      = $totalGB
        EnUsoGB      = [math]::Round($totalGB - $freeGB, 1)
        DisponibleGB = $freeGB
        UsoPct       = $usedPct
    }
}

# --- Bloque 6a: Red ---
Invoke-Check -Name 'Red' -ScriptBlock {
    Get-NetIPConfiguration -ErrorAction Stop |
        Where-Object { $_.NetAdapter.Status -eq 'Up' } |
        ForEach-Object {
            $cfg = $_
            $ip  = ''
            $gw  = ''
            $dns = ''

            # Con StrictMode, comprobamos que cada dato existe antes de leerlo
            if ($cfg.IPv4Address)        { $ip = ($cfg.IPv4Address        | ForEach-Object { $_.IPAddress }) -join ', ' }
            if ($cfg.IPv4DefaultGateway) { $gw = ($cfg.IPv4DefaultGateway | ForEach-Object { $_.NextHop })   -join ', ' }
            if ($cfg.DNSServer) {
                $dns = ($cfg.DNSServer |
                    Where-Object { $_.AddressFamily -eq 2 } |      # 2 = IPv4
                    ForEach-Object { $_.ServerAddresses }) -join ', '
            }

            [pscustomobject]@{
                Adaptador   = $cfg.InterfaceAlias
                Descripcion = $cfg.InterfaceDescription
                IPv4        = $ip
                Gateway     = $gw
                DNS         = $dns
            }
        }
}

# --- Bloque 6b: Conectividad ---
Invoke-Check -Name 'Conectividad' -ScriptBlock {
    $gateways = @(Get-NetIPConfiguration -ErrorAction Stop |
        Where-Object { $_.IPv4DefaultGateway } |
        ForEach-Object { $_.IPv4DefaultGateway | ForEach-Object { $_.NextHop } })

    $targets  = @($gateways | ForEach-Object { [pscustomobject]@{ Tipo = 'Puerta de enlace'; Destino = $_ } })
    $targets += @($ConnectivityTarget | ForEach-Object { [pscustomobject]@{ Tipo = 'Externo'; Destino = $_ } })

    foreach ($t in $targets) {
        $dns = 'N/A'
        if ($t.Destino -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
            try   { Resolve-DnsName -Name $t.Destino -ErrorAction Stop | Out-Null; $dns = 'OK' }
            catch { $dns = 'FALLA' }
        }

        [pscustomobject]@{
            Tipo    = $t.Tipo
            Destino = $t.Destino
            DNS     = $dns
            Ping    = if (Test-Connection -ComputerName $t.Destino -Count 2 -Quiet) { 'OK' } else { 'FALLA' }
        }
    }
}

# --- Bloque 7: Impresoras ---
Invoke-Check -Name 'Impresoras' -ScriptBlock {
    $default = Get-CimInstance -ClassName Win32_Printer -Filter 'Default=TRUE' -ErrorAction Stop |
        Select-Object -First 1 -ExpandProperty Name

    Get-Printer -ErrorAction Stop | ForEach-Object {
        [pscustomobject]@{
            Nombre         = $_.Name
            Predeterminada = if ($_.Name -eq $default) { 'Sí' } else { '' }
            Estado         = $_.PrinterStatus
            Puerto         = $_.PortName
            Driver         = $_.DriverName
            Compartida     = $_.Shared
        }
    }
}

# --- Bloque 8a: Actualizaciones pendientes ---
Invoke-Check -Name 'Actualizaciones' -ScriptBlock {
    $session  = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $result   = $searcher.Search("IsInstalled=0 and IsHidden=0")

    if ($result.Updates.Count -eq 0) {
        [pscustomobject]@{ Titulo = 'No hay actualizaciones pendientes'; KB = ''; Obligatoria = '' }
    }
    else {
        foreach ($u in $result.Updates) {
            [pscustomobject]@{
                Titulo      = $u.Title
                KB          = ($u.KBArticleIDs | ForEach-Object { "KB$_" }) -join ', '
                Obligatoria = $u.IsMandatory
            }
        }
    }
}

# --- Bloque 8b: Reinicio pendiente ---
Invoke-Check -Name 'ReinicioPendiente' -ScriptBlock {
    $wu  = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    $cbs = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'

    [pscustomobject]@{
        PorWindowsUpdate = $wu
        PorComponentes   = $cbs
        Resumen          = if ($wu -or $cbs) { 'SÍ - reiniciar el equipo' } else { 'No' }
    }
}

# --- Bloque 9: Errores del visor de eventos ---
Invoke-Check -Name 'Eventos' -ScriptBlock {
    $since = (Get-Date).AddHours(-$EventHours)

    foreach ($log in 'System', 'Application') {
        try {
            Get-WinEvent -FilterHashtable @{ LogName = $log; Level = 1, 2; StartTime = $since } `
                         -MaxEvents $MaxEvents -ErrorAction Stop |
                ForEach-Object {
                    [pscustomobject]@{
                        Registro = $log
                        Fecha    = $_.TimeCreated
                        Nivel    = $_.LevelDisplayName
                        Origen   = $_.ProviderName
                        Id       = $_.Id
                        Mensaje  = if ($_.Message) { ($_.Message -split "`r?`n")[0] } else { '(sin descripción)' }
                    }
                }
        }
        catch {
            # Si no hay eventos, Get-WinEvent da error: eso no es un fallo
            if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') {
                [pscustomobject]@{ Registro = $log; Fecha = ''; Nivel = ''; Origen = ''; Id = ''
                                   Mensaje = "Sin errores en las últimas $EventHours h" }
            }
            else { throw }
        }
    }
}

# =====================================================================
# TEMPORAL: ver resultados (lo cambiaremos en el bloque 10)
# Los bloques nuevos van SIEMPRE ENCIMA de esta línea
# =====================================================================
foreach ($key in $Report.Keys) {
    Write-Host "`n=== $key ===" -ForegroundColor Cyan
    $Report[$key] | Format-List
}