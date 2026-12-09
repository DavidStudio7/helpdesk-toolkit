![PowerShell](https://img.shields.io/badge/PowerShell-5.1+-5391FE?logo=powershell&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows&logoColor=white)

# helpdesk-toolkit

Script de PowerShell que recoge los datos de diagnóstico que un técnico de N1 reúne a mano cuando entra un ticket de un equipo Windows, y los exporta en HTML o CSV listos para adjuntar al ticket.

Una ejecución en lugar de diez minutos de clics entre Configuración, `ipconfig` y el Visor de eventos.

---

## Por qué existe

En soporte N1, la mayoría de tickets de Windows empiezan con la misma lista: espacio en disco, memoria, configuración de red, conectividad, impresora predeterminada, actualizaciones pendientes y errores recientes en el Visor de eventos. A mano es lento y es fácil saltarse un paso.

El uptime es el que más se pasa por alto. Con el inicio rápido activado, apagar no es reiniciar, así que "ya lo he reiniciado" muchas veces no es verdad. El informe lo muestra en la primera pantalla.

---

## Qué comprueba

| Sección | Datos | Origen |
| --- | --- | --- |
| Sistema | Nombre, usuario, dominio, modelo, versión de Windows, último arranque, uptime | `Win32_OperatingSystem`, `Win32_ComputerSystem`, registro |
| Disco | Espacio total, usado y libre por unidad fija, con aviso por umbral | `Win32_LogicalDisk` |
| Memoria | RAM total, en uso y disponible | `Win32_OperatingSystem` |
| Red | Adaptadores activos, IPv4, puerta de enlace, servidores DNS | `Get-NetIPConfiguration` |
| Conectividad | Puerta de enlace, una IP pública y un nombre DNS, por separado | `Test-Connection`, `Resolve-DnsName` |
| Impresoras | Impresoras instaladas, predeterminada, estado | `Get-Printer`, `Win32_Printer` |
| Actualizaciones | Actualizaciones de Windows pendientes | API COM del agente de Windows Update |
| ReinicioPendiente | Si Windows está esperando un reinicio | Registro |
| Eventos | Eventos críticos y de error de System y Application | `Get-WinEvent -FilterHashtable` |

Probar por separado la puerta de enlace, una IP pública y un nombre DNS indica en qué capa está el fallo. Si la IP responde y el nombre no, el problema es el DNS, no "internet".

---

## Requisitos previos

- Windows 10 u 11.
- Windows PowerShell 5.1, incluido en Windows.
- Sin módulos externos y sin permisos de administrador.
- Acceso a la red para las pruebas de conectividad y la búsqueda de actualizaciones.

---

## Instalación

```powershell
git clone https://github.com/DavidStudio7/helpdesk-toolkit.git
cd helpdesk-toolkit
```

Si lo has descargado como ZIP, desbloquea antes el script:

```powershell
Unblock-File .\Get-HelpdeskReport.ps1
```

---

## Configuración

No hay archivo de configuración. Todo se indica con parámetros, y los valores incorrectos se rechazan antes de ejecutar nada.

| Parámetro | Descripción | Por defecto |
| --- | --- | --- |
| `-Export` | `Html`, `Csv` o ambos | Solo consola |
| `-OutputPath` | Carpeta de los informes exportados | Escritorio del usuario (respeta la redirección de OneDrive) |
| `-DiskWarningPercent` | Porcentaje de espacio libre que activa el aviso (1 a 99) | `15` |
| `-ConnectivityTarget` | Destinos de la prueba de conectividad | `1.1.1.1`, `www.microsoft.com` |
| `-EventHours` | Horas hacia atrás en el Visor de eventos (1 a 168) | `24` |
| `-MaxEvents` | Máximo de eventos por registro (1 a 100) | `20` |

La ayuda completa está integrada:

```powershell
Get-Help .\Get-HelpdeskReport.ps1 -Full
```

---

## Uso

```powershell
# Solo consola
.\Get-HelpdeskReport.ps1

# Consola, más HTML y CSV en el Escritorio
.\Get-HelpdeskReport.ps1 -Export Html,Csv

# Guardar en otra carpeta y revisar tres días del Visor de eventos
.\Get-HelpdeskReport.ps1 -Export Html -OutputPath C:\Temp -EventHours 72
```

Si la directiva de ejecución bloquea el script, permítelo solo para esa ejecución en lugar de cambiar la directiva del equipo:

```powershell
powershell -ExecutionPolicy Bypass -File .\Get-HelpdeskReport.ps1
```

---

## Ejemplo de salida

Resumido y con datos inventados.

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

Este informe ya apunta a tres causas probables: disco C: casi lleno, la resolución DNS falla aunque la IP pública responde, y doce días de uptime con un reinicio pendiente.

El CSV se aplana en `Seccion;Elemento;Campo;Valor` porque cada sección tiene columnas distintas. Usa el separador y el formato numérico regionales, así que Excel en español lo abre en columnas y con `471,4` en lugar de `471.4`.

---

## Cómo se gestionan los fallos

Cada comprobación pasa por una sola función, `Invoke-Check`, dentro de un `try/catch`. Los cmdlets se llaman con `-ErrorAction Stop`, porque sin eso `try/catch` no captura los errores no terminantes. Una comprobación fallida queda anotada en "Comprobaciones con incidencias" y el script pasa a la siguiente.

---

## Limitaciones

- Solo funciona en el equipo local. Todavía no hay ejecución remota.
- La prueba de conectividad usa ICMP. En redes que bloquean el ping marca `FALLA` aunque HTTPS funcione.
- La sección de red solo muestra IPv4.
- La búsqueda de actualizaciones puede tardar de 30 segundos a dos minutos. En equipos gestionados por WSUS, el resultado refleja el servidor WSUS, no Microsoft Update.
- De cada evento solo se guarda la primera línea del mensaje.
- El mecanismo `-RequiresAdmin` existe, pero ninguna comprobación actual necesita elevación. Por ejemplo, no se lee el registro Security.
- Probado en un solo equipo: Windows 11 Pro 25H2 con Windows PowerShell 5.1. Aún no se ha probado en PowerShell 7 ni en Windows 10.

---

## Dependencias y entornos compatibles

| Componente | Función |
| --- | --- |
| Windows PowerShell 5.1 | Entorno de ejecución |
| CIM (`root\cimv2`) | Datos de sistema, disco, memoria e impresora predeterminada |
| Módulo `NetTCPIP` | Configuración de red |
| Módulo `DnsClient` | Prueba de resolución de nombres |
| Módulo `PrintManagement` | Lista y estado de impresoras |
| Agente de Windows Update | Búsqueda de actualizaciones pendientes |

Todos vienen incluidos en Windows 10 y 11.

---

## Licencia

[MIT](LICENSE)

---

## Autor

David

[GitHub](https://github.com/DavidStudio7)