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