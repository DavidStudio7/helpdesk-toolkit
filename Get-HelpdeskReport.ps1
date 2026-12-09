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
    Versión  : 1.0.0
    Requiere : Windows 10/11, PowerShell 5.1 o superior.
    Permisos : No requiere administrador. Las comprobaciones que lo necesiten
               se marcan con -RequiresAdmin y se omiten con aviso.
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
        [pscustomobject]@{ KB = ''; Obligatoria = ''; Titulo = 'No hay actualizaciones pendientes' }
    }
    else {
        foreach ($u in $result.Updates) {
            # El título va al final para que, si es largo, se parta sin ocultar columnas
            [pscustomobject]@{
                KB          = ($u.KBArticleIDs | ForEach-Object { "KB$_" }) -join ', '
                Obligatoria = $u.IsMandatory
                Titulo      = $u.Title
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
# Bloque 10: Salida por consola
# =====================================================================
$generated = Get-Date

Write-Host ''
Write-Host '==============================================' -ForegroundColor Cyan
Write-Host ' INFORME HELPDESK' -ForegroundColor Cyan
Write-Host (' Equipo : {0}' -f $env:COMPUTERNAME)
Write-Host (' Fecha  : {0}' -f $generated.ToString('dd/MM/yyyy HH:mm:ss'))
Write-Host (' Admin  : {0}' -f $(if ($IsAdmin) { 'Sí' } else { 'No' }))
Write-Host '==============================================' -ForegroundColor Cyan

foreach ($key in $Report.Keys) {
    Write-Host "`n--- $key ---" -ForegroundColor Cyan
    $items = @($Report[$key] | Where-Object { $null -ne $_ })

    if     ($items.Count -eq 0) { Write-Host '  (sin datos)' }
    elseif ($items.Count -eq 1) { $items | Format-List | Out-Host }
    else                        { $items | Format-Table -AutoSize -Wrap | Out-Host }
}

if ($CheckErrors.Count -gt 0) {
    Write-Host "`n--- Comprobaciones con incidencias ---" -ForegroundColor Yellow
    $CheckErrors | Format-Table -AutoSize -Wrap | Out-Host
}
else {
    Write-Host "`nTodas las comprobaciones se completaron sin errores." -ForegroundColor Green
}

# =====================================================================
# Bloque 11: Exportación a HTML y CSV
# =====================================================================
if ($Export) {
    try {
        if (-not (Test-Path -Path $OutputPath)) {
            New-Item -Path $OutputPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }
        $baseName = 'HelpdeskReport_{0}_{1}' -f $env:COMPUTERNAME, $generated.ToString('yyyyMMdd_HHmmss')

        # Secciones a exportar: resultados + incidencias (si las hay)
        $sections = [ordered]@{}
        foreach ($key in $Report.Keys) { $sections[$key] = @($Report[$key] | Where-Object { $null -ne $_ }) }
        if ($CheckErrors.Count -gt 0) { $sections['Incidencias'] = @($CheckErrors) }

        if ($Export -contains 'Html') {
            $body = foreach ($key in $sections.Keys) {
                if ($sections[$key].Count -gt 0) {
                    $sections[$key] | ConvertTo-Html -Fragment -PreContent "<h2>$key</h2>" | Out-String
                }
                else { "<h2>$key</h2><p>(sin datos)</p>" }
            }

            # Montamos la página a mano para controlar el resultado (sin tablas vacías)
            $html = @"
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>Informe Helpdesk - $env:COMPUTERNAME</title>
<style>
body { font-family: "Segoe UI", Arial, sans-serif; margin: 20px; color: #222; }
h1, h2 { color: #1f4e79; }
h2 { border-bottom: 2px solid #1f4e79; padding-bottom: 4px; margin-top: 28px; }
table { border-collapse: collapse; margin-bottom: 10px; }
th, td { border: 1px solid #ccc; padding: 4px 8px; text-align: left; font-size: 13px; }
th { background: #1f4e79; color: #fff; }
tr:nth-child(even) { background: #f3f6fa; }
</style>
</head>
<body>
<h1>Informe Helpdesk - $env:COMPUTERNAME</h1>
<p>Generado: $($generated.ToString('dd/MM/yyyy HH:mm:ss')) | Administrador: $IsAdmin</p>
$($body -join "`n")
</body>
</html>
"@
            $htmlPath = Join-Path -Path $OutputPath -ChildPath "$baseName.html"
            $html | Out-File -FilePath $htmlPath -Encoding UTF8 -ErrorAction Stop
            Write-Host "`nInforme HTML: $htmlPath" -ForegroundColor Green
        }

        if ($Export -contains 'Csv') {
            $rows = foreach ($key in $sections.Keys) {
                $i = 0
                foreach ($item in $sections[$key]) {
                    $i++
                    foreach ($prop in $item.PSObject.Properties) {
                        # .ToString() usa el formato regional (30/11/2026, 471,4);
                        # "$valor" usaría el formato invariante en inglés
                        $value = if ($null -eq $prop.Value) { '' } else { $prop.Value.ToString() }
                        [pscustomobject]@{ Seccion = $key; Elemento = $i; Campo = $prop.Name; Valor = $value }
                    }
                }
            }
            $csvPath = Join-Path -Path $OutputPath -ChildPath "$baseName.csv"
            $rows | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8 -UseCulture -ErrorAction Stop
            Write-Host "Informe CSV : $csvPath" -ForegroundColor Green
        }
    }
    catch {
        Write-Warning "No se pudo exportar el informe: $($_.Exception.Message)"
    }
}