<#
.SYNOPSIS
    Prepara Windows 11 aplicando ajustes de configuración con un solo comando.

.DESCRIPTION
    Cada ajuste vive en su propia función dentro de la región "Tareas".
    Para añadir una tarea nueva basta con crear su función y llamarla en la
    región "Ejecución".

    Todos los cambios quedan registrados en Preparar-Windows11.log, junto a
    este script.

.PARAMETER DryRun
    Modo simulación: muestra lo que haría el script sin aplicar ningún cambio.
    No necesita permisos de administrador.

.PARAMETER ForceOffice
    Fuerza la descarga e instalación de Microsoft 365 aunque ya esté instalado.

.PARAMETER ForceChrome
    Fuerza la descarga e instalación de Google Chrome aunque ya esté instalado.

.PARAMETER RemoveWebView2
    Elimina también Microsoft Edge WebView2 Runtime. Por defecto se conserva
    porque Windows Search, Widgets, SupportAssist y otras aplicaciones lo usan.

.EXAMPLE
    .\Preparar-Windows11.ps1

.EXAMPLE
    .\Preparar-Windows11.ps1 -DryRun

.EXAMPLE
    .\Preparar-Windows11.ps1 -RemoveWebView2 -ForceChrome
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$ForceOffice,
    [switch]$ForceChrome,
    [switch]$RemoveWebView2
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

#region Infraestructura

function Test-EsAdministrador {
    $identidad = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identidad)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$script:EsDryRun = [bool]$DryRun
$script:ForzarOffice = [bool]$ForceOffice
$script:ForzarChrome = [bool]$ForceChrome
$script:QuitarWebView2 = [bool]$RemoveWebView2

$script:UrlRemotaScript = 'https://raw.githubusercontent.com/cpm2608/Preparar-Windows11/main/Preparar-Windows11.ps1'

# Si no hay permisos de administrador (y no es una simulación), relanzar elevado (UAC)
# conservando Windows Terminal (wt.exe) y la edición de PowerShell cuando estén disponibles.
if (-not $DryRun -and -not (Test-EsAdministrador)) {
    Write-Host 'Se necesitan permisos de administrador. Abriendo una ventana elevada...' -ForegroundColor Yellow
    $shellExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    if ($PSCommandPath) {
        $argumentos = @(
            '-NoProfile'
            '-ExecutionPolicy', 'Bypass'
            '-NoExit'
            '-File', "`"$PSCommandPath`""
        )
        if ($ForceOffice) { $argumentos += '-ForceOffice' }
        if ($ForceChrome) { $argumentos += '-ForceChrome' }
        if ($RemoveWebView2) { $argumentos += '-RemoveWebView2' }
    } else {
        $scriptTemporal = Join-Path -Path $env:TEMP -ChildPath 'Preparar-Windows11.ps1'
        try {
            $contenido = (Invoke-RestMethod -Uri $script:UrlRemotaScript -UseBasicParsing -ErrorAction Stop).TrimStart([char]0xFEFF)
            [System.IO.File]::WriteAllText($scriptTemporal, $contenido, (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            Write-Host "No se pudo descargar el script temporalmente: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host 'Ejecuta el script desde una consola de PowerShell abierta como administrador.' -ForegroundColor Yellow
            exit 1
        }
        $argumentos = @(
            '-NoProfile'
            '-ExecutionPolicy', 'RemoteSigned'
            '-NoExit'
            '-File', "`"$scriptTemporal`""
        )
        if ($ForceOffice) { $argumentos += '-ForceOffice' }
        if ($ForceChrome) { $argumentos += '-ForceChrome' }
        if ($RemoveWebView2) { $argumentos += '-RemoveWebView2' }
    }
    try {
        $wt = Get-Command 'wt.exe' -ErrorAction SilentlyContinue
        if ($wt) {
            Start-Process -FilePath $wt.Source -Verb RunAs -ArgumentList (@($shellExe) + $argumentos)
        } else {
            Start-Process -FilePath $shellExe -Verb RunAs -ArgumentList $argumentos
        }
    } catch {
        Write-Host "No se pudo abrir la ventana elevada: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'Ejecuta el script desde una consola de PowerShell abierta como administrador.' -ForegroundColor Yellow
    }
    exit
}

$script:DirectorioLog = if ($PSScriptRoot) { $PSScriptRoot } else { $env:TEMP }
$script:LogFile = Join-Path -Path $script:DirectorioLog -ChildPath 'Preparar-Windows11.log'

function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Mensaje,
        [ValidateSet('INFO', 'OK', 'AVISO', 'ERROR', 'ACCION')][string]$Nivel = 'INFO'
    )
    $marca = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $linea = "[$marca] [$Nivel] $Mensaje"

    $color = switch ($Nivel) {
        'OK'     { 'Green' }
        'AVISO'  { 'Yellow' }
        'ERROR'  { 'Red' }
        'ACCION' { 'Cyan' }
        default  { 'Gray' }
    }
    Write-Host $linea -ForegroundColor $color

    try {
        Add-Content -Path $script:LogFile -Value $linea -Encoding UTF8
    } catch {
        Write-Host "No se pudo escribir en el log ($script:LogFile): $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

function Get-ValorRegistro {
    param(
        [Parameter(Mandatory)][string]$Ruta,
        [Parameter(Mandatory)][string]$Nombre
    )
    if (-not (Test-Path -LiteralPath $Ruta)) { return $null }
    $clave = Get-Item -LiteralPath $Ruta
    if ($clave.GetValueNames() -contains $Nombre) {
        return $clave.GetValue($Nombre, $null, 'DoNotExpandEnvironmentNames')
    }
    return $null
}

function Set-DwordRegistro {
    param(
        [Parameter(Mandatory)][string]$Ruta,
        [Parameter(Mandatory)][string]$Nombre,
        [Parameter(Mandatory)][int]$Valor,
        [Parameter(Mandatory)][string]$Descripcion
    )
    $actual = Get-ValorRegistro -Ruta $Ruta -Nombre $Nombre
    if ($null -ne $actual) {
        $coincide = $false
        try { $coincide = ([int]$actual -eq $Valor) } catch { $coincide = $false }
        if ($coincide) {
            Write-Log "  $Descripcion ya estaba aplicado ($Nombre = $Valor)." 'OK'
            return
        }
    }
    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se pondría $Nombre = $Valor en $Ruta ($Descripcion)." 'ACCION'
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $Ruta)) { New-Item -Path $Ruta -Force | Out-Null }
        New-ItemProperty -Path $Ruta -Name $Nombre -Value $Valor -PropertyType DWord -Force | Out-Null
        Write-Log "  $Descripcion ($Nombre = $Valor)." 'OK'
    } catch {
        Write-Log "  No se pudo escribir $Nombre en $Ruta`: $($_.Exception.Message)" 'AVISO'
    }
}

function Set-StringRegistro {
    param(
        [Parameter(Mandatory)][string]$Ruta,
        [Parameter(Mandatory)][string]$Nombre,
        [Parameter(Mandatory)][string]$Valor,
        [Parameter(Mandatory)][string]$Descripcion
    )
    $actual = Get-ValorRegistro -Ruta $Ruta -Nombre $Nombre
    if ($null -ne $actual -and ([string]$actual -eq $Valor)) {
        Write-Log "  $Descripcion ya estaba aplicado ($Nombre = '$Valor')." 'OK'
        return
    }
    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se pondría $Nombre = '$Valor' en $Ruta ($Descripcion)." 'ACCION'
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $Ruta)) { New-Item -Path $Ruta -Force | Out-Null }
        New-ItemProperty -Path $Ruta -Name $Nombre -Value $Valor -PropertyType String -Force | Out-Null
        Write-Log "  $Descripcion ($Nombre = '$Valor')." 'OK'
    } catch {
        Write-Log "  No se pudo escribir $Nombre en $Ruta`: $($_.Exception.Message)" 'AVISO'
    }
}

# Generador MT19937 y claves usados por el formato de start2.bin (anclajes
# del menú Inicio de Windows 11). El formato del archivo fue documentado por
# el proyecto Start2Tool (MIT, Copyright (c) 2026 Robbie).
class PrepaMt19937 {
    [uint32[]]$Estado
    [int]$Indice = 624

    PrepaMt19937([uint32]$Semilla) {
        $this.Estado = New-Object 'uint32[]' 624
        $this.Estado[0] = $Semilla
        for ($i = 1; $i -lt 624; $i++) {
            [long]$prev = $this.Estado[$i - 1]
            [long]$x = $prev -bxor ($prev -shr 30)
            $x = ($x * 0x6C078965L + $i) -band 0xFFFFFFFFL
            $this.Estado[$i] = [uint32]$x
        }
        $this.Indice = 624
    }

    [void] Refrescar() {
        for ($i = 0; $i -lt 624; $i++) {
            [long]$y = ([long]$this.Estado[$i] -band 0x80000000L) -bor ([long]$this.Estado[($i + 1) % 624] -band 0x7FFFFFFFL)
            [long]$val = [long]$this.Estado[($i + 397) % 624] -bxor ($y -shr 1)
            if ($y -band 1L) { $val = $val -bxor 0x9908B0DFL }
            $this.Estado[$i] = [uint32]($val -band 0xFFFFFFFFL)
        }
        $this.Indice = 0
    }

    [uint32] Siguiente() {
        if ($this.Indice -ge 624) { $this.Refrescar() }
        [long]$y = [long]$this.Estado[$this.Indice]
        $this.Indice++
        $y = ($y -bxor ($y -shr 11)) -band 0xFFFFFFFFL
        $y = ($y -bxor (($y -shl 7) -band 0x9D2C5680L)) -band 0xFFFFFFFFL
        $y = ($y -bxor (($y -shl 15) -band 0xEFC60000L)) -band 0xFFFFFFFFL
        $y = ($y -bxor ($y -shr 18)) -band 0xFFFFFFFFL
        return [uint32]$y
    }

    [void] Descartar([int]$n) {
        for ($i = 0; $i -lt $n; $i++) { [void]$this.Siguiente() }
    }
}

$script:Start2Magic = [byte[]](0xE2, 0x7A, 0xE1, 0x4B, 0x01, 0xFC, 0x4D, 0x1B, 0x9C, 0x00, 0x81, 0x0B, 0xDE, 0x6E, 0x51, 0x85)
$script:Start2Encabezado = [byte[]](0x4E, 0x5A, 0x5F, 0x47, 0x00, 0x5B, 0xB1, 0x49, 0x8A, 0x5C, 0x92, 0xAF, 0x90, 0x84, 0xF9, 0x5E)
$script:Start2RellenoTotal = 0x200

function Get-MtUniforme {
    param(
        [Parameter(Mandatory)][PrepaMt19937]$Mt,
        [Parameter(Mandatory)][uint32]$Rango
    )
    if ($Rango -eq 0) { return [uint32]0 }
    if ($Rango -eq 0xFFFFFFFFL) { return $Mt.Siguiente() }
    [long]$limite = [long]$Rango + 1L
    while ($true) {
        [long]$v = [long]$Mt.Siguiente()
        [long]$resto = $v % $limite
        $condA = ([math]::Floor([long]0xFFFFFFFFL / $limite)) -le ([math]::Floor($v / $limite))
        $condB = ([long]0xFFFFFFFFL % $limite) -ne $Rango
        if (-not ($condA -and $condB)) { return [uint32]$resto }
    }
    return [uint32]0
}

function Get-ClaveAlfanumericaStart2 {
    param(
        [Parameter(Mandatory)][uint32]$Semilla,
        [Parameter(Mandatory)][int]$Longitud
    )
    $mt = [PrepaMt19937]::new($Semilla)
    [long]$v = 0
    while ($true) {
        $v = [long]$mt.Siguiente()
        if ([long]([math]::Floor($v / 0x3E9L)) -le 0x417873L) { break }
    }
    $mt.Descartar([int]($v % 0x3E9L))
    $salida = New-Object 'byte[]' $Longitud
    for ($i = 0; $i -lt $Longitud; $i++) {
        [long]$w = 0
        while ($true) {
            $w = [long]$mt.Siguiente()
            if ([long]([math]::Floor($w / 0x60L)) -le 0x2AAAAA9L) { break }
        }
        $salida[$i] = [byte](($w % 0x60L) + 0x20L)
    }
    return ,$salida
}

function Get-ClaveSimetricaStart2 {
    param([Parameter(Mandatory)][uint32]$SemillaSimetrica)
    $mt = [PrepaMt19937]::new($SemillaSimetrica)
    [uint32]$semillaClave = $mt.Siguiente()
    [uint32]$desplazamiento = Get-MtUniforme -Mt $mt -Rango ([uint32](0x80 - 0x40))
    [uint32]$semillaIv = $mt.Siguiente()
    [int]$longitudClave = [int]$desplazamiento + 0x40
    [byte[]]$bytesClave = Get-ClaveAlfanumericaStart2 -Semilla $semillaClave -Longitud $longitudClave
    [byte[]]$bytesIv = Get-ClaveAlfanumericaStart2 -Semilla $semillaIv -Longitud 0x10
    [byte[]]$clave = New-Object 'byte[]' 32
    [Array]::Copy($bytesClave, 0, $clave, 0, 32)
    return [pscustomobject]@{ Clave = $clave; Iv = $bytesIv }
}

function Invoke-AesCbcStart2 {
    param(
        [Parameter(Mandatory)][byte[]]$Datos,
        [Parameter(Mandatory)][byte[]]$Clave,
        [Parameter(Mandatory)][byte[]]$VectorInicial,
        [Parameter(Mandatory)][ValidateSet('Cifrar', 'Descifrar')][string]$Modo
    )
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.Key = $Clave
        $aes.IV = $VectorInicial
        if ($Modo -eq 'Cifrar') { $transformador = $aes.CreateEncryptor() } else { $transformador = $aes.CreateDecryptor() }
        try {
            return ,$transformador.TransformFinalBlock($Datos, 0, $Datos.Length)
        } finally {
            $transformador.Dispose()
        }
    } finally {
        $aes.Dispose()
    }
}

function Get-MarcoStart2 {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    if ($Bytes.Length -lt 0x2C) { throw 'El archivo start2.bin es demasiado pequeño.' }
    for ($i = 0; $i -lt 16; $i++) {
        if ($Bytes[$i] -ne $script:Start2Magic[$i]) { throw 'La cabecera de start2.bin no es válida.' }
    }
    for ($i = 0; $i -lt 16; $i++) {
        if ($Bytes[0x10 + $i] -ne $script:Start2Encabezado[$i]) { throw 'El encabezado de start2.bin no es válido.' }
    }
    $ftLow = [BitConverter]::ToUInt32($Bytes, 0x20)
    $ftHigh = [BitConverter]::ToUInt32($Bytes, 0x24)
    $totLen = [BitConverter]::ToUInt32($Bytes, 0x28)
    $cipherLen = [int]($totLen - $script:Start2RellenoTotal)
    if ($cipherLen -le 0 -or ($cipherLen % 16) -ne 0) { throw 'La longitud cifrada de start2.bin no es válida.' }
    [uint32]$semillaPad = [uint32]((0x00AF4D97L -bxor [long]$ftLow) -band 0xFFFFFFFFL)
    $mtPad = [PrepaMt19937]::new($semillaPad)
    $prePad = [int]($mtPad.Siguiente() -band 0x1FF)
    $postPad = $script:Start2RellenoTotal - $prePad
    $cipherOff = 0x2C + $prePad
    if ($Bytes.Length -lt ($cipherOff + $cipherLen + $postPad)) { throw 'El archivo start2.bin está truncado.' }
    $cifrado = New-Object 'byte[]' $cipherLen
    [Array]::Copy($Bytes, $cipherOff, $cifrado, 0, $cipherLen)
    return [pscustomobject]@{
        FtLow     = $ftLow
        FtHigh    = $ftHigh
        TotLen    = $totLen
        PrePad    = $prePad
        PostPad   = $postPad
        CipherOff = $cipherOff
        CipherLen = $cipherLen
        Cipher    = $cifrado
    }
}

function ConvertFrom-Start2Bytes {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $marco = Get-MarcoStart2 -Bytes $Bytes
    [uint32]$semilla = [uint32]((([long]$marco.FtHigh) -bxor ([long]$marco.FtLow) -bxor 0x3B21D91EL) -band 0xFFFFFFFFL)
    $claves = Get-ClaveSimetricaStart2 -SemillaSimetrica $semilla
    $plano = Invoke-AesCbcStart2 -Datos $marco.Cipher -Clave $claves.Clave -VectorInicial $claves.Iv -Modo 'Descifrar'
    return ,$plano
}

function ConvertTo-Start2Bytes {
    param(
        [Parameter(Mandatory)][byte[]]$Plain,
        [Parameter(Mandatory)][byte[]]$OriginalBytes
    )
    $marco = Get-MarcoStart2 -Bytes $OriginalBytes
    [uint32]$semilla = [uint32]((([long]$marco.FtHigh) -bxor ([long]$marco.FtLow) -bxor 0x3B21D91EL) -band 0xFFFFFFFFL)
    $claves = Get-ClaveSimetricaStart2 -SemillaSimetrica $semilla
    $cifrado = Invoke-AesCbcStart2 -Datos $Plain -Clave $claves.Clave -VectorInicial $claves.Iv -Modo 'Cifrar'
    $totalLen = $script:Start2RellenoTotal + $cifrado.Length
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    try {
        $bw.Write($script:Start2Magic)
        $bw.Write($script:Start2Encabezado)
        $bw.Write([uint32]$marco.FtLow)
        $bw.Write([uint32]$marco.FtHigh)
        $bw.Write([uint32]$totalLen)
        $preDisp = [Math]::Min($marco.PrePad, $OriginalBytes.Length - 0x2C)
        if ($preDisp -lt 0) { $preDisp = 0 }
        $bw.Write($OriginalBytes, 0x2C, $preDisp)
        if ($marco.PrePad -gt $preDisp) { $bw.Write((New-Object 'byte[]' ($marco.PrePad - $preDisp))) }
        $bw.Write($cifrado)
        $postDisp = [Math]::Min($marco.PostPad, $OriginalBytes.Length - ($marco.CipherOff + $marco.CipherLen))
        if ($postDisp -lt 0) { $postDisp = 0 }
        $bw.Write($OriginalBytes, $marco.CipherOff + $marco.CipherLen, $postDisp)
        if ($marco.PostPad -gt $postDisp) { $bw.Write((New-Object 'byte[]' ($marco.PostPad - $postDisp))) }
        $bw.Flush()
        return ,$ms.ToArray()
    } finally {
        $bw.Dispose()
        $ms.Dispose()
    }
}

#endregion Infraestructura

#region Tareas

function Disable-SmartAppControl {
    <#
        Desactiva el Control Inteligente de Aplicaciones (Smart App Control)
        poniendo VerifiedAndReputablePolicyState a 0 en el registro.

        Valores de VerifiedAndReputablePolicyState:
            0 = Desactivado
            1 = Activado (bloqueo)
            2 = Evaluación

        OJO: una vez desactivado no se puede volver a activar sin reinstalar Windows.
    #>
    $rutaClave   = 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy'
    $nombreValor = 'VerifiedAndReputablePolicyState'
    $descripcion = 'Desactivar el Control Inteligente de Aplicaciones (Smart App Control)'

    Write-Log "Tarea: $descripcion."

    if (-not (Test-Path -Path $rutaClave)) {
        Write-Log 'No existe la clave de directiva del Control Inteligente de Aplicaciones en este equipo; no hay nada que desactivar.' 'AVISO'
        return
    }

    # Leer el estado actual (de forma segura también con StrictMode).
    $propiedades = Get-ItemProperty -Path $rutaClave
    $estadoActual = $null
    if ($propiedades.PSObject.Properties.Name -contains $nombreValor) {
        $estadoActual = $propiedades.$nombreValor
    }

    if ($null -eq $estadoActual) {
        Write-Log "El valor $nombreValor no existe todavía; se creará con valor 0 (Desactivado)." 'AVISO'
    } elseif ($estadoActual -eq 0) {
        Write-Log 'El Control Inteligente de Aplicaciones ya está desactivado. Nada que hacer.' 'OK'
        return
    } else {
        $nombreEstado = switch ($estadoActual) {
            1       { 'Activado' }
            2       { 'Evaluación' }
            default { "desconocido ($estadoActual)" }
        }
        Write-Log "Estado actual: $nombreEstado ($estadoActual)." 'INFO'
        Write-Log 'IMPORTANTE: una vez desactivado, no se puede volver a activar sin reinstalar Windows.' 'AVISO'
    }

    if ($script:EsDryRun) {
        Write-Log "[DryRun] Se establecería $nombreValor = 0 (Desactivado) en $rutaClave." 'ACCION'
        return
    }

    try {
        # New-ItemProperty con -Force crea el valor si no existe o lo sobrescribe si ya existe.
        New-ItemProperty -Path $rutaClave -Name $nombreValor -Value 0 -PropertyType DWord -Force | Out-Null
        Write-Log 'Control Inteligente de Aplicaciones desactivado (VerifiedAndReputablePolicyState = 0).' 'OK'
        Write-Log 'Es necesario reiniciar Windows para que el cambio surta efecto.' 'AVISO'
    } catch {
        Write-Log "No se pudo desactivar el Control Inteligente de Aplicaciones: $($_.Exception.Message)" 'ERROR'
    }
}

function Enable-WindowsUpdateOptions {
    <#
        Activa las opciones de actualización de Windows 11:
          - Recibir actualizaciones de otros productos de Microsoft
          - Ponme al día
          - Descargar actualizaciones en conexiones de uso medido
          - Notificarme cuando sea necesario reiniciar para finalizar la actualización
          - Obtén las últimas actualizaciones en cuanto estén disponibles
    #>
    $rutaClave = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    $opciones = [ordered]@{
        AllowMUUpdateService                             = 'Recibir actualizaciones de otros productos de Microsoft'
        IsExpedited                                      = 'Ponme al día'
        AllowAutoWindowsUpdateDownloadOverMeteredNetwork = 'Descargar actualizaciones en conexiones de uso medido'
        RestartNotificationsAllowed2                     = 'Notificarme cuando sea necesario reiniciar para finalizar la actualización'
        IsContinuousInnovationOptedIn                    = 'Obtén las últimas actualizaciones en cuanto estén disponibles'
    }

    Write-Log 'Tarea: habilitar las opciones de actualización de Windows.'

    foreach ($nombre in $opciones.Keys) {
        $descripcion = $opciones[$nombre]
        $valorActual = $null

        if (Test-Path -Path $rutaClave) {
            $clave = Get-Item -Path $rutaClave
            if ($clave.GetValueNames() -contains $nombre) {
                $valorActual = $clave.GetValue($nombre, $null, 'DoNotExpandEnvironmentNames')
            }
        }

        if ($valorActual -eq 1) {
            Write-Log "  Ya activado: $descripcion ($nombre = 1)." 'OK'
            continue
        }

        if ($script:EsDryRun) {
            Write-Log "  [DryRun] Se activaría: $descripcion ($nombre = 1)." 'ACCION'
            continue
        }

        try {
            if (-not (Test-Path -Path $rutaClave)) {
                New-Item -Path $rutaClave -Force | Out-Null
            }
            New-ItemProperty -Path $rutaClave -Name $nombre -Value 1 -PropertyType DWord -Force | Out-Null
            Write-Log "  Activado: $descripcion ($nombre = 1)." 'OK'
        } catch {
            Write-Log "  No se pudo activar '$descripcion' ($nombre): $($_.Exception.Message)" 'ERROR'
        }
    }
}

function Get-TituloActualizacion {
    param([Parameter(Mandatory)]$Actualizacion)
    $kb = @($Actualizacion.KBArticleIDs | ForEach-Object { "KB$_" }) -join ', '
    if ($kb) {
        return "$($Actualizacion.Title) ($kb)"
    }
    return [string]$Actualizacion.Title
}

function Get-TipoActualizacion {
    param([Parameter(Mandatory)]$Actualizacion)
    if ($Actualizacion.Type -eq 2) { return 'controlador, opcional' }
    if ($Actualizacion.BrowseOnly) { return 'opcional' }
    return 'software'
}

function Get-PendingWindowsUpdates {
    param([Parameter(Mandatory)]$Sesion)

    $criterio = 'IsInstalled=0 and IsHidden=0 and BrowseOnly=0'
    $lista = New-Object 'System.Collections.Generic.List[object]'
    $omitidasOpcionales = 0

    # 1) Catálogo normal de Windows Update (sin opcionales ni controladores opcionales).
    $buscador = $Sesion.CreateUpdateSearcher()
    $buscador.Online = $true
    $resultado = $buscador.Search($criterio)
    foreach ($u in $resultado.Updates) {
        if (-not $u.IsInstalled -and -not $u.IsHidden) {
            if ($u.BrowseOnly -or $u.Type -eq 2) {
                $omitidasOpcionales++
                continue
            }
            $lista.Add($u)
        }
    }

    # 2) Microsoft Update: actualizaciones de otros productos de Microsoft (sin opcionales).
    $idMU = '7971f918-a847-4430-9279-4a52d1efe18d'
    try {
        $gestorServicios = New-Object -ComObject Microsoft.Update.ServiceManager
        $registrado = $false
        foreach ($servicio in $gestorServicios.Services) {
            if ($servicio.ServiceID -eq $idMU) {
                $registrado = $true
                break
            }
        }

        if (-not $registrado) {
            if ($script:EsDryRun) {
                Write-Log '  [DryRun] Se registraría el servicio Microsoft Update para buscar actualizaciones de otros productos de Microsoft.' 'ACCION'
            } else {
                [void]$gestorServicios.AddService2($idMU, 7, '')
                $registrado = $true
                Write-Log '  Servicio Microsoft Update registrado para recibir actualizaciones de otros productos.' 'INFO'
            }
        }

        if ($registrado) {
            $buscadorMU = $Sesion.CreateUpdateSearcher()
            $buscadorMU.Online = $true
            $buscadorMU.ServerSelection = 3  # ssOthers
            $buscadorMU.ServiceID = $idMU
            $resultadoMU = $buscadorMU.Search($criterio)

            $vistos = @{}
            foreach ($u in $lista) { $vistos[$u.Identity.UpdateID] = $true }
            foreach ($u in $resultadoMU.Updates) {
                if (-not $u.IsInstalled -and -not $u.IsHidden -and -not $vistos.ContainsKey($u.Identity.UpdateID)) {
                    $vistos[$u.Identity.UpdateID] = $true
                    if ($u.BrowseOnly -or $u.Type -eq 2) {
                        $omitidasOpcionales++
                        continue
                    }
                    $lista.Add($u)
                }
            }
        }
    } catch {
        Write-Log "  No se pudieron consultar las actualizaciones de otros productos de Microsoft: $($_.Exception.Message)" 'AVISO'
    }

    if ($omitidasOpcionales -gt 0) {
        Write-Log "  Se omitieron $omitidasOpcionales actualización(es) opcional(es)." 'INFO'
    }

    return $lista.ToArray()
}

function Install-AllWindowsUpdates {
    <#
        Busca en Windows Update (y Microsoft Update si es posible) todas las
        actualizaciones pendientes excluyendo las opcionales (controladores
        opcionales, vistas previas, etc.), las descarga y las instala.

        No reinicia el equipo: si alguna lo requiere, lo indica al terminar.
    #>
    Write-Log 'Tarea: descargar e instalar actualizaciones disponibles (sin actualizaciones opcionales).'

    try {
        $sesion = New-Object -ComObject Microsoft.Update.Session
        $sesion.ClientApplicationID = 'Preparar-Windows11'
    } catch {
        Write-Log "No se pudo iniciar el cliente de Windows Update: $($_.Exception.Message)" 'ERROR'
        return
    }

    Write-Log 'Buscando actualizaciones (puede tardar un poco)...'
    try {
        $actualizaciones = @(Get-PendingWindowsUpdates -Sesion $sesion)
    } catch {
        Write-Log "Error al buscar actualizaciones: $($_.Exception.Message)" 'ERROR'
        return
    }

    if ($actualizaciones.Count -eq 0) {
        Write-Log 'No hay actualizaciones pendientes.' 'OK'
        return
    }

    Write-Log "Se han encontrado $($actualizaciones.Count) actualizaciones pendientes:"
    foreach ($u in $actualizaciones) {
        Write-Log ("  - {0} [{1}]" -f (Get-TituloActualizacion -Actualizacion $u), (Get-TipoActualizacion -Actualizacion $u))
    }

    if ($script:EsDryRun) {
        Write-Log "[DryRun] Se descargarían e instalarían estas $($actualizaciones.Count) actualizaciones. No se ha modificado nada." 'ACCION'
        return
    }

    $total = $actualizaciones.Count
    $instaladas = 0
    $conError = 0
    $reinicioPendiente = $false
    $indice = 0

    foreach ($u in $actualizaciones) {
        $indice++
        $titulo = Get-TituloActualizacion -Actualizacion $u

        if ($u.IsInstalled) {
            Write-Log "  [$indice/$total] Ya instalada: $titulo" 'OK'
            continue
        }

        # Aceptar el contrato de licencia si hiciera falta.
        if (-not $u.EulaAccepted) {
            try {
                $u.AcceptEula()
            } catch {
                Write-Log "  [$indice/$total] Aviso: no se pudo aceptar el contrato de licencia de $titulo." 'AVISO'
            }
        }

        # Descargar si aún no está descargada.
        if (-not $u.IsDownloaded) {
            Write-Log "  [$indice/$total] Descargando: $titulo"
            try {
                $lote = New-Object -ComObject Microsoft.Update.UpdateColl
                $lote.Add($u) | Out-Null
                $descargador = $sesion.CreateUpdateDownloader()
                $descargador.Updates = $lote
                $resDescarga = $descargador.Download()

                if (-not $u.IsDownloaded) {
                    $hresult = $resDescarga.GetUpdateResult(0).HResult
                    Write-Log ("    No se pudo descargar (resultado {0}, código 0x{1:X8})." -f $resDescarga.ResultCode, $hresult) 'ERROR'
                    $conError++
                    continue
                }
                Write-Log '    Descargada.' 'OK'
            } catch {
                Write-Log "    Error al descargar: $($_.Exception.Message)" 'ERROR'
                $conError++
                continue
            }
        }

        # Instalar.
        Write-Log "  [$indice/$total] Instalando: $titulo"
        try {
            $lote = New-Object -ComObject Microsoft.Update.UpdateColl
            $lote.Add($u) | Out-Null
            $instalador = $sesion.CreateUpdateInstaller()
            $instalador.Updates = $lote
            $resInstalacion = $instalador.Install()
            $resUpdate = $resInstalacion.GetUpdateResult(0)

            if ($resInstalacion.ResultCode -in @(2, 3) -and $resUpdate.ResultCode -in @(2, 3)) {
                Write-Log '    Instalada correctamente.' 'OK'
                $instaladas++
            } else {
                Write-Log ("    Falló la instalación (resultado {0}, código 0x{1:X8})." -f $resUpdate.ResultCode, $resUpdate.HResult) 'ERROR'
                $conError++
            }

            if ($resInstalacion.RebootRequired -or $resUpdate.RebootRequired) {
                $reinicioPendiente = $true
            }
        } catch {
            Write-Log "    Error al instalar: $($_.Exception.Message)" 'ERROR'
            $conError++
        }
    }

    Write-Log "Resumen de actualizaciones: $instaladas instaladas, $conError con error, de $total encontradas."
    if ($reinicioPendiente) {
        Write-Log 'Hay actualizaciones que necesitan reiniciar Windows. Reinicia el equipo y vuelve a ejecutar el script para instalar las que queden pendientes.' 'AVISO'
    }
}

function Disable-OneDriveBackup {
    <#
        Bloquea la copia de seguridad de carpetas (Known Folder Move) de OneDrive:
        Documentos, Imágenes, Escritorio, Música y Vídeos.

        Directiva oficial: HKLM\SOFTWARE\Policies\Microsoft\OneDrive
            KFMBlockOptIn = 1  -> impide mover las carpetas conocidas a OneDrive
        Además elimina directivas que pudieran forzar lo contrario.
    #>
    $rutaPoliticaHKLM = 'HKLM:\SOFTWARE\Policies\Microsoft\OneDrive'
    $rutaPoliticaHKCU = 'HKCU:\SOFTWARE\Policies\Microsoft\OneDrive'
    $valorBloqueo     = 'KFMBlockOptIn'
    $valoresConflicto = @(
        'KFMSilentOptIn', 'KFMSilentOptInWithNotification',
        'KFMSilentOptInDesktop', 'KFMSilentOptInDocuments', 'KFMSilentOptInPictures',
        'KFMOptInWithWizard', 'KFMBlockOptOut'
    )

    Write-Log 'Tarea: desactivar las copias de seguridad de carpetas de OneDrive.'

    # 1) Quitar directivas que fuerzan la copia de seguridad a OneDrive.
    foreach ($ruta in @($rutaPoliticaHKLM, $rutaPoliticaHKCU)) {
        if (-not (Test-Path -LiteralPath $ruta)) { continue }
        $clave = Get-Item -LiteralPath $ruta
        foreach ($nombre in $valoresConflicto) {
            if ($clave.GetValueNames() -contains $nombre) {
                if ($script:EsDryRun) {
                    Write-Log "  [DryRun] Se eliminaría la directiva $nombre de $ruta." 'ACCION'
                } else {
                    Remove-ItemProperty -Path $ruta -Name $nombre -Force -ErrorAction SilentlyContinue
                    Write-Log "  Eliminada la directiva que forzaba la copia de seguridad: $nombre ($ruta)." 'INFO'
                }
            }
        }
    }

    # 2) Bloquear la copia de seguridad de carpetas conocidas.
    $actual = Get-ValorRegistro -Ruta $rutaPoliticaHKLM -Nombre $valorBloqueo
    if ($actual -eq 1) {
        Write-Log "  Ya estaba bloqueada la copia de seguridad ($valorBloqueo = 1)." 'OK'
    } elseif ($script:EsDryRun) {
        Write-Log "  [DryRun] Se establecería $valorBloqueo = 1 en $rutaPoliticaHKLM (bloquea la copia de seguridad de Documentos, Imágenes, Escritorio, Música y Vídeos en OneDrive)." 'ACCION'
    } else {
        try {
            if (-not (Test-Path -LiteralPath $rutaPoliticaHKLM)) {
                New-Item -Path $rutaPoliticaHKLM -Force | Out-Null
            }
            New-ItemProperty -Path $rutaPoliticaHKLM -Name $valorBloqueo -Value 1 -PropertyType DWord -Force | Out-Null
            Write-Log "  Copia de seguridad de carpetas de OneDrive bloqueada ($valorBloqueo = 1)." 'OK'
        } catch {
            Write-Log "  No se pudo bloquear la copia de seguridad de OneDrive: $($_.Exception.Message)" 'ERROR'
        }
    }
}

function Get-OfficeClickToRunInfo {
    $rutas = @(
        'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Office\ClickToRun\Configuration'
    )
    foreach ($ruta in $rutas) {
        $ids = Get-ValorRegistro -Ruta $ruta -Nombre 'ProductReleaseIds'
        if ($ids) {
            return [pscustomobject]@{
                ProductReleaseIds = [string]$ids
                Platform          = [string](Get-ValorRegistro -Ruta $ruta -Nombre 'Platform')
                ClientCulture     = [string](Get-ValorRegistro -Ruta $ruta -Nombre 'ClientCulture')
                Version           = [string](Get-ValorRegistro -Ruta $ruta -Nombre 'VersionToReport')
            }
        }
    }
    return $null
}

function Get-UltimaVersionOffice {
    <#
        Consulta la última versión estable disponible de Microsoft 365 (canal
        Current / Actual) desde la API oficial de Microsoft Click-to-Run.
    #>
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $api = 'https://mrodevicemgr.officeapps.live.com/mrodevicemgrsvc/api/v2/C2RReleaseData?audienceFFN=492350f6-3a01-4f97-b9c0-c7c6ddf67d60'
        $respuesta = Invoke-RestMethod -Uri $api -TimeoutSec 15 -ErrorAction Stop
        if ($respuesta -and $respuesta.AvailableBuild) {
            return [string]$respuesta.AvailableBuild
        }
    } catch {
        Write-Log "  No se pudo consultar la última versión estable de Microsoft 365: $($_.Exception.Message)" 'AVISO'
    }
    return $null
}

function Install-OfficeFromWeb {
    <#
        Descarga el instalador de Microsoft 365 (última versión estable del
        canal Current) desde la URL oficial de Microsoft, compara la versión
        disponible contra la instalada (omite si son iguales, actualiza si hay
        una versión superior), instala en modo silencioso con un XML de
        configuración (O365ProPlusRetail, x64, es-mx) y borra el archivo de
        instalación (y el XML) tanto si termina bien como si falla.
    #>
    $url = 'https://c2rsetup.officeapps.live.com/c2r/download.aspx?ProductreleaseID=O365ProPlusRetail&platform=x64&language=es-mx&version=O16GA'
    $idProducto = 'O365ProPlusRetail'

    Write-Log 'Tarea: descargar e instalar/actualizar Microsoft 365 (O365ProPlusRetail, x64, es-mx, última versión estable).'

    $oficina = Get-OfficeClickToRunInfo
    $ultimaVersionTexto = Get-UltimaVersionOffice
    if ($ultimaVersionTexto) {
        Write-Log "  Última versión estable disponible de Microsoft 365 (canal Current): $ultimaVersionTexto." 'INFO'
    }

    $yaInstalado = $false
    if ($oficina) {
        $ids = @($oficina.ProductReleaseIds -split ',' | ForEach-Object { $_.Trim() })
        if (($ids -contains $idProducto) -and ($oficina.Platform -eq 'x64') -and ($oficina.ClientCulture -eq 'es-mx')) {
            $yaInstalado = $true
        }
    }

    $requiereActualizacion = $false
    if ($yaInstalado) {
        $versionInstalada = $null
        $versionDisponible = $null
        try { if ($oficina.Version) { $versionInstalada = [version]$oficina.Version } } catch { }
        try { if ($ultimaVersionTexto) { $versionDisponible = [version]$ultimaVersionTexto } } catch { }

        if ($versionInstalada -and $versionDisponible) {
            if ($versionDisponible -gt $versionInstalada) {
                $requiereActualizacion = $true
                Write-Log "  Microsoft 365 instalado ($versionInstalada) es anterior a la última versión estable ($versionDisponible). Se actualizará." 'AVISO'
            } elseif (-not $script:ForzarOffice) {
                Write-Log "  Microsoft 365 ya está en la última versión estable ($versionInstalada). Se omite la instalación." 'OK'
                return
            } else {
                Write-Log "  Microsoft 365 ya está en la última versión estable ($versionInstalada), pero -ForceOffice fuerza la reinstalación." 'AVISO'
            }
        } elseif (-not $script:ForzarOffice) {
            Write-Log "  Microsoft 365 ya está instalado ($idProducto, x64, es-mx, versión $($oficina.Version)); no se pudo comprobar si hay una versión superior. Se omite la instalación." 'OK'
            return
        } else {
            Write-Log '  Microsoft 365 ya está instalado, pero -ForceOffice fuerza la descarga e instalación.' 'AVISO'
        }
    } elseif ($oficina) {
        Write-Log "  Hay otra instalación de Office ($($oficina.ProductReleaseIds), $($oficina.Platform), $($oficina.ClientCulture)); se instalará $idProducto x64 es-mx." 'AVISO'
    }

    if ($script:EsDryRun) {
        if ($requiereActualizacion) {
            Write-Log "  [DryRun] Se actualizaría Microsoft 365 de $($oficina.Version) a $ultimaVersionTexto desde: $url" 'ACCION'
        } else {
            Write-Log "  [DryRun] Se descargaría el instalador de: $url" 'ACCION'
        }
        Write-Log '  [DryRun] Se ejecutaría en modo silencioso (/configure con XML: O365ProPlusRetail, 64 bits, es-mx, canal Current) y se borraría el archivo de instalación al terminar.' 'ACCION'
        return
    }

    $carpeta     = Join-Path -Path $env:TEMP -ChildPath 'Preparar-Windows11-Office'
    $instalador  = Join-Path -Path $carpeta -ChildPath 'OfficeSetup.exe'
    $configuracion = Join-Path -Path $carpeta -ChildPath 'OfficeConfig.xml'

    try {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
        }
        New-Item -Path $carpeta -ItemType Directory -Force | Out-Null

        Write-Log '  Descargando el instalador de Microsoft 365...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $progresoAnterior = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri $url -OutFile $instalador -UseBasicParsing -TimeoutSec 600
        } finally {
            $ProgressPreference = $progresoAnterior
        }

        if (-not (Test-Path -LiteralPath $instalador)) {
            throw 'No se descargó el archivo del instalador.'
        }
        $tamano = (Get-Item -LiteralPath $instalador).Length
        if ($tamano -lt 1MB) {
            throw "El archivo descargado es demasiado pequeño ($tamano bytes); no parece un instalador válido."
        }
        Write-Log ("  Instalador descargado: {0:N1} MB." -f ($tamano / 1MB)) 'OK'

        $xml = @'
<Configuration>
  <Add OfficeClientEdition="64" Channel="Current">
    <Product ID="O365ProPlusRetail">
      <Language ID="es-mx" />
    </Product>
  </Add>
  <Display Level="None" AcceptEULA="TRUE" />
  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />
</Configuration>
'@
        Set-Content -LiteralPath $configuracion -Value $xml -Encoding ASCII

        Write-Log '  Instalando Microsoft 365 en modo silencioso (puede tardar bastante; no cierres esta ventana)...'
        $proceso = Start-Process -FilePath $instalador -ArgumentList @('/configure', "`"$configuracion`"") -Wait -PassThru -ErrorAction Stop
        Write-Log "  El instalador terminó con código $($proceso.ExitCode)." 'INFO'
        Start-Sleep -Seconds 3

        $oficina = Get-OfficeClickToRunInfo
        if ($oficina -and (@($oficina.ProductReleaseIds -split ',' | ForEach-Object { $_.Trim() }) -contains $idProducto)) {
            Write-Log "  Microsoft 365 instalado correctamente: $($oficina.ProductReleaseIds), $($oficina.Platform), $($oficina.ClientCulture), versión $($oficina.Version)." 'OK'
        } else {
            Write-Log '  El instalador terminó pero no se ha detectado la instalación de O365ProPlusRetail. Revisa los registros de Office en %TEMP%.' 'ERROR'
        }
    } catch {
        Write-Log "  Error al descargar o instalar Microsoft 365: $($_.Exception.Message)" 'ERROR'
    } finally {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $carpeta) {
                Write-Log "  No se pudo eliminar la carpeta temporal del instalador: $carpeta" 'AVISO'
            } else {
                Write-Log '  Archivo de instalación eliminado.' 'OK'
            }
        }
    }
}

function Install-AutoGuardadoOffice {
    Write-Log 'Tarea: instalar complemento AutoGuardadoOffice (Word, Excel y PowerPoint) y excluirlo en Windows Defender.'

    $urlInstalador = 'https://raw.githubusercontent.com/cpm2608/AutoGuardadoOffice/main/instalar.ps1'
    $dirAuto = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'AutoGuardadoOffice'

    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se agregaría la exclusión en Windows Defender para: $dirAuto" 'ACCION'
        Write-Log "  [DryRun] Se descargaría y ejecutaría: $urlInstalador" 'ACCION'
        return
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $codigo = (Invoke-RestMethod -Uri $urlInstalador -TimeoutSec 30 -ErrorAction Stop).TrimStart([char]0xFEFF)
        $bloque = [scriptblock]::Create($codigo)
        & $bloque
        Write-Log '  AutoGuardadoOffice instalado correctamente para Word, Excel y PowerPoint.' 'OK'
    } catch {
        Write-Log "  Error al instalar AutoGuardadoOffice: $($_.Exception.Message)" 'ERROR'
    }
}

function Get-GoogleChromeInfo {
    $guidChrome = '{8A69D345-D564-463C-AFF1-A69D9E530F96}'
    $rutasExe = @()
    $rutasExe += Join-Path -Path $env:ProgramFiles -ChildPath 'Google\Chrome\Application\chrome.exe'
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($pf86) {
        $rutasExe += Join-Path -Path $pf86 -ChildPath 'Google\Chrome\Application\chrome.exe'
    }

    $ejecutable = $null
    foreach ($rutaExe in $rutasExe) {
        if (Test-Path -LiteralPath $rutaExe) {
            $ejecutable = $rutaExe
            break
        }
    }
    if (-not $ejecutable) { return $null }

    $version = $null
    foreach ($rutaCliente in @(
        "HKLM:\SOFTWARE\WOW6432Node\Google\Update\Clients\$guidChrome",
        "HKLM:\SOFTWARE\Google\Update\Clients\$guidChrome"
    )) {
        $pv = Get-ValorRegistro -Ruta $rutaCliente -Nombre 'pv'
        if ($pv) { $version = [string]$pv; break }
    }
    if (-not $version) {
        foreach ($rutaDesinstalar in @(
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Google Chrome',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Google Chrome'
        )) {
            $dv = Get-ValorRegistro -Ruta $rutaDesinstalar -Nombre 'DisplayVersion'
            if ($dv) { $version = [string]$dv; break }
        }
    }
    if (-not $version) { $version = 'desconocida' }

    return [pscustomobject]@{
        Version    = $version
        Ejecutable = $ejecutable
    }
}

function Get-UltimaVersionChrome {
    <#
        Consulta en línea cuál es la última versión estable de Google Chrome
        para Windows x64 (canal stable). Devuelve un [version] o $null si no
        se pudo consultar (sin conexión, API no disponible, etc.).
    #>
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    try {
        $respuesta = Invoke-RestMethod -Uri 'https://versionhistory.googleapis.com/v1/chrome/platforms/win64/channels/stable/versions?pageSize=1' -UseBasicParsing -TimeoutSec 30
        $texto = [string]$respuesta.versions[0].version
        if ($texto) { return [version]$texto }
    } catch { }
    return $null
}

function Install-ChromeFromWeb {
    <#
        Descarga e instala Google Chrome para todos los usuarios (nivel
        sistema) en modo silencioso y elimina el archivo instalador al
        terminar, tanto si la instalación va bien como si falla.

        Siempre instala la última versión disponible:
          - El enlace es el instalador oficial de Google (no fija una versión:
            en cada ejecución Google entrega la última versión estable).
          - Antes de descargar se consulta en línea la última versión estable
            para Windows x64 y se compara con la instalada. Si ya está en esa
            versión (o una superior) no se descarga nada; si está desactualizado
            se descarga y actualiza.
          - -ForceChrome obliga a descargar e instalar aunque ya esté al día.

        La URL y el instalador no dependen del nombre de usuario. La instalación
        a nivel sistema queda disponible para cualquier cuenta del equipo.
    #>
    $url = 'https://dl.google.com/tag/s/appguid%3D%7B8A69D345-D564-463C-AFF1-A69D9E530F96%7D%26iid%3D%7B544E10A0-DF38-4122-1610-112B70F1AD88%7D%26lang%3Des%26browser%3D5%26usagestats%3D1%26appname%3DGoogle%2520Chrome%26needsadmin%3Dprefers%26ap%3D-arch_x64-statsdef_1%26installdataindex%3Dempty/update2/installers/ChromeSetup.exe'

    Write-Log 'Tarea: descargar e instalar la última versión de Google Chrome para todos los usuarios.'

    $chrome = Get-GoogleChromeInfo
    $ultima = Get-UltimaVersionChrome
    $instalada = $null
    if ($chrome) {
        try { $instalada = [version]$chrome.Version } catch { $instalada = $null }
    }
    $sufijoUltima = ''
    if ($ultima) { $sufijoUltima = " ($ultima)" }

    if ($chrome -and $instalada -and $ultima -and $instalada -ge $ultima -and -not $script:ForzarChrome) {
        Write-Log "  Google Chrome ya está instalado para todos los usuarios en la última versión disponible$sufijoUltima ($($chrome.Version), $($chrome.Ejecutable)). No se descarga ni se reinstala." 'OK'
        return
    }
    if ($chrome -and -not $ultima -and $instalada -and -not $script:ForzarChrome) {
        Write-Log '  No se pudo consultar en línea la última versión estable de Chrome; se descargará el instalador oficial para asegurar la última versión disponible.' 'AVISO'
    }
    if ($chrome -and $script:ForzarChrome) {
        Write-Log "  Google Chrome ya está instalado (versión $($chrome.Version)), pero -ForceChrome fuerza la descarga e instalación de la última versión disponible$sufijoUltima." 'AVISO'
    } elseif ($chrome -and $ultima -and $instalada) {
        Write-Log "  Google Chrome instalado: versión $($chrome.Version). Última versión estable disponible: $ultima. Se descargará y actualizará." 'INFO'
    } elseif ($chrome -and $ultima) {
        Write-Log "  Google Chrome está instalado pero su versión no se pudo interpretar ('$($chrome.Version)'). Última versión disponible: $ultima. Se descargará y actualizará." 'AVISO'
    } elseif (-not $chrome -and $ultima) {
        Write-Log "  Google Chrome no está instalado. Última versión estable disponible: $ultima." 'INFO'
    } elseif (-not $chrome) {
        Write-Log '  Google Chrome no está instalado. No se pudo consultar en línea la última versión, pero el instalador oficial instalará la última estable disponible.' 'INFO'
    }

    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se descargaría el instalador oficial (siempre la última versión estable) de: $url" 'ACCION'
        Write-Log '  [DryRun] Se ejecutaría en silencio y para todos los usuarios (ChromeSetup.exe /silent /install --system-level) y se borraría el archivo instalador al terminar.' 'ACCION'
        return
    }

    $carpeta    = Join-Path -Path $env:TEMP -ChildPath 'Preparar-Windows11-Chrome'
    $instalador = Join-Path -Path $carpeta -ChildPath 'ChromeSetup.exe'

    try {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
        }
        New-Item -Path $carpeta -ItemType Directory -Force | Out-Null

        Write-Log '  Descargando el instalador de Google Chrome...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $progresoAnterior = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri $url -OutFile $instalador -UseBasicParsing -TimeoutSec 600
        } finally {
            $ProgressPreference = $progresoAnterior
        }

        if (-not (Test-Path -LiteralPath $instalador)) {
            throw 'No se descargó el archivo del instalador.'
        }
        $tamano = (Get-Item -LiteralPath $instalador).Length
        if ($tamano -lt 5MB) {
            throw "El archivo descargado es demasiado pequeño ($tamano bytes); no parece un instalador válido."
        }
        Write-Log ("  Instalador descargado: {0:N1} MB." -f ($tamano / 1MB)) 'OK'

        Write-Log '  Instalando Google Chrome en modo silencioso (puede tardar un poco; no cierres esta ventana)...'
        $proceso = Start-Process -FilePath $instalador -ArgumentList @('/silent', '/install', '--system-level') -Wait -PassThru -ErrorAction Stop
        Write-Log "  El instalador terminó con código $($proceso.ExitCode)." 'INFO'

        $chrome = Get-GoogleChromeInfo
        $alDia = $false
        if ($chrome) {
            if (-not $ultima) {
                $alDia = $true
            } else {
                try { $alDia = ([version]$chrome.Version -ge $ultima) } catch { $alDia = $false }
            }
        }

        if ($chrome) {
            if (-not $ultima) {
                Write-Log "  Google Chrome instalado correctamente para todos los usuarios (versión $($chrome.Version), $($chrome.Ejecutable))." 'OK'
            } elseif ($alDia) {
                Write-Log "  Google Chrome instalado o actualizado a la última versión disponible ($($chrome.Version), $($chrome.Ejecutable))." 'OK'
            } else {
                Write-Log "  Google Chrome quedó en la versión $($chrome.Version), pero la última versión disponible es $ultima. Chrome puede terminar de actualizarse en segundo plano o puede requerir reintentar." 'AVISO'
            }
        } else {
            Write-Log '  El instalador terminó pero no se detectó Google Chrome en Program Files. Revisa el registro de instalación de Chrome.' 'ERROR'
        }
    } catch {
        Write-Log "  Error al descargar o instalar Google Chrome: $($_.Exception.Message)" 'ERROR'
    } finally {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $carpeta) {
                Write-Log "  No se pudo eliminar la carpeta temporal del instalador de Chrome: $carpeta" 'AVISO'
            } else {
                Write-Log '  Archivo de instalación de Chrome eliminado.' 'OK'
            }
        }
    }
}

function Enable-DarkMode {
    <#
        Activa el modo oscuro de Windows y de las aplicaciones, equivalente a
        Configuración > Personalización > Colores > Elegir el modo: Oscuro.
        Se aplica al usuario que ejecuta el script (HKCU, sin nombres fijos).
    #>
    $ruta = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $valores = [ordered]@{
        'AppsUseLightTheme'    = 0
        'SystemUsesLightTheme' = 0
    }

    Write-Log 'Tarea: activar el modo oscuro (Windows y aplicaciones).'

    $pendientes = [ordered]@{}
    foreach ($nombre in $valores.Keys) {
        $actual = Get-ValorRegistro -Ruta $ruta -Nombre $nombre
        if ($null -eq $actual -or [int]$actual -ne $valores[$nombre]) {
            $pendientes[$nombre] = $valores[$nombre]
        }
    }

    if ($pendientes.Count -eq 0) {
        Write-Log '  El modo oscuro ya está activo para Windows y las aplicaciones.' 'OK'
        return
    }

    $detalle = @($pendientes.Keys | ForEach-Object { "$_ = $($pendientes[$_])" }) -join ', '
    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se activaría el modo oscuro en $ruta ($detalle)." 'ACCION'
        return
    }

    try {
        if (-not (Test-Path -LiteralPath $ruta)) {
            New-Item -Path $ruta -Force | Out-Null
        }
        foreach ($nombre in $pendientes.Keys) {
            New-ItemProperty -Path $ruta -Name $nombre -Value ([int]$pendientes[$nombre]) -PropertyType DWord -Force | Out-Null
        }

        # Avisar a Explorer y a las aplicaciones para aplicar el tema sin cerrar sesión.
        if (-not ('PrepararWindows11.Config' -as [type])) {
            Add-Type -Namespace 'PrepararWindows11' -Name 'Config' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
public static extern System.IntPtr SendMessageTimeout(System.IntPtr hWnd, uint Msg, System.UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out System.UIntPtr lpdwResult);
'@
        }
        $resultado = [UIntPtr]::Zero
        [void][PrepararWindows11.Config]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, 'ImmersiveColorSet', 2, 5000, [ref]$resultado)
        Write-Log "  Modo oscuro activado ($detalle). Si alguna ventana no cambia al instante, se aplicará al reiniciar o cerrar sesión." 'OK'
    } catch {
        Write-Log "  No se pudo activar el modo oscuro: $($_.Exception.Message)" 'ERROR'
    }
}

function Enable-NetworkDiscovery {
    <#
        Activa la detección de redes y el uso compartido de archivos eligiendo
        la opción "No, convertir la red a la que estoy conectado en una red
        privada" del aviso de Windows:
          - Convierte a Privada cualquier red conectada que esté como Pública
            (nunca activa la detección de redes sobre redes públicas).
          - Habilita las reglas de firewall de los grupos "Detección de redes"
            y "Compartir archivos e impresoras" para el perfil Privado. Los
            grupos se identifican por su identificador de recurso
            (@FirewallAPI.dll,...), que no depende del idioma de Windows.
          - Inicia los servicios necesarios de detección de redes si están
            detenidos.
    #>
    $grupos = @('@FirewallAPI.dll,-32752', '@FirewallAPI.dll,-28502')

    Write-Log 'Tarea: activar la detección de redes y el uso compartido de archivos en redes privadas.'

    # 1) Convertir la red conectada a Privada (equivale a "No, convertir la red...").
    $perfiles = @()
    try {
        $perfiles = @(Get-NetConnectionProfile -ErrorAction Stop)
    } catch {
        Write-Log "  No se pudieron consultar los perfiles de red: $($_.Exception.Message)" 'AVISO'
    }
    $conectados = @($perfiles | Where-Object { $_.IPv4Connectivity -ne 'Disconnected' -or $_.IPv6Connectivity -ne 'Disconnected' })
    if ($conectados.Count -eq 0) { $conectados = $perfiles }

    foreach ($perfilRed in $conectados) {
        if ($perfilRed.NetworkCategory -eq 'Public') {
            if ($script:EsDryRun) {
                Write-Log "  [DryRun] La red '$($perfilRed.Name)' ($($perfilRed.InterfaceAlias)) está como Pública; se convertiría en Privada." 'ACCION'
            } else {
                try {
                    Set-NetConnectionProfile -InterfaceIndex $perfilRed.InterfaceIndex -NetworkCategory Private -ErrorAction Stop
                    Write-Log "  Red '$($perfilRed.Name)' ($($perfilRed.InterfaceAlias)) convertida de Pública a Privada." 'OK'
                } catch {
                    Write-Log "  No se pudo convertir la red '$($perfilRed.Name)' a Privada: $($_.Exception.Message)" 'AVISO'
                }
            }
        } else {
            Write-Log "  La red '$($perfilRed.Name)' ($($perfilRed.InterfaceAlias)) ya está como $($perfilRed.NetworkCategory)." 'INFO'
        }
    }

    # 2) Reglas de firewall de los grupos de detección de redes y uso compartido, solo perfil Privado.
    $reglas = @()
    try {
        $reglas = @(Get-NetFirewallRule -ErrorAction Stop | Where-Object {
            ($grupos -contains [string]$_.Group) -and ([string]$_.Profile -match 'Private') -and ([string]$_.Enabled -ne 'True')
        })
    } catch {
        Write-Log "  No se pudieron consultar las reglas de firewall: $($_.Exception.Message)" 'AVISO'
    }
    if ($reglas.Count -eq 0) {
        Write-Log '  Las reglas de firewall de detección de redes y uso compartido de archivos para redes privadas ya están habilitadas.' 'OK'
    } elseif ($script:EsDryRun) {
        Write-Log "  [DryRun] Se habilitarían $($reglas.Count) reglas de firewall de detección de redes / uso compartido de archivos para el perfil Privado." 'ACCION'
    } else {
        $habilitadas = 0
        foreach ($regla in $reglas) {
            try {
                Enable-NetFirewallRule -Name $regla.Name -ErrorAction Stop
                $habilitadas++
            } catch {
                Write-Log "  No se pudo habilitar la regla de firewall $($regla.Name): $($_.Exception.Message)" 'AVISO'
            }
        }
        Write-Log "  Reglas de firewall habilitadas para el perfil Privado: $habilitadas de $($reglas.Count)." 'OK'
    }

    # 3) Servicios necesarios para la detección de redes.
    foreach ($nombre in @('fdPHost', 'FDResPub', 'SSDPSRV', 'upnphost')) {
        $servicio = Get-Service -Name $nombre -ErrorAction SilentlyContinue
        if (-not $servicio) { continue }
        if ($servicio.Status -eq 'Stopped') {
            if ($script:EsDryRun) {
                Write-Log "  [DryRun] Se iniciaría el servicio $nombre (necesario para la detección de redes)." 'ACCION'
            } else {
                try {
                    Start-Service -Name $nombre -ErrorAction Stop
                    Write-Log "  Servicio iniciado: $nombre." 'OK'
                } catch {
                    Write-Log "  No se pudo iniciar el servicio $nombre`: $($_.Exception.Message)" 'AVISO'
                }
            }
        } else {
            Write-Log "  Servicio $nombre ya está en estado $($servicio.Status)." 'INFO'
        }
    }
}

function Enable-ClipboardHistory {
    <#
        Activa el historial del portapapeles (Win+V), equivalente a pulsar
        "Activar" en el panel del historial del portapapeles de Windows.
        Se aplica al usuario que ejecuta el script (HKCU, sin nombres fijos).
    #>
    $ruta = 'HKCU:\Software\Microsoft\Clipboard'
    $politicas = @(
        'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System',
        'HKCU:\SOFTWARE\Policies\Microsoft\Windows\System'
    )

    Write-Log 'Tarea: activar el historial del portapapeles (Win+V).'

    $actual = Get-ValorRegistro -Ruta $ruta -Nombre 'EnableClipboardHistory'
    $politicasBloqueadas = @()
    foreach ($rutaPolitica in $politicas) {
        $permitir = Get-ValorRegistro -Ruta $rutaPolitica -Nombre 'AllowClipboardHistory'
        if ($null -ne $permitir -and [int]$permitir -eq 0) {
            $politicasBloqueadas += $rutaPolitica
        }
    }
    if ($null -ne $actual -and [int]$actual -eq 1 -and $politicasBloqueadas.Count -eq 0) {
        Write-Log '  El historial del portapapeles ya está activado.' 'OK'
        return
    }

    if ($script:EsDryRun) {
        if ($null -eq $actual -or [int]$actual -ne 1) {
            Write-Log "  [DryRun] Se pondría EnableClipboardHistory = 1 en $ruta." 'ACCION'
        }
        foreach ($rutaPolitica in $politicasBloqueadas) {
            Write-Log "  [DryRun] Se cambiaría AllowClipboardHistory a 1 en $rutaPolitica (ahora impide usar el historial)." 'ACCION'
        }
        return
    }

    try {
        if (-not (Test-Path -LiteralPath $ruta)) {
            New-Item -Path $ruta -Force | Out-Null
        }
        New-ItemProperty -Path $ruta -Name 'EnableClipboardHistory' -Value 1 -PropertyType DWord -Force | Out-Null
        foreach ($rutaPolitica in $politicasBloqueadas) {
            New-ItemProperty -Path $rutaPolitica -Name 'AllowClipboardHistory' -Value 1 -PropertyType DWord -Force | Out-Null
        }
        Write-Log '  Historial del portapapeles activado. Abre Win+V para verlo.' 'OK'
    } catch {
        Write-Log "  No se pudo activar el historial del portapapeles: $($_.Exception.Message)" 'ERROR'
    }
}

function Enable-StartMenuListMode {
    <#
        Activa el menú Inicio en modo lista (todas las aplicaciones en una
        lista vertical, en lugar de categorías o cuadrícula).
        AllAppsViewMode: 0 = Categorías, 1 = Cuadrícula, 2 = Lista.
        Se aplica al usuario que ejecuta el script (HKCU, sin nombres fijos).
    #>
    Write-Log 'Tarea: activar el menú Inicio en modo lista.'
    Set-DwordRegistro -Ruta 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Start' -Nombre 'AllAppsViewMode' -Valor 2 -Descripcion 'Menú Inicio en modo lista'
}

function Test-ChromeAncladoBarraTareas {
    <#
        Comprueba si Google Chrome está anclado en la barra de tareas mirando
        los datos de Taskband y el acceso directo de Quick Launch.
    #>
    $clave = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband'
    foreach ($nombre in @('Favorites', 'FavoritesResolve')) {
        $valor = Get-ValorRegistro -Ruta $clave -Nombre $nombre
        if ($valor -is [byte[]]) {
            $texto = [Text.Encoding]::Unicode.GetString($valor)
            if ($texto -match '(?i)chrome(\.exe|\.lnk)?') { return $true }
        }
    }
    $acceso = Join-Path -Path $env:APPDATA -ChildPath 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Google Chrome.lnk'
    return (Test-Path -LiteralPath $acceso)
}

function Set-StartPinnedApps {
    <#
        Deja en el menú Inicio únicamente dos anclajes, en este orden:
          1) Google Chrome (W~Chrome)
          2) Microsoft Store
        El archivo start2.bin está cifrado: se descifra, se reescribe la lista
        pinnedList y se vuelve a cifrar con el mismo formato, conservando el
        resto de datos. Antes de escribir se hace respaldo y se cierra
        StartMenuExperienceHost; después se limpia la caché de mosaicos y se
        vuelve a abrir el menú Inicio.
    #>
    $rutaStart2 = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin'
    $idChrome = 'W~Chrome'
    $idStorePorDefecto = 'P~Microsoft.WindowsStore_8wekyb3d8bbwe!App'

    Write-Log 'Tarea: desanclar todo del menú Inicio excepto Microsoft Store y anclar Chrome en primer lugar.'

    $chromeExe = Join-Path -Path $env:ProgramFiles -ChildPath 'Google\Chrome\Application\chrome.exe'
    if (-not (Test-Path -LiteralPath $chromeExe) -and -not (Get-Command 'chrome.exe' -ErrorAction SilentlyContinue)) {
        Write-Log '  No se detectó Google Chrome instalado; el anclaje podría no mostrarse hasta instalarlo.' 'AVISO'
    }

    if (-not (Test-Path -LiteralPath $rutaStart2)) {
        if ($script:EsDryRun) {
            Write-Log "  [DryRun] No existe $rutaStart2; se crearía al abrir el menú Inicio y se dejarían solo Chrome y Microsoft Store." 'ACCION'
            return
        }
        Write-Log "  No existe el archivo de anclajes del menú Inicio ($rutaStart2). Abriendo el menú Inicio para generarlo..." 'INFO'
        try {
            Start-Process -FilePath 'explorer.exe' -ArgumentList 'shell:AppsFolder\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy!App' -ErrorAction Stop
        } catch { }
        for ($i = 0; $i -lt 15; $i++) {
            Start-Sleep -Seconds 1
            if (Test-Path -LiteralPath $rutaStart2) { break }
        }
        if (-not (Test-Path -LiteralPath $rutaStart2)) {
            Write-Log '  No se pudo crear start2.bin. Abre el menú Inicio manualmente y vuelve a ejecutar el script.' 'AVISO'
            return
        }
        Start-Sleep -Seconds 2
    }

    $datos = $null
    try {
        $bytesOriginales = [IO.File]::ReadAllBytes($rutaStart2)
        $plano = ConvertFrom-Start2Bytes -Bytes $bytesOriginales
        $textoPlano = [Text.Encoding]::UTF8.GetString($plano).TrimStart([char]0xFEFF)
        $datos = $textoPlano | ConvertFrom-Json
        if ($null -eq $datos.PSObject.Properties['pinnedList']) {
            throw 'El archivo no contiene la lista de anclajes (pinnedList).'
        }
    } catch {
        Write-Log "  No se pudo leer o descifrar $rutaStart2`: $($_.Exception.Message)" 'AVISO'
        return
    }

    $pinnedActual = @($datos.pinnedList)
    $idsActuales = @($pinnedActual | ForEach-Object { [string]$_.id })
    $entradaStore = @($pinnedActual | Where-Object { [string]$_.id -match 'Microsoft\.WindowsStore_' } | Select-Object -First 1)
    $idStore = $idStorePorDefecto
    if ($entradaStore.Count -gt 0) { $idStore = [string]$entradaStore[0].id }

    if ($idsActuales.Count -eq 2 -and $idsActuales[0] -eq $idChrome -and $idsActuales[1] -eq $idStore) {
        Write-Log '  El menú Inicio ya tiene solo Chrome (primero) y Microsoft Store.' 'OK'
        return
    }

    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se reescribiría la lista de anclajes de start2.bin: $($idsActuales.Count) anclajes actuales a 2 (Chrome primero y Microsoft Store). Después se limpiaría la caché de mosaicos y se reiniciaría el menú Inicio." 'ACCION'
        return
    }

    $datos.pinnedList = @(
        [pscustomobject]@{ id = $idChrome; pinnedBy = 8 }
        [pscustomobject]@{ id = $idStore; pinnedBy = 8 }
    )
    $jsonNuevo = $datos | ConvertTo-Json -Depth 100 -Compress
    $planoNuevo = [Text.Encoding]::UTF8.GetBytes($jsonNuevo)

    # Cerrar el menú Inicio para que no sobrescriba el archivo mientras se escribe.
    foreach ($proceso in @(Get-Process -Name 'StartMenuExperienceHost' -ErrorAction SilentlyContinue)) {
        try { Stop-Process -Id $proceso.Id -Force -ErrorAction Stop } catch { }
    }
    for ($i = 0; $i -lt 10; $i++) {
        if (-not (Get-Process -Name 'StartMenuExperienceHost' -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 500
    }

    $escrito = $false
    try {
        $bytesNuevos = ConvertTo-Start2Bytes -Plain $planoNuevo -OriginalBytes $bytesOriginales
        [IO.File]::WriteAllBytes($rutaStart2, $bytesNuevos)

        # Verificar que el archivo escrito se descifra y contiene solo los dos anclajes.
        $verificacion = ConvertFrom-Start2Bytes -Bytes ([IO.File]::ReadAllBytes($rutaStart2))
        $datosVerificados = ([Text.Encoding]::UTF8.GetString($verificacion).TrimStart([char]0xFEFF)) | ConvertFrom-Json
        $idsVerificados = @($datosVerificados.pinnedList | ForEach-Object { [string]$_.id })
        if ($idsVerificados.Count -ne 2 -or $idsVerificados[0] -ne $idChrome -or $idsVerificados[1] -ne $idStore) {
            throw 'La verificación de start2.bin no coincide con Chrome y Microsoft Store.'
        }
        $escrito = $true
        Write-Log "  Menú Inicio actualizado: $($idsActuales.Count) anclajes a 2: Chrome (primero) y Microsoft Store." 'OK'
    } catch {
        Write-Log "  No se pudo actualizar start2.bin: $($_.Exception.Message)" 'AVISO'
        try {
            [IO.File]::WriteAllBytes($rutaStart2, $bytesOriginales)
            Write-Log '  Se restauró start2.bin original.' 'AVISO'
        } catch {
            Write-Log "  Tampoco se pudo restaurar start2.bin original: $($_.Exception.Message)" 'ERROR'
        }
    }

    if ($escrito) {
        $rutaCloud = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\Cache\DefaultAccount'
        if (Test-Path -LiteralPath $rutaCloud) {
            $clavesTile = @(Get-ChildItem -LiteralPath $rutaCloud -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like '*roamedtilepropertiesmap*' })
            foreach ($claveTile in $clavesTile) {
                $rutaTile = Join-Path -Path $rutaCloud -ChildPath $claveTile.PSChildName
                try {
                    Remove-Item -LiteralPath $rutaTile -Recurse -Force -ErrorAction Stop
                    Write-Log "  Caché de mosaicos de Inicio eliminada: $($claveTile.PSChildName)" 'OK'
                } catch {
                    Write-Log "  No se pudo eliminar la caché de mosaicos $($claveTile.PSChildName): $($_.Exception.Message)" 'AVISO'
                }
            }
        }
    }

    if (-not (Get-Process -Name 'StartMenuExperienceHost' -ErrorAction SilentlyContinue)) {
        Start-Sleep -Milliseconds 500
        try {
            Start-Process -FilePath 'explorer.exe' -ArgumentList 'shell:AppsFolder\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy!App' -ErrorAction Stop
            Write-Log '  Menú Inicio reiniciado para aplicar los anclajes.' 'INFO'
        } catch {
            Write-Log "  No se pudo reabrir el menú Inicio automáticamente (se abrirá al pulsar Inicio): $($_.Exception.Message)" 'AVISO'
        }
    }
}

function Set-TaskbarChromeFirst {
    <#
        Ancla Google Chrome en la barra de tareas en primera posición.
        Windows 11 lee LayoutModification.xml al iniciar Explorer. Para que se
        aplique en un perfil ya existente se respaldan el registro Taskband,
        los accesos directos de la barra de tareas, DefaultLayouts.xml y un
        LayoutModification.xml previo; se escribe el XML con
        PinListPlacement="Replace" (Chrome, Explorador de archivos y Microsoft
        Store), se reinicia Explorer y se retira el XML cuando ya se aplicó.
    #>
    $rutaTaskband = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband'
    $rutaMarcador = 'HKCU:\Software\Preparar-Windows11'
    $carpetaShell = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Microsoft\Windows\Shell'
    $rutaLayout = Join-Path -Path $carpetaShell -ChildPath 'LayoutModification.xml'
    $archivoDefaultLayouts = Join-Path -Path $carpetaShell -ChildPath 'DefaultLayouts.xml'
    $carpetaDefaultLayouts = Join-Path -Path $carpetaShell -ChildPath 'DefaultLayouts'
    $carpetaQuickLaunch = Join-Path -Path $env:APPDATA -ChildPath 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'

    Write-Log 'Tarea: anclar Google Chrome en primer lugar en la barra de tareas.'

    $marcador = Get-ValorRegistro -Ruta $rutaMarcador -Nombre 'TaskbarChromeFirst'
    if ($null -ne $marcador -and [int]$marcador -eq 1 -and (Test-ChromeAncladoBarraTareas)) {
        Write-Log '  Google Chrome ya está anclado en la barra de tareas con la configuración aplicada.' 'OK'
        return
    }

    $chromeExe = Join-Path -Path $env:ProgramFiles -ChildPath 'Google\Chrome\Application\chrome.exe'
    if (-not (Test-Path -LiteralPath $chromeExe) -and -not (Get-Command 'chrome.exe' -ErrorAction SilentlyContinue)) {
        Write-Log '  No se detectó Google Chrome instalado; se omite el anclaje en la barra de tareas.' 'AVISO'
        return
    }

    if ($script:EsDryRun) {
        Write-Log '  [DryRun] Se escribiría LayoutModification.xml con PinListPlacement="Replace" (Chrome primero, Explorador de archivos y Microsoft Store); se reiniciaría Explorer para aplicar el diseño y luego se retiraría el XML.' 'ACCION'
        return
    }

    $habiaLayout = Test-Path -LiteralPath $rutaLayout
    $bytesLayoutPrevio = $null
    if ($habiaLayout) {
        try {
            $bytesLayoutPrevio = [IO.File]::ReadAllBytes($rutaLayout)
        } catch {
            $habiaLayout = $false
        }
    }

    $xmlLayout = @'
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification" xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout" xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout" xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout" Version="1">
  <CustomTaskbarLayoutCollection PinListPlacement="Replace">
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
        <taskbar:DesktopApp DesktopApplicationID="Chrome" />
        <taskbar:DesktopApp DesktopApplicationID="Microsoft.Windows.Explorer" />
        <taskbar:UWA AppUserModelID="Microsoft.WindowsStore_8wekyb3d8bbwe!App" />
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
'@

    try {
        if (-not (Test-Path -LiteralPath $carpetaShell)) { New-Item -ItemType Directory -Path $carpetaShell -Force | Out-Null }
        [IO.File]::WriteAllText($rutaLayout, $xmlLayout, (New-Object System.Text.UTF8Encoding($false)))
    } catch {
        Write-Log "  No se pudo escribir LayoutModification.xml: $($_.Exception.Message)" 'AVISO'
        return
    }

    # Cerrar Explorer por completo desactivando temporalmente AutoRestartShell en Winlogon
    # para que Windows 11 no lo relance automáticamente antes de limpiar Taskband.
    $rutaWinlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $autoRestartPrevio = $null
    try {
        $autoRestartPrevio = Get-ValorRegistro -Ruta $rutaWinlogon -Nombre 'AutoRestartShell'
        New-ItemProperty -Path $rutaWinlogon -Name 'AutoRestartShell' -Value 0 -PropertyType DWord -Force -ErrorAction Stop | Out-Null
    } catch { }

    $errorActionAnteriorExp = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & (Join-Path $env:WINDIR 'System32\taskkill.exe') /f /im explorer.exe 2>$null | Out-Null
    } finally {
        $ErrorActionPreference = $errorActionAnteriorExp
    }
    for ($i = 0; $i -lt 15; $i++) {
        if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 300
    }

    if (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue) {
        if ($null -ne $autoRestartPrevio) {
            try { New-ItemProperty -Path $rutaWinlogon -Name 'AutoRestartShell' -Value ([int]$autoRestartPrevio) -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null } catch { }
        }
        Write-Log '  No se pudo cerrar Explorer por completo; se omite el reinicio de la barra de tareas.' 'AVISO'
        try {
            if ($habiaLayout -and $null -ne $bytesLayoutPrevio) { [IO.File]::WriteAllBytes($rutaLayout, $bytesLayoutPrevio) }
            elseif (Test-Path -LiteralPath $rutaLayout) { Remove-Item -LiteralPath $rutaLayout -Force -ErrorAction Stop }
        } catch { }
        return
    }

    # Con Explorer cerrado, limpiar los anclajes actuales y la caché de diseño.
    if (Test-Path -LiteralPath $rutaTaskband) {
        try {
            Remove-Item -LiteralPath $rutaTaskband -Recurse -Force -ErrorAction Stop
            Write-Log '  Anclajes anteriores de la barra de tareas limpiados (Taskband).' 'INFO'
        } catch {
            Write-Log "  No se pudo limpiar Taskband: $($_.Exception.Message)" 'AVISO'
        }
    }
    if (Test-Path -LiteralPath $carpetaQuickLaunch) {
        foreach ($lnk in @(Get-ChildItem -LiteralPath $carpetaQuickLaunch -Filter '*.lnk' -File -Force -ErrorAction SilentlyContinue)) {
            try { Remove-Item -LiteralPath $lnk.FullName -Force -ErrorAction Stop } catch { }
        }
    }
    if (Test-Path -LiteralPath $archivoDefaultLayouts) {
        try { Remove-Item -LiteralPath $archivoDefaultLayouts -Force -ErrorAction Stop } catch { }
    }
    if (Test-Path -LiteralPath $carpetaDefaultLayouts) {
        try { Remove-Item -LiteralPath $carpetaDefaultLayouts -Recurse -Force -ErrorAction Stop } catch { }
    }

    # Restaurar AutoRestartShell antes de iniciar Explorer nuevamente.
    if ($null -ne $autoRestartPrevio) {
        try { New-ItemProperty -Path $rutaWinlogon -Name 'AutoRestartShell' -Value ([int]$autoRestartPrevio) -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null } catch { }
    }

    Start-Sleep -Seconds 2
    if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
        try {
            Start-Process -FilePath 'explorer.exe' -ErrorAction Stop
            Write-Log '  Explorer iniciado de nuevo.' 'INFO'
        } catch {
            Write-Log "  No se pudo iniciar Explorer: $($_.Exception.Message)" 'AVISO'
        }
    }

    $detectado = $false
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 1
        if (Test-ChromeAncladoBarraTareas) { $detectado = $true; break }
    }

    Start-Sleep -Seconds 1

    # Retirar el XML (o restaurar el que hubiera antes) para que no se reaplique en cada inicio.
    $xmlRetirado = $false
    for ($i = 0; $i -lt 5; $i++) {
        try {
            if ($habiaLayout -and $null -ne $bytesLayoutPrevio) {
                [IO.File]::WriteAllBytes($rutaLayout, $bytesLayoutPrevio)
            } elseif (Test-Path -LiteralPath $rutaLayout) {
                Remove-Item -LiteralPath $rutaLayout -Force -ErrorAction Stop
            }
            $xmlRetirado = $true
            break
        } catch {
            Start-Sleep -Milliseconds 800
        }
    }
    if (-not $xmlRetirado) {
        Write-Log '  No se pudo retirar LayoutModification.xml; podría reaplicarse el diseño en el próximo inicio de sesión.' 'AVISO'
    }

    if ($detectado) {
        try {
            if (-not (Test-Path -LiteralPath $rutaMarcador)) { New-Item -Path $rutaMarcador -Force | Out-Null }
            New-ItemProperty -Path $rutaMarcador -Name 'TaskbarChromeFirst' -Value 1 -PropertyType DWord -Force | Out-Null
        } catch { }
        Write-Log '  Google Chrome anclado en primera posición de la barra de tareas (seguido de Explorador de archivos y Microsoft Store).' 'OK'
    } else {
        Write-Log '  No se pudo confirmar el anclaje de Chrome tras reiniciar Explorer. Si no aparece primero en la barra de tareas, cierra sesión, vuelve a entrar y ejecuta de nuevo el script.' 'AVISO'
    }
}

function Set-BloqueoReinstalacionApps {
    <#
        Directivas y preferencias que impiden que Windows vuelva a instalar
        automáticamente las aplicaciones eliminadas (apps sugeridas,
        aprovisionadas o Copilot) durante el uso normal o las actualizaciones.
    #>
    $politicas = @(
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Nombre = 'DisableWindowsConsumerFeatures'; Valor = 1; Descripcion = 'Bloquear apps sugeridas y experiencias de consumidor' }
        @{ Ruta = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Nombre = 'DisableWindowsConsumerFeatures'; Valor = 1; Descripcion = 'Bloquear apps sugeridas y experiencias de consumidor (usuario)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Nombre = 'RemoveMicrosoftCopilotApp'; Valor = 1; Descripcion = 'Impedir la reinstalación automática de Microsoft Copilot' }
        @{ Ruta = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Nombre = 'RemoveMicrosoftCopilotApp'; Valor = 1; Descripcion = 'Impedir la reinstalación automática de Microsoft Copilot (usuario)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'; Nombre = 'TurnOffWindowsCopilot'; Valor = 1; Descripcion = 'Mantener Copilot desactivado en Windows' }
        @{ Ruta = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'; Nombre = 'TurnOffWindowsCopilot'; Valor = 1; Descripcion = 'Mantener Copilot desactivado en Windows (usuario)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SilentInstalledAppsEnabled'; Valor = 0; Descripcion = 'No instalar apps silenciosamente' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'PreInstalledAppsEnabled'; Valor = 0; Descripcion = 'No reinstalar apps preinstaladas' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'OemPreInstalledAppsEnabled'; Valor = 0; Descripcion = 'No reinstalar apps preinstaladas del fabricante' }
        @{ Ruta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SilentInstalledAppsEnabled'; Valor = 0; Descripcion = 'No instalar apps silenciosamente (equipo)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'PreInstalledAppsEnabled'; Valor = 0; Descripcion = 'No reinstalar apps preinstaladas (equipo)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'OemPreInstalledAppsEnabled'; Valor = 0; Descripcion = 'No reinstalar apps preinstaladas del fabricante (equipo)' }
    )
    foreach ($politica in $politicas) {
        Set-DwordRegistro -Ruta $politica.Ruta -Nombre $politica.Nombre -Valor $politica.Valor -Descripcion $politica.Descripcion
    }

    # Evitar que Microsoft 365 ancle Copilot a la barra de tareas.
    Set-DwordRegistro -Ruta 'HKLM:\SOFTWARE\Policies\Microsoft\Cloud\Office\16.0\Common\copilot' `
        -Nombre 'PinCopilotToTaskbar' -Valor 0 `
        -Descripcion 'Impedir que Microsoft 365 ancle Copilot a la barra de tareas'

    # Marcar Copilot y Microsoft 365 Copilot (OfficeHub) como Deprovisioned en AppxAllUserStore
    # para que Windows Update / Microsoft Store nunca los vuelvan a aprovisionar.
    if (-not $script:EsDryRun) {
        foreach ($pfName in @(
            'Microsoft.MicrosoftOfficeHub_8wekyb3d8bbwe',
            'Microsoft.Copilot_8wekyb3d8bbwe'
        )) {
            $rutaDeprov = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned\$pfName"
            try {
                if (-not (Test-Path -LiteralPath $rutaDeprov)) {
                    New-Item -Path $rutaDeprov -Force | Out-Null
                    Write-Log "  Bloqueado reaprovisionamiento Appx (Deprovisioned): $pfName" 'OK'
                }
            } catch {
                Write-Log "  No se pudo registrar Deprovisioned para $pfName`: $($_.Exception.Message)" 'AVISO'
            }
        }
    }
}

function Remove-AppsNoDeseadas {
    <#
        Elimina por completo las aplicaciones preinstaladas que no se quieren:
          Copilot, Outlook (el nuevo de Windows 11), LinkedIn, Solitario,
          El Tiempo, Enlace Móvil, Clipchamp, Noticias, Teams, To Do,
          Power Automate, Host de experiencia entre dispositivos y Sticky Notes.

        - Quita los paquetes Appx de todos los usuarios y los paquetes
          aprovisionados (para que no se instalen a usuarios nuevos).
        - Desinstala la app clásica Microsoft Copilot (si existe), borra su
          carpeta y su registro.
        - Borra datos residuales de los paquetes en todos los perfiles locales.
        - Bloquea reinstalaciones automáticas con directivas de Windows.
        No toca Microsoft Store, WebView2 Runtime, OneNote ni Microsoft 365.
    #>
    $patron = '^(Microsoft\.Copilot|Microsoft\.MicrosoftOfficeHub|Microsoft\.OutlookForWindows|7EE7776C\.LinkedInforWindows|Microsoft\.MicrosoftSolitaireCollection|Microsoft\.BingWeather|Microsoft\.YourPhone|Clipchamp\.Clipchamp|Microsoft\.BingNews|MSTeams|MicrosoftTeams|Microsoft\.Todos|Microsoft\.PowerAutomateDesktop|MicrosoftWindows\.CrossDevice|Microsoft\.MicrosoftStickyNotes)(_|$)'
    $nombresLegibles = 'Copilot (y Microsoft 365 Copilot / OfficeHub), Outlook, LinkedIn, Solitario, El Tiempo, Enlace Móvil, Clipchamp, Noticias, Teams, To Do, Power Automate, Host de experiencia entre dispositivos y Sticky Notes'

    Write-Log "Tarea: eliminar las aplicaciones no deseadas ($nombresLegibles) y bloquear su reinstalación."

    $esAdmin = Test-EsAdministrador
    $paquetes = @()
    if ($esAdmin) {
        try { $paquetes = @(Get-AppxPackage -AllUsers -ErrorAction Stop) } catch { $paquetes = @() }
    }
    if ($paquetes.Count -eq 0) {
        try { $paquetes = @(Get-AppxPackage -ErrorAction Stop) } catch { $paquetes = @() }
    }
    $paquetesObjetivo = @($paquetes | Where-Object { [string]$_.Name -match $patron } | Sort-Object -Property PackageFullName -Unique)

    $provisionados = @()
    if ($esAdmin) {
        try {
            $provisionados = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object {
                ([string]$_.DisplayName -match $patron) -or ([string]$_.PackageName -match $patron)
            })
        } catch {
            Write-Log "  No se pudieron enumerar los paquetes aprovisionados: $($_.Exception.Message)" 'AVISO'
        }
    }

    # App clásica Microsoft Copilot (carpeta, desinstalador y registro).
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    $rutasCopilot = @()
    if ($pf86) { $rutasCopilot += (Join-Path -Path $pf86 -ChildPath 'Microsoft\Copilot') }
    $rutasCopilot += (Join-Path -Path $env:ProgramFiles -ChildPath 'Microsoft\Copilot')
    $rutasCopilot = @($rutasCopilot | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ })

    $clavesCopilot = @()
    foreach ($clave in @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Copilot',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Copilot',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Copilot'
    )) {
        if (Test-Path -LiteralPath $clave) { $clavesCopilot += $clave }
    }

    $desinstaladorCopilot = $null
    $argumentosCopilot = @()
    foreach ($clave in $clavesCopilot) {
        $cadenaDesinstalacion = [string](Get-ValorRegistro -Ruta $clave -Nombre 'UninstallString')
        if (-not $cadenaDesinstalacion) { continue }
        $texto = $cadenaDesinstalacion.Trim()
        if ($texto.StartsWith('"')) {
            $fin = $texto.IndexOf('"', 1)
            if ($fin -gt 0) {
                $ejecutable = $texto.Substring(1, $fin - 1)
                $resto = $texto.Substring($fin + 1).Trim()
                if ($resto) { $argumentosCopilot = @($resto -split '\s+' | Where-Object { $_ }) }
            } else { $ejecutable = $texto.Trim('"') }
        } else {
            $partes = $texto -split '\s+', 2
            $ejecutable = $partes[0]
            if ($partes.Count -gt 1) { $argumentosCopilot = @($partes[1] -split '\s+' | Where-Object { $_ }) }
        }
        if ($ejecutable -and (Test-Path -LiteralPath $ejecutable)) {
            $desinstaladorCopilot = $ejecutable
            break
        }
    }
    if (-not $desinstaladorCopilot) {
        foreach ($carpeta in $rutasCopilot) {
            $carpetaAplicacion = Join-Path -Path $carpeta -ChildPath 'Application'
            if (-not (Test-Path -LiteralPath $carpetaAplicacion)) { continue }
            $candidato = Get-ChildItem -LiteralPath $carpetaAplicacion -Recurse -Filter 'copilot_setup.exe' -File -ErrorAction SilentlyContinue | Sort-Object -Property FullName -Descending | Select-Object -First 1
            if ($candidato) {
                $desinstaladorCopilot = $candidato.FullName
                $argumentosCopilot = @('--uninstall', '--mscopilot', '--channel=stable', '--system-level', '--verbose-logging')
                break
            }
        }
    }

    # Datos residuales de los paquetes y de Copilot en todos los perfiles locales.
    $datosAppx = @()
    $datosCopilot = @()
    foreach ($perfil in @(Get-PerfilesLocales)) {
        $carpetaPaquetes = Join-Path -Path $perfil -ChildPath 'AppData\Local\Packages'
        if (Test-Path -LiteralPath $carpetaPaquetes) {
            foreach ($dir in @(Get-ChildItem -LiteralPath $carpetaPaquetes -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $patron })) {
                $datosAppx += $dir.FullName
            }
        }
        $carpetaCopilotUsuario = Join-Path -Path $perfil -ChildPath 'AppData\Local\Microsoft\Copilot'
        if (Test-Path -LiteralPath $carpetaCopilotUsuario) { $datosCopilot += $carpetaCopilotUsuario }
    }
    $datosAppx = @($datosAppx | Select-Object -Unique)
    $datosCopilot = @($datosCopilot | Select-Object -Unique)

    if ($script:EsDryRun) {
        if ($paquetesObjetivo.Count -eq 0) {
            Write-Log '  No hay paquetes Appx de la lista instalados para el usuario actual.' 'INFO'
        } else {
            Write-Log "  [DryRun] Se quitarían $($paquetesObjetivo.Count) paquetes Appx (de todos los usuarios):" 'ACCION'
            foreach ($paquete in $paquetesObjetivo) {
                Write-Log "    - $($paquete.Name) $($paquete.Version) [$($paquete.PackageFullName)]" 'ACCION'
            }
        }
        if ($provisionados.Count -gt 0) {
            Write-Log "  [DryRun] Se quitarían $($provisionados.Count) paquetes aprovisionados coincidentes:" 'ACCION'
            foreach ($prov in $provisionados) {
                Write-Log "    - $($prov.DisplayName) [$($prov.PackageName)]" 'ACCION'
            }
        } elseif (-not $esAdmin) {
            Write-Log '  [DryRun] Se quitarían también los paquetes aprovisionados coincidentes (la enumeración requiere administrador; se simula la acción).' 'ACCION'
        }
        if ($rutasCopilot.Count -gt 0 -or $clavesCopilot.Count -gt 0) {
            if ($desinstaladorCopilot) {
                Write-Log "  [DryRun] Se ejecutaría el desinstalador de Microsoft Copilot: `"$desinstaladorCopilot`" $($argumentosCopilot -join ' ')." 'ACCION'
            } else {
                Write-Log '  [DryRun] No se encontró el desinstalador de Copilot; se borrarían sus archivos y registro directamente.' 'ACCION'
            }
            foreach ($carpeta in $rutasCopilot) {
                $datos = Get-DatosCarpeta -Ruta $carpeta
                Write-Log ("    - Carpeta de Copilot que se eliminaría: {0} ({1} archivos, {2:N1} MB)." -f $carpeta, $datos.Archivos, $datos.MB) 'ACCION'
            }
            foreach ($clave in $clavesCopilot) {
                Write-Log "    - Clave de registro de Copilot que se eliminaría: $clave." 'ACCION'
            }
        } else {
            Write-Log '  Microsoft Copilot (app clásica) no está instalado.' 'INFO'
        }
        foreach ($carpeta in @($datosAppx + $datosCopilot)) {
            $datos = Get-DatosCarpeta -Ruta $carpeta
            Write-Log ("  [DryRun] Se eliminarían datos residuales: {0} ({1} archivos, {2:N1} MB)." -f $carpeta, $datos.Archivos, $datos.MB) 'ACCION'
        }
        Write-Log '  [DryRun] Se aplicarían las directivas para bloquear la reinstalación automática de estas aplicaciones:' 'ACCION'
        Set-BloqueoReinstalacionApps
        return
    }

    # 1) Detener procesos de las aplicaciones que se van a eliminar.
    $nombresProcesos = @('Copilot', 'mscopilot', 'copilotapp', 'CopilotUpdate', 'olk', 'ms-teams', 'Teams', 'PhoneExperienceHost', 'YourPhone', 'CrossDeviceService', 'CrossDeviceResume', 'Clipchamp', 'Solitaire', 'BingNews', 'BingWeather', 'StickyNotes', 'PowerAutomate', 'PowerAutomateDesktop', 'Todos')
    $procesosDetenidos = @()
    foreach ($nombre in $nombresProcesos) {
        foreach ($proceso in @(Get-Process -Name $nombre -ErrorAction SilentlyContinue)) {
            try {
                Stop-Process -Id $proceso.Id -Force -ErrorAction Stop
                $procesosDetenidos += $nombre
            } catch { }
        }
    }
    if ($procesosDetenidos.Count -gt 0) {
        $resumenProcesos = @($procesosDetenidos | Select-Object -Unique) -join ', '
        Write-Log "  Procesos de las apps detenidos: $resumenProcesos." 'INFO'
        Start-Sleep -Seconds 2
    }

    # 2) Quitar paquetes aprovisionados para que no se instalen a usuarios nuevos.
    if ($esAdmin) {
        try {
            $provisionados = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object {
                ([string]$_.DisplayName -match $patron) -or ([string]$_.PackageName -match $patron)
            })
        } catch {
            $provisionados = @()
            Write-Log "  No se pudieron enumerar los paquetes aprovisionados: $($_.Exception.Message)" 'AVISO'
        }
    }
    foreach ($prov in $provisionados) {
        try {
            Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction Stop | Out-Null
            Write-Log "  Paquete aprovisionado eliminado: $($prov.DisplayName) ($($prov.PackageName))." 'OK'
        } catch {
            Write-Log "  No se pudo eliminar el paquete aprovisionado $($prov.PackageName): $($_.Exception.Message)" 'AVISO'
        }
    }

    # 3) Quitar paquetes Appx de todos los usuarios.
    foreach ($paquete in $paquetesObjetivo) {
        $eliminado = $false
        try {
            Remove-AppxPackage -Package $paquete.PackageFullName -AllUsers -ErrorAction Stop
            $eliminado = $true
        } catch {
            try {
                Remove-AppxPackage -Package $paquete.PackageFullName -ErrorAction Stop
                $eliminado = $true
            } catch {
                Write-Log "  No se pudo eliminar el paquete $($paquete.PackageFullName): $($_.Exception.Message)" 'AVISO'
            }
        }
        if ($eliminado) {
            Write-Log "  Paquete Appx eliminado: $($paquete.Name) $($paquete.Version) [$($paquete.PackageFullName)]." 'OK'
        }
    }

    # 4) Desinstalar la app clásica Microsoft Copilot y borrar sus restos.
    if ($desinstaladorCopilot) {
        Write-Log "  Ejecutando el desinstalador de Microsoft Copilot: `"$desinstaladorCopilot`" $($argumentosCopilot -join ' ')"
        try {
            if ($argumentosCopilot.Count -gt 0) {
                $procesoCopilot = Start-Process -FilePath $desinstaladorCopilot -ArgumentList $argumentosCopilot -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
            } else {
                $procesoCopilot = Start-Process -FilePath $desinstaladorCopilot -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
            }
            Write-Log "    El desinstalador de Copilot terminó con código $($procesoCopilot.ExitCode)." 'INFO'
        } catch {
            Write-Log "    No se pudo ejecutar el desinstalador de Copilot: $($_.Exception.Message)" 'AVISO'
        }
        Start-Sleep -Seconds 2
    } elseif ($rutasCopilot.Count -gt 0) {
        Write-Log '  No se encontró el desinstalador de Copilot; se eliminarán sus archivos directamente.' 'AVISO'
    }
    foreach ($nombre in @('Copilot', 'mscopilot', 'copilotapp', 'copilotapp_proxy', 'mscopilot_proxy', 'CopilotUpdate')) {
        Get-Process -Name $nombre -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    foreach ($carpeta in $rutasCopilot) {
        if (-not (Test-Path -LiteralPath $carpeta)) { continue }
        $datos = Get-DatosCarpeta -Ruta $carpeta
        Write-Log ("  Eliminando carpeta de Copilot: {0} ({1} archivos, {2:N1} MB)..." -f $carpeta, $datos.Archivos, $datos.MB)
        if (Remove-CarpetaForzada -Ruta $carpeta -TomarPropiedad) {
            Write-Log "    Eliminada: $carpeta" 'OK'
        } else {
            Write-Log "    No se pudo eliminar por completo: $carpeta" 'AVISO'
            if (Test-Path -LiteralPath $carpeta) {
                $programados = 0
                foreach ($archivo in @(Get-ChildItem -LiteralPath $carpeta -Recurse -Force -File -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)) {
                    if (Register-EliminacionAlReiniciar -Ruta $archivo.FullName) { $programados++ }
                }
                $carpetasRestantes = @(Get-ChildItem -LiteralPath $carpeta -Recurse -Force -Directory -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)
                $carpetasRestantes += @(Get-Item -LiteralPath $carpeta -Force -ErrorAction SilentlyContinue)
                foreach ($restante in $carpetasRestantes) {
                    [void](Register-EliminacionAlReiniciar -Ruta $restante.FullName)
                }
                if ($programados -gt 0) {
                    Write-Log "    Se programaron $programados archivos restantes para eliminarse al reiniciar Windows." 'AVISO'
                }
            }
        }
    }
    foreach ($clave in $clavesCopilot) {
        if (-not (Test-Path -LiteralPath $clave)) { continue }
        try {
            Remove-Item -LiteralPath $clave -Recurse -Force -ErrorAction Stop
            Write-Log "  Clave de registro de Copilot eliminada: $clave" 'OK'
        } catch {
            Write-Log "  No se pudo eliminar la clave de registro $clave`: $($_.Exception.Message)" 'AVISO'
        }
    }

    # Eliminar claves App Paths y accesos directos huérfanos de Copilot en Menú Inicio, barra de tareas y Escritorio.
    foreach ($claveAppPath in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\copilotapp_proxy.exe',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\copilotapp_proxy.exe',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\copilotapp_proxy.exe'
    )) {
        if (Test-Path -LiteralPath $claveAppPath) {
            try {
                Remove-Item -LiteralPath $claveAppPath -Recurse -Force -ErrorAction Stop
                Write-Log "  Clave App Paths de Copilot eliminada: $claveAppPath" 'OK'
            } catch { }
        }
    }

    $carpetasAccesosCopilot = @(
        (Join-Path -Path $env:APPDATA -ChildPath 'Microsoft\Windows\Start Menu\Programs'),
        (Join-Path -Path $env:ProgramData -ChildPath 'Microsoft\Windows\Start Menu\Programs'),
        (Join-Path -Path $env:APPDATA -ChildPath 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'),
        (Join-Path -Path $env:APPDATA -ChildPath 'Microsoft\Internet Explorer\Quick Launch\User Pinned\ImplicitAppShortcuts'),
        (Join-Path -Path $env:USERPROFILE -ChildPath 'Desktop'),
        (Join-Path -Path $env:PUBLIC -ChildPath 'Desktop')
    )
    $wshCopilot = $null
    try { $wshCopilot = New-Object -ComObject WScript.Shell } catch { }
    $seBorroAccesoCopilot = $false
    foreach ($dirAcceso in $carpetasAccesosCopilot) {
        if (-not (Test-Path -LiteralPath $dirAcceso)) { continue }
        foreach ($lnk in @(Get-ChildItem -LiteralPath $dirAcceso -Recurse -Filter '*.lnk' -File -Force -ErrorAction SilentlyContinue)) {
            $esCopilot = ($lnk.Name -like '*Copilot*')
            if (-not $esCopilot -and $wshCopilot) {
                try {
                    $destinoLnk = [string]$wshCopilot.CreateShortcut($lnk.FullName).TargetPath
                    if ($destinoLnk -match 'Microsoft\\Copilot\\|copilotapp_proxy\.exe|mscopilot_proxy\.exe') {
                        $esCopilot = $true
                    }
                } catch { }
            }
            if ($esCopilot) {
                try {
                    Remove-Item -LiteralPath $lnk.FullName -Force -ErrorAction Stop
                    $seBorroAccesoCopilot = $true
                    Write-Log "  Acceso directo residual de Copilot eliminado: $($lnk.FullName)" 'OK'
                } catch { }
            }
        }
    }
    if ($seBorroAccesoCopilot) {
        Stop-Process -Name 'StartMenuExperienceHost', 'SearchHost' -Force -ErrorAction SilentlyContinue
        Write-Log '  Caché del Menú Inicio y Búsqueda refrescada tras eliminar accesos directos de Copilot.' 'INFO'
    }

    # 5) Borrar datos residuales de las apps en todos los perfiles locales.
    foreach ($carpeta in @($datosAppx + $datosCopilot)) {
        if (-not (Test-Path -LiteralPath $carpeta)) { continue }
        $datos = Get-DatosCarpeta -Ruta $carpeta
        Write-Log ("  Eliminando datos residuales: {0} ({1} archivos, {2:N1} MB)..." -f $carpeta, $datos.Archivos, $datos.MB)
        if (Remove-CarpetaForzada -Ruta $carpeta -TomarPropiedad) {
            Write-Log "    Eliminada: $carpeta" 'OK'
        } else {
            Write-Log "    No se pudo eliminar por completo: $carpeta" 'AVISO'
        }
    }

    # 6) Bloquear la reinstalación automática en actualizaciones y en el uso diario.
    Write-Log '  Aplicando bloqueo para impedir la reinstalación automática de estas aplicaciones...'
    Set-BloqueoReinstalacionApps
    Write-Log '  Bloqueo de reinstalación aplicado (CloudContent, ContentDeliveryManager, WindowsAI y WindowsCopilot).' 'OK'

    # 7) Comprobación final.
    $restantes = @()
    try {
        $restantes = @(Get-AppxPackage -AllUsers -ErrorAction Stop | Where-Object { [string]$_.Name -match $patron } | Sort-Object -Property PackageFullName -Unique)
    } catch {
        try { $restantes = @(Get-AppxPackage -ErrorAction Stop | Where-Object { [string]$_.Name -match $patron }) } catch { $restantes = @() }
    }
    $carpetasCopilotRestantes = @($rutasCopilot | Where-Object { Test-Path -LiteralPath $_ })
    if ($restantes.Count -eq 0 -and $carpetasCopilotRestantes.Count -eq 0) {
        Write-Log '  Aplicaciones no deseadas eliminadas por completo.' 'OK'
    } else {
        if ($restantes.Count -gt 0) {
            Write-Log ("  Quedan paquetes de la lista: " + (($restantes | ForEach-Object { $_.PackageFullName }) -join '; ')) 'AVISO'
        }
        if ($carpetasCopilotRestantes.Count -gt 0) {
            Write-Log ("  Queda la carpeta de Copilot: " + ($carpetasCopilotRestantes -join '; ')) 'AVISO'
        }
        Write-Log '  Reinicia Windows y vuelve a ejecutar el script para completar la limpieza.' 'AVISO'
    }
}

function Get-CarpetasConocidas {
    $mapa = [ordered]@{
        'Desktop'     = 'Escritorio'
        'Personal'    = 'Documentos'
        'My Pictures' = 'Imágenes'
        'My Music'    = 'Música'
        'My Video'    = 'Vídeos'
    }
    $ruta = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $resultado = @()
    foreach ($nombre in $mapa.Keys) {
        $valor = Get-ValorRegistro -Ruta $ruta -Nombre $nombre
        if ($valor) {
            $resultado += [pscustomobject]@{
                Nombre = $mapa[$nombre]
                Ruta   = [Environment]::ExpandEnvironmentVariables([string]$valor)
            }
        }
    }
    return $resultado
}

function Remove-CarpetaForzada {
    param(
        [Parameter(Mandatory)][string]$Ruta,
        [switch]$TomarPropiedad
    )
    if (-not (Test-Path -LiteralPath $Ruta)) { return $true }
    $errorActionAnterior = $ErrorActionPreference
    try {
        # En PowerShell 5.1, con $ErrorActionPreference = 'Stop', cualquier línea
        # en stderr de takeown, icacls o cmd/rd (p. ej. "Acceso denegado" en un
        # DLL en uso) se convierte en una excepción fatal NativeCommandError.
        $ErrorActionPreference = 'Continue'
        if ($TomarPropiedad) {
            # Tomar propiedad y dar control total a Administradores antes de borrar.
            # takeown espera "S" (Sí) en Windows en español y "Y" (Yes) en inglés.
            $respuesta = 'Y'
            if ((Get-UICulture).Name -like 'es*') { $respuesta = 'S' }
            & (Join-Path $env:WINDIR 'System32\takeown.exe') /f $Ruta /r /a /d $respuesta 2>$null | Out-Null
            & (Join-Path $env:WINDIR 'System32\icacls.exe') $Ruta /grant '*S-1-5-32-544:(F)' /t /c 2>$null | Out-Null
        }
        try {
            Remove-Item -LiteralPath $Ruta -Recurse -Force -ErrorAction Stop
        } catch {
            # Segundo intento con rd por si hay rutas largas, atributos especiales o archivos bloqueados.
            & cmd.exe /c "rd /s /q `"$Ruta`"" 2>$null | Out-Null
        }
    } finally {
        $ErrorActionPreference = $errorActionAnterior
    }
    return (-not (Test-Path -LiteralPath $Ruta))
}

function Restore-CarpetasConocidasDesdeOneDrive {
    <#
        Desvincula Escritorio, Documentos, Imágenes, Música y Vídeos de OneDrive:
          - Detiene OneDrive para evitar bloqueos y re-redirecciones.
          - Verifica que no haya archivos solo en la nube (Files On-Demand).
          - Copia los archivos locales de OneDrive\<carpeta> a %USERPROFILE%\<carpeta>.
          - Restablece las rutas en User Shell Folders, Shell Folders y GUIDs de Windows 11.
          - Llama a SHSetKnownFolderPath para actualizar el sistema al instante.
    #>
    $carpetaOneDrive = Join-Path -Path $env:USERPROFILE -ChildPath 'OneDrive'
    $prefijoOneDrive = $carpetaOneDrive.TrimEnd('\') + '\'
    $rutaUSF = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $rutaSF  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders'

    $definiciones = @(
        @{
            Nombre     = 'Escritorio'
            ValorUSF   = 'Desktop'
            GuidExtra  = '{754AC886-DF64-4CBA-86B5-F7FBF4FBCEF5}'
            KnownGuid  = 'B4BFCC3A-DB2C-424C-B029-7FE99A87C641'
            DestinoRel = 'Desktop'
        }
        @{
            Nombre     = 'Documentos'
            ValorUSF   = 'Personal'
            GuidExtra  = '{F42EE2D3-909F-4907-8871-4C22FC0BF756}'
            KnownGuid  = 'FDD39AD0-238F-46AF-ADB4-6C85480369C7'
            DestinoRel = 'Documents'
        }
        @{
            Nombre     = 'Imágenes'
            ValorUSF   = 'My Pictures'
            GuidExtra  = '{0DDD015D-B06C-45D5-8C4C-F59713854639}'
            KnownGuid  = '33E28130-4E1E-4676-835A-98395C3BC3BB'
            DestinoRel = 'Pictures'
        }
        @{
            Nombre     = 'Música'
            ValorUSF   = 'My Music'
            GuidExtra  = '{A0C69A99-21C8-4671-8703-7934162FCF1D}'
            KnownGuid  = '4BD8D571-6D19-48D3-BE97-422220080E43'
            DestinoRel = 'Music'
        }
        @{
            Nombre     = 'Vídeos'
            ValorUSF   = 'My Video'
            GuidExtra  = '{35286A68-3C57-41A1-BBB1-0EAE73D76C95}'
            KnownGuid  = '18989B1D-99B5-455B-841C-AB7C74E4DDFC'
            DestinoRel = 'Videos'
        }
    )

    $redirigidas = @()
    foreach ($d in $definiciones) {
        $raw = Get-ValorRegistro -Ruta $rutaUSF -Nombre $d.ValorUSF
        if (-not $raw) { continue }
        $expandida = [Environment]::ExpandEnvironmentVariables([string]$raw)
        if (($expandida -ieq $carpetaOneDrive) -or $expandida.StartsWith($prefijoOneDrive, [System.StringComparison]::OrdinalIgnoreCase)) {
            $d.Origen = $expandida
            $d.Destino = Join-Path -Path $env:USERPROFILE -ChildPath $d.DestinoRel
            $d.DestinoExpand = "%USERPROFILE%\$($d.DestinoRel)"
            $redirigidas += $d
        }
    }

    if ($redirigidas.Count -eq 0) {
        if (-not $script:EsDryRun) {
            try {
                $shellApp = New-Object -ComObject Shell.Application
                $accesoRapido = $shellApp.Namespace('shell:::{679f85cb-0220-4080-b29b-5540cc05aab6}')
                if ($accesoRapido) {
                    foreach ($item in @($accesoRapido.Items())) {
                        $rutaItem = [string]$item.Path
                        if ($rutaItem -and (($rutaItem -ieq $carpetaOneDrive) -or $rutaItem.StartsWith($prefijoOneDrive, [System.StringComparison]::OrdinalIgnoreCase))) {
                            try {
                                $item.InvokeVerb('unpinfromhome')
                                Write-Log "  Desanclado de Acceso rápido (ruta vieja de OneDrive): $rutaItem" 'OK'
                            } catch { }
                        }
                    }
                }
            } catch { }
        }
        return
    }

    Write-Log 'Tarea: desvincular carpetas conocidas de OneDrive y devolverlas a la carpeta del usuario.'

    if ($script:EsDryRun) {
        foreach ($d in $redirigidas) {
            Write-Log "  [DryRun] Se movería '$($d.Nombre)' de '$($d.Origen)' a '$($d.Destino)' y se restablecería el registro." 'ACCION'
        }
        return
    }

    # Detener OneDrive para que no bloquee archivos ni vuelva a redirigir las carpetas.
    Get-Process -Name 'OneDrive', 'FileCoAuth', 'OneDriveStandaloneUpdater' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1

    # Cargar helper Win32 SHSetKnownFolderPath una sola vez.
    if (-not ('PrepaKnownFolder' -as [type])) {
        try {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PrepaKnownFolder {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SHSetKnownFolderPath(ref Guid rfid, uint dwFlags, IntPtr hToken, string pszPath);
}
'@ -ErrorAction Stop | Out-Null
        } catch {
            Write-Log "  No se pudo cargar SHSetKnownFolderPath (se usará solo el registro): $($_.Exception.Message)" 'AVISO'
        }
    }

    foreach ($d in $redirigidas) {
        $origen = $d.Origen
        $destino = $d.Destino

        # Asegurar carpeta local de destino.
        if (-not (Test-Path -LiteralPath $destino)) {
            try {
                New-Item -ItemType Directory -Path $destino -Force | Out-Null
            } catch {
                Write-Log "  No se pudo crear la carpeta local '$destino' para '$($d.Nombre)': $($_.Exception.Message)" 'AVISO'
                continue
            }
        }

        if ($d.Nombre -eq 'Documentos') {
            Write-Log "  'Documentos': desvinculación forzosa (los archivos existentes se dejan en '$origen')." 'INFO'
        } elseif (Test-Path -LiteralPath $origen) {
            Write-Log "  Copiando '$($d.Nombre)' de '$origen' a '$destino'..."
            $errorActionAnterior = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $robocopyExe = Join-Path -Path $env:WINDIR -ChildPath 'System32\robocopy.exe'
                # /XJ evita seguir uniones/reparse points recursivos; /R:2 /W:1 evita bloqueos largos.
                & $robocopyExe $origen $destino /E /COPY:DAT /XJ /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
                $rc = $LASTEXITCODE
            } finally {
                $ErrorActionPreference = $errorActionAnterior
            }
            if ($rc -ge 8) {
                Write-Log "  robocopy informó un error (código $rc) al copiar '$($d.Nombre)' desde '$origen'. Verifica si algún archivo no se pudo copiar." 'AVISO'
            }
        }

        # Restablecer rutas en el registro.
        try {
            New-ItemProperty -Path $rutaUSF -Name $d.ValorUSF -Value $d.DestinoExpand -PropertyType ExpandString -Force | Out-Null
            if ($null -ne (Get-ValorRegistro -Ruta $rutaUSF -Nombre $d.GuidExtra)) {
                New-ItemProperty -Path $rutaUSF -Name $d.GuidExtra -Value $d.DestinoExpand -PropertyType ExpandString -Force | Out-Null
            }
            if (Test-Path -LiteralPath $rutaSF) {
                New-ItemProperty -Path $rutaSF -Name $d.ValorUSF -Value $destino -PropertyType String -Force | Out-Null
            }
            if ('PrepaKnownFolder' -as [type]) {
                $guid = [Guid]::new($d.KnownGuid)
                [void][PrepaKnownFolder]::SHSetKnownFolderPath([ref]$guid, 0, [IntPtr]::Zero, $destino)
            }
            Write-Log "  '$($d.Nombre)' desvinculada de OneDrive -> $destino" 'OK'
        } catch {
            Write-Log "  No se pudo actualizar la ruta de '$($d.Nombre)' en el registro: $($_.Exception.Message)" 'AVISO'
        }
    }

    # Actualizar los accesos anclados del panel izquierdo del Explorador (Acceso rápido / Inicio).
    # Windows 11 conserva pines viejos apuntando a OneDrive\Escritorio, OneDrive\Imágenes, etc.
    try {
        $shellApp = New-Object -ComObject Shell.Application
        $accesoRapido = $shellApp.Namespace('shell:::{679f85cb-0220-4080-b29b-5540cc05aab6}')
        if ($accesoRapido) {
            $itemsAnclados = @($accesoRapido.Items())
            foreach ($item in $itemsAnclados) {
                $rutaItem = [string]$item.Path
                if ($rutaItem -and (($rutaItem -ieq $carpetaOneDrive) -or $rutaItem.StartsWith($prefijoOneDrive, [System.StringComparison]::OrdinalIgnoreCase))) {
                    try {
                        $item.InvokeVerb('unpinfromhome')
                        Write-Log "  Desanclado de Acceso rápido (ruta vieja de OneDrive): $rutaItem" 'OK'
                    } catch { }
                }
            }
            $rutasActuales = @($accesoRapido.Items() | ForEach-Object { [string]$_.Path })
            foreach ($d in $redirigidas) {
                $yaAnclada = $rutasActuales | Where-Object { $_ -ieq $d.Destino } | Select-Object -First 1
                if (-not $yaAnclada -and (Test-Path -LiteralPath $d.Destino)) {
                    try {
                        $nsDestino = $shellApp.Namespace($d.Destino)
                        if ($nsDestino) {
                            $nsDestino.Self.InvokeVerb('pintohome')
                            Write-Log "  Reanclada en Acceso rápido: $($d.Destino)" 'OK'
                        }
                    } catch { }
                }
            }
        }
    } catch {
        Write-Log "  No se pudieron refrescar los pines de Acceso rápido: $($_.Exception.Message)" 'AVISO'
    }
}

function Uninstall-OneDrive {
    <#
        Desinstala OneDrive por completo:
          - Detiene sus procesos.
          - Ejecuta OneDriveSetup.exe /uninstall.
          - Elimina carpetas restantes (incluida C:\Users\<usuario>\OneDrive).
          - Limpia registro (HKCU\Software\Microsoft\OneDrive, CLSID, Run,
            variables de entorno OneDrive*) y tareas programadas.

        Protección: si alguna carpeta conocida (Documentos, Imágenes, Escritorio,
        Música o Vídeos) estuviera redirigida dentro de OneDrive, NO se borra la
        carpeta de usuario para no perder archivos.
    #>
    $carpetaUsuario = Join-Path -Path $env:USERPROFILE -ChildPath 'OneDrive'
    $datosLocales   = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Microsoft\OneDrive'
    $datosPrograma  = Join-Path -Path $env:ProgramData -ChildPath 'Microsoft OneDrive'
    $tempOneDrive   = Join-Path -Path $env:SystemDrive -ChildPath 'OneDriveTemp'
    $claveDesinstalacion = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe'
    $claveRun       = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    $claveEntorno   = 'HKCU:\Environment'
    $clavesRegistro = @(
        'HKCU:\Software\Microsoft\OneDrive',
        $claveDesinstalacion,
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe',
        'HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace\{018D5C66-4533-4307-9B53-224DE2ED1FE6}',
        'Registry::HKEY_CLASSES_ROOT\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}',
        'Registry::HKEY_CLASSES_ROOT\Wow6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}'
    )
    $nombresEntorno = @('OneDrive', 'OneDriveConsumer', 'OneDriveCommercial')

    $carpetasPrograma = @()
    $carpetasPrograma += Join-Path -Path $env:ProgramFiles -ChildPath 'Microsoft OneDrive'
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($pf86) { $carpetasPrograma += Join-Path -Path $pf86 -ChildPath 'Microsoft OneDrive' }

    Write-Log 'Tarea: desinstalar OneDrive por completo y eliminar la carpeta de OneDrive del usuario.'

    # Desvincular y devolver primero las carpetas conocidas que estén dentro de OneDrive.
    Restore-CarpetasConocidasDesdeOneDrive

    # Todas las carpetas conocidas ya se desvincularon arriba; la carpeta OneDrive
    # del usuario se eliminará de forma forzada después de desinstalar OneDrive.
    $borrarCarpetaUsuario = $true

    # Localizar el desinstalador (primero el registrado en Uninstall, luego los del sistema).
    $exeDesinstalador = $null
    $cadenaDesinstalacion = Get-ValorRegistro -Ruta $claveDesinstalacion -Nombre 'UninstallString'
    if ($cadenaDesinstalacion) {
        if ($cadenaDesinstalacion -match '^\s*"([^"]+)"') {
            $candidato = $Matches[1]
        } else {
            $candidato = ($cadenaDesinstalacion -split '\s+')[0]
        }
        if (Test-Path -LiteralPath $candidato) { $exeDesinstalador = $candidato }
    }
    if (-not $exeDesinstalador) {
        foreach ($candidato in @(
            (Join-Path -Path $env:WINDIR -ChildPath 'System32\OneDriveSetup.exe'),
            (Join-Path -Path $env:WINDIR -ChildPath 'SysWOW64\OneDriveSetup.exe'),
            (Join-Path -Path $datosLocales -ChildPath 'OneDriveSetup.exe')
        )) {
            if (Test-Path -LiteralPath $candidato) { $exeDesinstalador = $candidato; break }
        }
    }

    $carpetas = @($carpetaUsuario, $datosLocales, $datosPrograma, $tempOneDrive) + $carpetasPrograma
    $procesos = @(Get-Process -Name 'OneDrive', 'FileCoAuth', 'OneDriveSetup', 'OneDriveStandaloneUpdater' -ErrorAction SilentlyContinue)
    $tareasOneDrive = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match '^OneDrive' })

    if ($script:EsDryRun) {
        if ($procesos.Count -gt 0) {
            Write-Log ("  [DryRun] Se detendrían los procesos: " + (($procesos | Select-Object -ExpandProperty Name -Unique) -join ', ') + '.') 'ACCION'
        }
        if ($exeDesinstalador) {
            Write-Log "  [DryRun] Se ejecutaría: `"$exeDesinstalador`" /uninstall" 'ACCION'
        } elseif (Test-Path -LiteralPath (Join-Path $env:WINDIR 'System32\OneDriveSetup.exe')) {
            Write-Log '  [DryRun] No hay UninstallString, pero existe System32\OneDriveSetup.exe para /uninstall.' 'ACCION'
        } else {
            Write-Log '  [DryRun] No se encontró OneDriveSetup.exe; solo se haría limpieza de restos.' 'AVISO'
        }
        foreach ($r in $carpetas) {
            if (-not (Test-Path -LiteralPath $r)) { continue }
            if (($r -ieq $carpetaUsuario) -and -not $borrarCarpetaUsuario) {
                Write-Log "  [DryRun] NO se eliminaría $r (contiene carpetas conocidas redirigidas)." 'AVISO'
                continue
            }
            $archivos = @(Get-ChildItem -LiteralPath $r -Recurse -Force -File -ErrorAction SilentlyContinue)
            $mb = 0.0
            if ($archivos.Count -gt 0) { $mb = (($archivos | Measure-Object -Property Length -Sum).Sum / 1MB) }
            Write-Log ("  [DryRun] Se eliminaría la carpeta {0} ({1} archivos, {2:N1} MB)." -f $r, $archivos.Count, $mb) 'ACCION'
        }
        foreach ($k in $clavesRegistro) {
            if (Test-Path -LiteralPath $k) { Write-Log "  [DryRun] Se eliminaría la clave de registro $k." 'ACCION' }
        }
        if ($null -ne (Get-ValorRegistro -Ruta $claveRun -Nombre 'OneDrive')) {
            Write-Log '  [DryRun] Se eliminaría el inicio automático de OneDrive (Run\OneDrive).' 'ACCION'
        }
        foreach ($n in $nombresEntorno) {
            if ($null -ne (Get-ValorRegistro -Ruta $claveEntorno -Nombre $n)) {
                Write-Log "  [DryRun] Se eliminaría la variable de entorno de usuario $n." 'ACCION'
            }
        }
        foreach ($t in $tareasOneDrive) {
            Write-Log "  [DryRun] Se eliminaría la tarea programada $($t.TaskName)." 'ACCION'
        }
        return
    }

    # 1) Detener procesos de OneDrive.
    if ($procesos.Count -gt 0) {
        Write-Log ("  Deteniendo procesos de OneDrive: " + (($procesos | Select-Object -ExpandProperty Name -Unique) -join ', ') + '.')
        $procesos | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }

    # 2) Desinstalador oficial.
    if ($exeDesinstalador) {
        Write-Log "  Ejecutando el desinstalador de OneDrive: `"$exeDesinstalador`" /uninstall"
        try {
            $proceso = Start-Process -FilePath $exeDesinstalador -ArgumentList '/uninstall' -Wait -PassThru -ErrorAction Stop
            Write-Log "  El desinstalador terminó con código $($proceso.ExitCode)." 'INFO'
        } catch {
            Write-Log "  No se pudo ejecutar el desinstalador: $($_.Exception.Message)" 'AVISO'
        }
        $limite = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $limite) {
            if (-not (Get-Process -Name 'OneDriveSetup' -ErrorAction SilentlyContinue)) { break }
            Start-Sleep -Milliseconds 500
        }
    } else {
        Write-Log '  No se encontró OneDriveSetup.exe; se continúa con la limpieza de restos.' 'AVISO'
    }

    # 3) Matar procesos que hayan quedado vivos.
    Get-Process -Name 'OneDrive', 'FileCoAuth', 'OneDriveStandaloneUpdater' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1

    # 4) Eliminar carpetas.
    foreach ($r in $carpetas) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        if (($r -ieq $carpetaUsuario) -and -not $borrarCarpetaUsuario) {
            Write-Log "  Se conserva $r porque contiene carpetas conocidas redirigidas." 'AVISO'
            continue
        }
        $archivos = @(Get-ChildItem -LiteralPath $r -Recurse -Force -File -ErrorAction SilentlyContinue)
        $mb = 0.0
        if ($archivos.Count -gt 0) { $mb = (($archivos | Measure-Object -Property Length -Sum).Sum / 1MB) }
        Write-Log ("  Eliminando {0} ({1} archivos, {2:N1} MB)..." -f $r, $archivos.Count, $mb)
        if ((Remove-CarpetaForzada -Ruta $r) -or (Remove-CarpetaForzada -Ruta $r -TomarPropiedad)) {
            Write-Log "    Eliminada: $r" 'OK'
        } else {
            Write-Log "    No se pudo eliminar por completo: $r" 'AVISO'
        }
    }

    # 5) Limpiar registro.
    foreach ($k in $clavesRegistro) {
        if (Test-Path -LiteralPath $k) {
            try {
                Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction Stop
                Write-Log "  Clave de registro eliminada: $k" 'OK'
            } catch {
                Write-Log "  No se pudo eliminar la clave de registro $k`: $($_.Exception.Message)" 'AVISO'
            }
        }
    }
    if ($null -ne (Get-ValorRegistro -Ruta $claveRun -Nombre 'OneDrive')) {
        Remove-ItemProperty -Path $claveRun -Name 'OneDrive' -Force -ErrorAction SilentlyContinue
        Write-Log '  Eliminado el inicio automático de OneDrive (Run\OneDrive).' 'OK'
    }
    foreach ($n in $nombresEntorno) {
        if ($null -ne (Get-ValorRegistro -Ruta $claveEntorno -Nombre $n)) {
            Remove-ItemProperty -Path $claveEntorno -Name $n -Force -ErrorAction SilentlyContinue
            Write-Log "  Eliminada la variable de entorno de usuario $n." 'OK'
        }
        Remove-Item -Path "Env:$n" -ErrorAction SilentlyContinue
    }

    # 6) Eliminar tareas programadas de OneDrive.
    foreach ($t in $tareasOneDrive) {
        try {
            $existe = Get-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction SilentlyContinue
            if (-not $existe) { continue }
            Unregister-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Confirm:$false -ErrorAction Stop
            Write-Log "  Tarea programada eliminada: $($t.TaskName)" 'OK'
        } catch {
            if ($_.Exception.Message -notmatch 'No se encontr|not found|No MSFT_ScheduledTask') {
                Write-Log "  No se pudo eliminar la tarea programada $($t.TaskName): $($_.Exception.Message)" 'AVISO'
            }
        }
    }

    # 7) Comprobación final.
    $restos = @()
    foreach ($r in $carpetas) {
        if (Test-Path -LiteralPath $r) { $restos += $r }
    }
    foreach ($k in $clavesRegistro) {
        if (Test-Path -LiteralPath $k) { $restos += $k }
    }
    if ($restos.Count -eq 0) {
        Write-Log '  OneDrive desinstalado y sin restos.' 'OK'
    } else {
        Write-Log ("  Quedan restos de OneDrive: " + ($restos -join '; ')) 'AVISO'
    }
    if (-not $borrarCarpetaUsuario) {
        Write-Log "  Recuerda que $carpetaUsuario se conservó porque contiene carpetas conocidas redirigidas." 'AVISO'
    }
}

function Remove-AccesosDirectosOneDrive {
    Write-Log 'Tarea: eliminar los accesos directos residuales creados por OneDrive (p. ej. "Acceso directo a Documentos (OneDrive - Personal)").'

    $carpetasARevisar = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($c in @(Get-CarpetasConocidas)) {
        if ($c.Ruta -and (Test-Path -LiteralPath $c.Ruta)) {
            [void]$carpetasARevisar.Add($c.Ruta)
        }
    }
    foreach ($sub in @('Desktop', 'Documents', 'Pictures', 'Music', 'Videos', 'Escritorio', 'Documentos', 'Imágenes', 'Música', 'Vídeos')) {
        $p = Join-Path -Path $env:USERPROFILE -ChildPath $sub
        if (Test-Path -LiteralPath $p) {
            [void]$carpetasARevisar.Add($p)
        }
    }

    $patron = '(?i)^(Acceso directo a |Shortcut to ).*\(OneDrive.*\.lnk$'
    $encontrados = @()
    foreach ($carpeta in $carpetasARevisar) {
        $items = Get-ChildItem -LiteralPath $carpeta -Filter '*.lnk' -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match $patron }
        foreach ($item in $items) {
            $encontrados += $item
        }
    }

    if ($encontrados.Count -eq 0) {
        Write-Log '  No se encontraron accesos directos residuales de OneDrive.' 'OK'
        return
    }

    $eliminados = 0
    foreach ($acceso in $encontrados) {
        if ($script:EsDryRun) {
            Write-Log "  [DryRun] Se eliminaría el acceso directo: $($acceso.FullName)" 'ACCION'
            continue
        }
        try {
            Remove-Item -LiteralPath $acceso.FullName -Force -ErrorAction Stop
            Write-Log "  Eliminado: $($acceso.FullName)" 'OK'
            $eliminados++
        } catch {
            Write-Log "  No se pudo eliminar $($acceso.FullName): $($_.Exception.Message)" 'AVISO'
        }
    }

    if (-not $script:EsDryRun) {
        Write-Log "  Accesos directos de OneDrive eliminados: $eliminados de $($encontrados.Count)." 'OK'
    }
}

function Get-PerfilesLocales {
    <#
        Devuelve las carpetas de perfil locales (C:\Users\*) sin depender del
        nombre del usuario que ejecuta el script. Omite las uniones de Windows
        (All Users, Default User, etc.).
    #>
    $perfiles = @()
    $raizUsuarios = Join-Path -Path $env:SystemDrive -ChildPath 'Users'
    if (Test-Path -LiteralPath $raizUsuarios) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $raizUsuarios -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $perfiles += $dir.FullName
        }
    }
    if ($env:USERPROFILE -and ($perfiles -notcontains $env:USERPROFILE)) {
        $perfiles += $env:USERPROFILE
    }
    return $perfiles
}

function Get-DatosCarpeta {
    param([Parameter(Mandatory)][string]$Ruta)
    if (-not (Test-Path -LiteralPath $Ruta)) { return $null }
    $archivos = @(Get-ChildItem -LiteralPath $Ruta -Recurse -Force -File -ErrorAction SilentlyContinue)
    $mb = 0.0
    if ($archivos.Count -gt 0) {
        $mb = (($archivos | Measure-Object -Property Length -Sum).Sum / 1MB)
    }
    return [pscustomobject]@{
        Archivos = $archivos.Count
        MB       = $mb
    }
}

function Get-EdgeSetupExe {
    param([Parameter(Mandatory)][string]$CarpetaAplicacion)
    $versiones = @(Get-ChildItem -LiteralPath $CarpetaAplicacion -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^\d+\.' } |
        Sort-Object -Property Name -Descending)
    foreach ($version in $versiones) {
        $setup = Join-Path -Path $version.FullName -ChildPath 'Installer\setup.exe'
        if (Test-Path -LiteralPath $setup) { return $setup }
    }
    return $null
}

function Get-TareasEdge {
    $resultado = @()
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        $esEdge = ($t.TaskName -match '^(MicrosoftEdgeUpdateTask|PlatformExperiencesHelper)')
        if (-not $esEdge) {
            foreach ($accion in @($t.Actions)) {
                try {
                    if ([string]$accion.Execute -match '(?i)\\Microsoft\\(Edge|EdgeCore|EdgeUpdate|EdgeWebView)\\') {
                        $esEdge = $true
                        break
                    }
                } catch { }
            }
        }
        if ($esEdge) { $resultado += $t }
    }
    return $resultado
}

function Get-PaquetesEdgeAppx {
    $todos = @()
    if (Test-EsAdministrador) {
        try { $todos = @(Get-AppxPackage -AllUsers -ErrorAction Stop) } catch { $todos = @() }
    }
    if ($todos.Count -eq 0) {
        try { $todos = @(Get-AppxPackage -ErrorAction Stop) } catch { $todos = @() }
    }
    return @($todos |
        Where-Object { $_.Name -match '^Microsoft\.MicrosoftEdge\.Stable' -or $_.Name -eq 'Microsoft.MicrosoftEdge' } |
        Sort-Object -Property PackageFullName -Unique)
}

function Get-AccesosDirectosEdge {
    $zonas = @(
        (Join-Path -Path $env:PUBLIC -ChildPath 'Desktop'),
        (Join-Path -Path $env:ProgramData -ChildPath 'Microsoft\Windows\Start Menu\Programs')
    )
    foreach ($perfil in @(Get-PerfilesLocales)) {
        $zonas += Join-Path -Path $perfil -ChildPath 'Desktop'
        $zonas += Join-Path -Path $perfil -ChildPath 'AppData\Roaming\Microsoft\Windows\Start Menu'
        $zonas += Join-Path -Path $perfil -ChildPath 'AppData\Roaming\Microsoft\Internet Explorer\Quick Launch'
    }

    $wsh = $null
    try { $wsh = New-Object -ComObject WScript.Shell } catch { $wsh = $null }
    $resultado = @()
    foreach ($zona in @($zonas | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $zona)) { continue }
        foreach ($lnk in @(Get-ChildItem -LiteralPath $zona -Recurse -Filter '*.lnk' -Force -File -ErrorAction SilentlyContinue)) {
            $esEdge = ($lnk.Name -match '^Microsoft Edge.*\.lnk$')
            if (-not $esEdge -and $wsh) {
                try {
                    $acceso = $wsh.CreateShortcut($lnk.FullName)
                    if ([string]$acceso.TargetPath -match '(?i)\\Microsoft\\(Edge|EdgeCore|EdgeWebView)\\msedge') {
                        $esEdge = $true
                    }
                } catch { }
            }
            if ($esEdge) { $resultado += $lnk.FullName }
        }
    }
    if ($wsh) {
        try { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($wsh) } catch { }
    }
    return $resultado
}

function Register-EliminacionAlReiniciar {
    param([Parameter(Mandatory)][string]$Ruta)
    try {
        if (-not ('PrepararWindows11.Nativo' -as [type])) {
            Add-Type -Namespace 'PrepararWindows11' -Name 'Nativo' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
public static extern bool MoveFileEx(string lpExistingFileName, string lpNewFileName, int dwFlags);
'@
        }
        $rutaCompleta = [IO.Path]::GetFullPath($Ruta)
        return [PrepararWindows11.Nativo]::MoveFileEx($rutaCompleta, $null, 4)
    } catch {
        return $false
    }
}

function Remove-ServicioEdge {
    param([Parameter(Mandatory)][string]$Nombre)
    $servicio = Get-Service -Name $Nombre -ErrorAction SilentlyContinue
    if (-not $servicio) { return }
    try {
        if ($servicio.Status -ne 'Stopped') {
            Stop-Service -Name $Nombre -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 500
        }
    } catch { }
    $eapPrev = $ErrorActionPreference
    try { $ErrorActionPreference = 'Continue'; & sc.exe delete $Nombre 2>$null | Out-Null } finally { $ErrorActionPreference = $eapPrev }
    if ($LASTEXITCODE -eq 0) {
        Write-Log "  Servicio eliminado: $Nombre." 'OK'
    } elseif ($LASTEXITCODE -eq 1060) {
        Write-Log "  El servicio $Nombre ya no existe." 'INFO'
    } else {
        Write-Log "  No se pudo eliminar el servicio $Nombre (código $LASTEXITCODE)." 'AVISO'
    }
}

function Remove-RegistroEdgeUpdateConservandoWebView2 {
    # Quita los restos de Edge Update y de los productos de Edge/Copilot, pero
    # conserva el registro de WebView2 Runtime para que las aplicaciones sigan
    # encontrándolo aunque ya no esté el actualizador.
    $guidWebView = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    foreach ($base in @(
        'HKLM:\SOFTWARE\Microsoft\EdgeUpdate',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate',
        'HKCU:\Software\Microsoft\EdgeUpdate'
    )) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        $claveBase = Get-Item -LiteralPath $base
        foreach ($valor in @($claveBase.GetValueNames())) {
            Remove-ItemProperty -LiteralPath $base -Name $valor -Force -ErrorAction SilentlyContinue
        }
        foreach ($sub in @(Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
            if ($sub.PSChildName -notin @('Clients', 'ClientState', 'ClientStateMedium')) {
                Remove-Item -LiteralPath $sub.PSPath -Recurse -Force -ErrorAction SilentlyContinue
                continue
            }
            foreach ($hijo in @(Get-ChildItem -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue)) {
                if ($hijo.PSChildName -ne $guidWebView) {
                    Remove-Item -LiteralPath $hijo.PSPath -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            if (@(Get-ChildItem -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue).Count -eq 0) {
                Remove-Item -LiteralPath $sub.PSPath -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        if (@(Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue).Count -eq 0) {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Enable-PoliticaRegionalEdge {
    <#
        En Windows 11, la posibilidad de desinstalar Edge depende de una
        política regional (DMA de la UE). En el resto de regiones está
        deshabilitada. Este equipo está fuera de la UE, así que se habilita
        únicamente la entrada "Edge is uninstallable." del archivo
        IntegratedServicesRegionPolicySet.json para que el desinstalador
        oficial pueda funcionar. Se hace copia de seguridad y se restauran
        los permisos originales del archivo.
    #>
    $archivo = Join-Path -Path $env:WINDIR -ChildPath 'System32\IntegratedServicesRegionPolicySet.json'
    $comentario = 'Edge is uninstallable.'
    if (-not (Test-Path -LiteralPath $archivo)) {
        Write-Log '  No existe IntegratedServicesRegionPolicySet.json; se continuará sin habilitar la desinstalación regional de Edge.' 'AVISO'
        return
    }

    $contenido = [IO.File]::ReadAllText($archivo)
    $patron = '(?s)("' + [regex]::Escape($comentario) + '".*?"defaultState"\s*:\s*")(disabled|enabled)(")'
    $coincidencia = [regex]::Match($contenido, $patron)
    if (-not $coincidencia.Success) {
        Write-Log "  No se encontró la política regional '$comentario'; se continuará sin ella." 'AVISO'
        return
    }
    if ($coincidencia.Groups[2].Value -eq 'enabled') {
        Write-Log "  La política regional de Windows ya permite desinstalar Edge ($comentario)." 'OK'
        return
    }

    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se habilitaría en $archivo la política regional '$comentario' (defaultState: disabled -> enabled) para permitir la desinstalación de Edge fuera de la UE." 'ACCION'
        return
    }

    $sddlOriginal = $null
    $propietarioOriginal = $null
    try {
        $aclOriginal = Get-Acl -LiteralPath $archivo
        $sddlOriginal = $aclOriginal.Sddl
        try {
            $propietarioOriginal = $aclOriginal.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        } catch {
            $propietarioOriginal = $null
        }

        $carpetaBackup = Join-Path -Path $env:ProgramData -ChildPath 'Preparar-Windows11\Backups'
        if (-not (Test-Path -LiteralPath $carpetaBackup)) {
            New-Item -Path $carpetaBackup -ItemType Directory -Force | Out-Null
        }
        $archivoBackup = Join-Path -Path $carpetaBackup -ChildPath ('IntegratedServicesRegionPolicySet.{0}.json.bak' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Copy-Item -LiteralPath $archivo -Destination $archivoBackup -Force
        Write-Log "  Copia de seguridad de la política regional: $archivoBackup"

        & (Join-Path $env:WINDIR 'System32\takeown.exe') /f $archivo /a | Out-Null
        & (Join-Path $env:WINDIR 'System32\icacls.exe') $archivo /grant '*S-1-5-32-544:(F)' | Out-Null

        $expresion = New-Object System.Text.RegularExpressions.Regex -ArgumentList $patron
        $nuevo = $expresion.Replace($contenido, '${1}enabled${3}', 1)
        try {
            $null = $nuevo | ConvertFrom-Json
        } catch {
            throw "El JSON resultante no es válido: $($_.Exception.Message)"
        }
        [IO.File]::WriteAllText($archivo, $nuevo, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
        Write-Log "  Política regional habilitada: '$comentario' = enabled." 'OK'
    } catch {
        Write-Log "  No se pudo habilitar la política regional de Edge: $($_.Exception.Message)" 'AVISO'
    } finally {
        $errorActionAnterior = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            if ($propietarioOriginal) {
                # Devolver primero el propietario original (TrustedInstaller) usando su SID,
                # mientras Administradores todavía conserva el control total sobre el archivo.
                & (Join-Path $env:WINDIR 'System32\icacls.exe') $archivo /setowner "*$propietarioOriginal" 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    Write-Log "  No se pudo restaurar el propietario original de $archivo (queda a nombre de Administradores)." 'AVISO'
                }
            }
            if ($sddlOriginal) {
                try {
                    $soloDacl = New-Object System.Security.AccessControl.FileSecurity
                    $soloDacl.SetSecurityDescriptorSddlForm($sddlOriginal, [System.Security.AccessControl.AccessControlSections]::Access)
                    Set-Acl -LiteralPath $archivo -AclObject $soloDacl
                } catch {
                    Write-Log "  No se pudieron restaurar los permisos originales de $archivo`: $($_.Exception.Message)" 'AVISO'
                }
            }
        } finally {
            $ErrorActionPreference = $errorActionAnterior
        }
    }
}

function Set-BloqueoReinstalacionEdge {
    $rutasPolitica = @(
        'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate',
        'HKLM:\SOFTWARE\WOW6432Node\Policies\Microsoft\EdgeUpdate'
    )
    $valores = [ordered]@{
        'InstallDefault'                                  = 0
        'UpdateDefault'                                   = 0
        'Install{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}'   = 0
        'Update{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}'    = 0
        'Install{F3C4FE00-EFD5-403B-9569-398A20F1BA4A}'   = 0
        'Update{F3C4FE00-EFD5-403B-9569-398A20F1BA4A}'    = 0
    }
    if ($script:QuitarWebView2) {
        $valores['Install{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'] = 0
        $valores['Update{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}']  = 0
    }
    $rutasBloqueo = @(
        'HKLM:\SOFTWARE\Microsoft\EdgeUpdate',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate'
    )

    Write-Log '  Aplicando bloqueo para impedir que Edge se vuelva a instalar mediante actualizaciones...'
    if ($script:EsDryRun) {
        $resumen = @($valores.Keys | ForEach-Object { "$_ = 0" }) -join ', '
        Write-Log "    [DryRun] Se crearían las directivas de Edge Update en $($rutasPolitica -join ' y '): $resumen." 'ACCION'
        Write-Log "    [DryRun] Se establecería DoNotUpdateToEdgeWithChromium = 1 en $($rutasBloqueo -join ' y ') (bloqueo oficial de entrega de Edge por Windows Update)." 'ACCION'
        return
    }

    foreach ($ruta in $rutasPolitica) {
        try {
            if (-not (Test-Path -LiteralPath $ruta)) { New-Item -Path $ruta -Force | Out-Null }
            foreach ($nombre in $valores.Keys) {
                New-ItemProperty -Path $ruta -Name $nombre -Value $valores[$nombre] -PropertyType DWord -Force | Out-Null
            }
        } catch {
            Write-Log "    No se pudieron escribir las directivas de Edge Update en $ruta`: $($_.Exception.Message)" 'AVISO'
        }
    }
    foreach ($ruta in $rutasBloqueo) {
        try {
            if (-not (Test-Path -LiteralPath $ruta)) { New-Item -Path $ruta -Force | Out-Null }
            New-ItemProperty -Path $ruta -Name 'DoNotUpdateToEdgeWithChromium' -Value 1 -PropertyType DWord -Force | Out-Null
        } catch {
            Write-Log "    No se pudo escribir DoNotUpdateToEdgeWithChromium en $ruta`: $($_.Exception.Message)" 'AVISO'
        }
    }
    Write-Log '  Bloqueo de reinstalación de Edge aplicado (políticas de Edge Update + DoNotUpdateToEdgeWithChromium).' 'OK'
}

function Uninstall-Edge {
    <#
        Elimina Microsoft Edge por completo y bloquea su reinstalación:
          - Habilita la política regional que permite desinstalar Edge fuera de la UE.
          - Detiene procesos y servicios de Edge, Edge Update y WebView2.
          - Ejecuta los desinstaladores oficiales de Edge y, con -RemoveWebView2,
            también el de WebView2 Runtime.
          - Elimina Edge, EdgeCore, Edge Update, accesos directos, tareas
            programadas, datos de todos los perfiles locales, Appx y registro.
          - Aplica las directivas de Edge Update y DoNotUpdateToEdgeWithChromium
            para bloquear reinstalaciones automáticas.

        Por defecto conserva WebView2 Runtime porque Windows Search, Widgets,
        SupportAssist y otras aplicaciones lo usan. Con -RemoveWebView2 se
        elimina también.

        No depende del nombre del usuario: usa variables de entorno y recorre
        todos los perfiles locales de C:\Users.
    #>
    $pf = $env:ProgramFiles
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    $basesMicrosoft = @()
    if ($pf86) { $basesMicrosoft += (Join-Path -Path $pf86 -ChildPath 'Microsoft') }
    $basesMicrosoft += (Join-Path -Path $pf -ChildPath 'Microsoft')
    $basesMicrosoft = @($basesMicrosoft | Select-Object -Unique)

    $carpetasEdge = @()
    foreach ($base in $basesMicrosoft) {
        $carpetasEdge += (Join-Path -Path $base -ChildPath 'Edge')
        $carpetasEdge += (Join-Path -Path $base -ChildPath 'EdgeCore')
        $carpetasEdge += (Join-Path -Path $base -ChildPath 'EdgeUpdate')
        if ($script:QuitarWebView2) {
            $carpetasEdge += (Join-Path -Path $base -ChildPath 'EdgeWebView')
        }
    }
    $carpetasEdge += (Join-Path -Path $env:ProgramData -ChildPath 'Microsoft\EdgeUpdate')
    $carpetasEdge = @($carpetasEdge | Select-Object -Unique)

    $hayWebView = $false
    foreach ($base in $basesMicrosoft) {
        if (Test-Path -LiteralPath (Join-Path -Path $base -ChildPath 'EdgeWebView')) { $hayWebView = $true }
    }

    $datosUsuario = @()
    foreach ($perfil in @(Get-PerfilesLocales)) {
        foreach ($relativa in @(
            'AppData\Local\Microsoft\Edge',
            'AppData\Local\Microsoft\EdgeUpdate',
            'AppData\Local\Microsoft\Edge User Data',
            'AppData\Roaming\Microsoft\Edge'
        )) {
            $datosUsuario += (Join-Path -Path $perfil -ChildPath $relativa)
        }
        if ($script:QuitarWebView2) {
            $datosUsuario += (Join-Path -Path $perfil -ChildPath 'AppData\Local\Microsoft\EdgeWebView')
        }
        $carpetaPaquetes = Join-Path -Path $perfil -ChildPath 'AppData\Local\Packages'
        if (Test-Path -LiteralPath $carpetaPaquetes) {
            foreach ($paquete in @(Get-ChildItem -LiteralPath $carpetaPaquetes -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^Microsoft\.MicrosoftEdge\.Stable_' })) {
                $datosUsuario += $paquete.FullName
            }
        }
    }
    $datosUsuario = @($datosUsuario | Select-Object -Unique)

    $carpetasExistentes = @()
    foreach ($carpeta in $carpetasEdge) {
        $datos = Get-DatosCarpeta -Ruta $carpeta
        if ($datos) {
            $carpetasExistentes += [pscustomobject]@{ Ruta = $carpeta; Datos = $datos }
        }
    }
    $datosExistentes = @()
    foreach ($carpeta in $datosUsuario) {
        $datos = Get-DatosCarpeta -Ruta $carpeta
        if ($datos) {
            $datosExistentes += [pscustomobject]@{ Ruta = $carpeta; Datos = $datos }
        }
    }

    $clavesRegistro = @(
        'HKLM:\SOFTWARE\Microsoft\Edge',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Edge',
        'HKLM:\SOFTWARE\Microsoft\EdgeUpdateDev',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdateDev',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge Update',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge Update',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
        'HKLM:\SOFTWARE\Clients\StartMenuInternet\Microsoft Edge',
        'HKLM:\SOFTWARE\WOW6432Node\Clients\StartMenuInternet\Microsoft Edge',
        'HKLM:\SOFTWARE\Classes\MSEdgeHTM',
        'HKLM:\SOFTWARE\Classes\MSEdgeMHT',
        'HKLM:\SOFTWARE\Classes\MSEdgePDF',
        'HKCU:\Software\Microsoft\Edge',
        'HKCU:\Software\Classes\MSEdgeHTM',
        'HKCU:\Software\Classes\MSEdgeMHT',
        'HKCU:\Software\Classes\MSEdgePDF',
        'Registry::HKEY_CLASSES_ROOT\MSEdgeHTM',
        'Registry::HKEY_CLASSES_ROOT\MSEdgeMHT',
        'Registry::HKEY_CLASSES_ROOT\MSEdgePDF'
    )
    if ($script:QuitarWebView2) {
        $clavesRegistro += @(
            'HKLM:\SOFTWARE\Microsoft\EdgeUpdate',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate',
            'HKCU:\Software\Microsoft\EdgeUpdate',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft EdgeWebView',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft EdgeWebView'
        )
    } else {
        $guiasQuitar = @(
            '{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}',
            '{F3C4FE00-EFD5-403B-9569-398A20F1BA4A}',
            '{C50565E9-CCCF-44B4-BA15-5AC5C6569197}'
        )
        foreach ($baseEU in @(
            'HKLM:\SOFTWARE\Microsoft\EdgeUpdate',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate',
            'HKCU:\Software\Microsoft\EdgeUpdate'
        )) {
            foreach ($sub in @('Clients', 'ClientState', 'ClientStateMedium')) {
                foreach ($guia in $guiasQuitar) {
                    $clavesRegistro += (Join-Path -Path $baseEU -ChildPath "$sub\$guia")
                }
            }
        }
    }
    $clavesRegistro = @($clavesRegistro | Select-Object -Unique)
    $clavesExistentes = @($clavesRegistro | Where-Object { Test-Path -LiteralPath $_ })

    $clavesRun = @(
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
    )
    $valoresRun = @()
    foreach ($rutaRun in $clavesRun) {
        if (-not (Test-Path -LiteralPath $rutaRun)) { continue }
        $claveRun = Get-Item -LiteralPath $rutaRun
        foreach ($nombre in @($claveRun.GetValueNames())) {
            $valor = [string]$claveRun.GetValue($nombre)
            if ($nombre -match '^MicrosoftEdgeAutoLaunch_' -or $valor -match '(?i)\\Microsoft\\(Edge|EdgeCore)\\msedge') {
                $valoresRun += [pscustomobject]@{ Ruta = $rutaRun; Nombre = $nombre }
            }
        }
    }

    $appsRegistradas = @()
    foreach ($rutaApps in @('HKLM:\SOFTWARE\RegisteredApplications', 'HKCU:\SOFTWARE\RegisteredApplications')) {
        if ($null -ne (Get-ValorRegistro -Ruta $rutaApps -Nombre 'Microsoft Edge')) {
            $appsRegistradas += $rutaApps
        }
    }

    $nombresProcesos = @(
        'msedge', 'msedge_proxy', 'msedgewebview2',
        'MicrosoftEdgeUpdate', 'MicrosoftEdgeUpdateCore',
        'MicrosoftEdgeElevationService', 'elevation_service',
        'platform_experiences_helper', 'copilotapp', 'mscopilot', 'CopilotUpdate'
    )
    $procesos = @(Get-Process -Name $nombresProcesos -ErrorAction SilentlyContinue)
    $resumenProcesos = @($procesos | Group-Object -Property Name | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', '

    $nombresServicios = @('edgeupdate', 'edgeupdatem', 'MicrosoftEdgeElevationService')
    $servicios = @(Get-Service -Name $nombresServicios -ErrorAction SilentlyContinue)
    $tareas = @(Get-TareasEdge)
    $accesos = @(Get-AccesosDirectosEdge)
    $paquetesEdge = @(Get-PaquetesEdgeAppx)

    $setupEdge = $null
    $setupWebView = $null
    foreach ($base in $basesMicrosoft) {
        if (-not $setupEdge) {
            $setupEdge = Get-EdgeSetupExe -CarpetaAplicacion (Join-Path -Path $base -ChildPath 'Edge\Application')
        }
        if (-not $setupWebView) {
            $setupWebView = Get-EdgeSetupExe -CarpetaAplicacion (Join-Path -Path $base -ChildPath 'EdgeWebView\Application')
        }
    }

    $hayEdge = ($carpetasExistentes.Count -gt 0) -or ($datosExistentes.Count -gt 0) -or
        ($clavesExistentes.Count -gt 0) -or ($valoresRun.Count -gt 0) -or ($appsRegistradas.Count -gt 0) -or
        ($procesos.Count -gt 0) -or ($servicios.Count -gt 0) -or ($tareas.Count -gt 0) -or
        ($accesos.Count -gt 0) -or ($paquetesEdge.Count -gt 0) -or [bool]$setupEdge

    Write-Log 'Tarea: eliminar Microsoft Edge por completo y bloquear su reinstalación.'
    if ($hayEdge) {
        Enable-PoliticaRegionalEdge
    }

    $argumentosEdge = @('--uninstall', '--msedge', '--channel=stable', '--system-level', '--verbose-logging', '--force-uninstall')
    $argumentosWebView = @('--uninstall', '--msedgewebview', '--system-level', '--verbose-logging', '--force-uninstall')

    if ($script:EsDryRun) {
        if (-not $hayEdge) {
            Write-Log '  Microsoft Edge no está instalado; no hay archivos, registro ni paquetes que eliminar.' 'OK'
        } else {
            Write-Log '  [DryRun] Se eliminarían los componentes de Microsoft Edge:' 'ACCION'
            if ($procesos.Count -gt 0) {
                Write-Log "    - Procesos que se detendrían: $resumenProcesos." 'ACCION'
            }
            if ($servicios.Count -gt 0) {
                Write-Log ("    - Servicios que se detendrían y eliminarían: " + (($servicios | ForEach-Object { $_.Name }) -join ', ') + '.') 'ACCION'
            }
            foreach ($t in $tareas) {
                Write-Log "    - Tarea programada que se eliminaría: $($t.TaskPath)$($t.TaskName)." 'ACCION'
            }
            if ($setupEdge) {
                Write-Log "    - Se ejecutaría el desinstalador oficial de Edge: `"$setupEdge`" $($argumentosEdge -join ' ')." 'ACCION'
            } else {
                Write-Log '    - No se encontró el desinstalador oficial de Edge; se eliminarían los archivos directamente.' 'ACCION'
            }
            if ($script:QuitarWebView2) {
                if ($setupWebView) {
                    Write-Log "    - Se ejecutaría el desinstalador oficial de WebView2: `"$setupWebView`" $($argumentosWebView -join ' ')." 'ACCION'
                } elseif ($hayWebView) {
                    Write-Log '    - No se encontró el desinstalador oficial de WebView2; se eliminarían los archivos directamente.' 'ACCION'
                }
            }
            foreach ($paquete in $paquetesEdge) {
                Write-Log "    - Paquete Appx que se eliminaría: $($paquete.PackageFullName)." 'ACCION'
            }
            foreach ($elemento in $carpetasExistentes) {
                Write-Log ("    - Carpeta que se eliminaría: {0} ({1} archivos, {2:N1} MB)." -f $elemento.Ruta, $elemento.Datos.Archivos, $elemento.Datos.MB) 'ACCION'
            }
            foreach ($elemento in $datosExistentes) {
                Write-Log ("    - Datos de usuario que se eliminarían: {0} ({1} archivos, {2:N1} MB)." -f $elemento.Ruta, $elemento.Datos.Archivos, $elemento.Datos.MB) 'ACCION'
            }
            foreach ($acceso in $accesos) {
                Write-Log "    - Acceso directo que se eliminaría: $acceso." 'ACCION'
            }
            foreach ($clave in $clavesExistentes) {
                Write-Log "    - Clave de registro que se eliminaría: $clave." 'ACCION'
            }
            if (-not $script:QuitarWebView2) {
                Write-Log '    - Se limpiarían los registros de Edge Update (Clientes/Estado de Edge, Edge Update y Copilot), conservando el registro de WebView2 Runtime.' 'ACCION'
            }
            foreach ($rutaApps in $appsRegistradas) {
                Write-Log "    - Se quitaría el valor 'Microsoft Edge' de $rutaApps." 'ACCION'
            }
            foreach ($valorRun in $valoresRun) {
                Write-Log "    - Se eliminaría el inicio automático $($valorRun.Ruta)\$($valorRun.Nombre)." 'ACCION'
            }
        }
        Set-BloqueoReinstalacionEdge
        if (-not $script:QuitarWebView2 -and $hayWebView) {
            Write-Log '  Se conserva Microsoft Edge WebView2 Runtime porque lo usan Windows Search, Widgets, SupportAssist y otras aplicaciones. Usa -RemoveWebView2 si también quieres eliminarlo.' 'INFO'
        }
        return
    }

    # 1) Detener procesos que puedan bloquear archivos (Edge, WebView2 y Copilot).
    if ($procesos.Count -gt 0) {
        Write-Log "  Deteniendo procesos de Edge/WebView2/Copilot: $resumenProcesos."
        foreach ($nombre in $nombresProcesos) {
            Get-Process -Name $nombre -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Seconds 2
    }

    # Los servicios de Edge no se detienen todavía para no interferir con los
    # desinstaladores oficiales; se detienen y eliminan en el paso 5.

    # 2) Desinstalador oficial de Edge.
    if ($setupEdge) {
        Write-Log "  Ejecutando el desinstalador oficial de Edge: `"$setupEdge`" $($argumentosEdge -join ' ')"
        try {
            $proceso = Start-Process -FilePath $setupEdge -ArgumentList $argumentosEdge -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
            if ($proceso.ExitCode -eq 0) {
                Write-Log '    El desinstalador de Edge terminó con código 0.' 'OK'
            } elseif ($proceso.ExitCode -eq 532) {
                Write-Log '    El desinstalador de Edge indica que hace falta reiniciar (código 532); se continuará con la limpieza forzada.' 'AVISO'
            } else {
                Write-Log "    El desinstalador de Edge terminó con código $($proceso.ExitCode); se continuará con la limpieza forzada." 'AVISO'
            }
        } catch {
            Write-Log "    No se pudo ejecutar el desinstalador de Edge: $($_.Exception.Message)" 'AVISO'
        }
        Start-Sleep -Seconds 3
    } elseif ($hayEdge) {
        Write-Log '  No se encontró el desinstalador oficial de Edge; se eliminarán los archivos directamente.' 'AVISO'
    }

    # 3) Desinstalador oficial de WebView2 (solo con -RemoveWebView2).
    if ($script:QuitarWebView2 -and $hayWebView) {
        if ($setupWebView) {
            Write-Log "  Ejecutando el desinstalador oficial de WebView2: `"$setupWebView`" $($argumentosWebView -join ' ')"
            try {
                $proceso = Start-Process -FilePath $setupWebView -ArgumentList $argumentosWebView -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
                if ($proceso.ExitCode -eq 0) {
                    Write-Log '    El desinstalador de WebView2 terminó con código 0.' 'OK'
                } elseif ($proceso.ExitCode -eq 532) {
                    Write-Log '    El desinstalador de WebView2 indica que hace falta reiniciar (código 532); se continuará con la limpieza forzada.' 'AVISO'
                } else {
                    Write-Log "    El desinstalador de WebView2 terminó con código $($proceso.ExitCode); se continuará con la limpieza forzada." 'AVISO'
                }
            } catch {
                Write-Log "    No se pudo ejecutar el desinstalador de WebView2: $($_.Exception.Message)" 'AVISO'
            }
            Start-Sleep -Seconds 3
        } else {
            Write-Log '  No se encontró el desinstalador oficial de WebView2; se eliminarán los archivos directamente.' 'AVISO'
        }
    }

    # 4) Detener procesos que hayan quedado vivos tras los desinstaladores.
    foreach ($nombre in $nombresProcesos) {
        Get-Process -Name $nombre -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 2

    # 5) Detener y eliminar los servicios de Edge.
    foreach ($nombre in $nombresServicios) {
        Remove-ServicioEdge -Nombre $nombre
    }

    # 6) Quitar paquetes Appx y aprovisionados de Edge.
    foreach ($paquete in @(Get-PaquetesEdgeAppx)) {
        try {
            Remove-AppxPackage -Package $paquete.PackageFullName -AllUsers -ErrorAction Stop
            Write-Log "  Paquete de Edge eliminado: $($paquete.PackageFullName)." 'OK'
        } catch {
            try {
                Remove-AppxPackage -Package $paquete.PackageFullName -ErrorAction Stop
                Write-Log "  Paquete de Edge eliminado para el usuario actual: $($paquete.PackageFullName)." 'OK'
            } catch {
                Write-Log "  No se pudo eliminar el paquete de Edge $($paquete.PackageFullName): $($_.Exception.Message)" 'AVISO'
            }
        }
    }
    if (Test-EsAdministrador) {
        try {
            $provisionados = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop |
                Where-Object { $_.DisplayName -match '^Microsoft\.MicrosoftEdge(\.Stable)?$' })
            foreach ($provisionado in $provisionados) {
                Remove-AppxProvisionedPackage -Online -PackageName $provisionado.PackageName -ErrorAction Stop | Out-Null
                Write-Log "  Paquete aprovisionado de Edge eliminado: $($provisionado.DisplayName)." 'OK'
            }
        } catch {
            Write-Log "  No se pudieron limpiar los paquetes aprovisionados de Edge: $($_.Exception.Message)" 'AVISO'
        }
    }

    # 7) Eliminar carpetas de programa y datos de todos los perfiles locales.
    $rutasAEliminar = @($carpetasEdge) + @($datosUsuario)
    foreach ($ruta in $rutasAEliminar) {
        if (-not (Test-Path -LiteralPath $ruta)) { continue }
        $datos = Get-DatosCarpeta -Ruta $ruta
        Write-Log ("  Eliminando {0} ({1} archivos, {2:N1} MB)..." -f $ruta, $datos.Archivos, $datos.MB)
        if (Remove-CarpetaForzada -Ruta $ruta -TomarPropiedad) {
            Write-Log "    Eliminada: $ruta" 'OK'
            continue
        }
        Write-Log "    No se pudo eliminar por completo: $ruta" 'AVISO'
        if (Test-Path -LiteralPath $ruta) {
            # Programar los archivos bloqueados para que Windows los borre al reiniciar.
            $programados = 0
            foreach ($archivo in @(Get-ChildItem -LiteralPath $ruta -Recurse -Force -File -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)) {
                if (Register-EliminacionAlReiniciar -Ruta $archivo.FullName) { $programados++ }
            }
            $carpetasRestantes = @(Get-ChildItem -LiteralPath $ruta -Recurse -Force -Directory -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)
            $carpetasRestantes += @(Get-Item -LiteralPath $ruta -Force)
            foreach ($carpetaRestante in $carpetasRestantes) {
                [void](Register-EliminacionAlReiniciar -Ruta $carpetaRestante.FullName)
            }
            if ($programados -gt 0) {
                Write-Log "    Se programaron $programados archivos restantes para eliminarse al reiniciar Windows." 'AVISO'
            }
        }
    }

    # 8) Quitar accesos directos de Edge (todos los perfiles, escritorio público y menú Inicio).
    foreach ($acceso in @(Get-AccesosDirectosEdge)) {
        try {
            Remove-Item -LiteralPath $acceso -Force -ErrorAction Stop
            Write-Log "  Acceso directo eliminado: $acceso" 'OK'
        } catch {
            Write-Log "  No se pudo eliminar el acceso directo $acceso`: $($_.Exception.Message)" 'AVISO'
        }
    }

    # 9) Limpiar registro de Edge.
    foreach ($clave in $clavesRegistro) {
        if (-not (Test-Path -LiteralPath $clave)) { continue }
        try {
            Remove-Item -LiteralPath $clave -Recurse -Force -ErrorAction Stop
            Write-Log "  Clave de registro eliminada: $clave" 'OK'
        } catch {
            Write-Log "  No se pudo eliminar la clave de registro $clave`: $($_.Exception.Message)" 'AVISO'
        }
    }
    if (-not $script:QuitarWebView2) {
        Remove-RegistroEdgeUpdateConservandoWebView2
    }
    foreach ($rutaApps in @('HKLM:\SOFTWARE\RegisteredApplications', 'HKCU:\SOFTWARE\RegisteredApplications')) {
        if ($null -ne (Get-ValorRegistro -Ruta $rutaApps -Nombre 'Microsoft Edge')) {
            Remove-ItemProperty -Path $rutaApps -Name 'Microsoft Edge' -Force -ErrorAction SilentlyContinue
            Write-Log "  Valor 'Microsoft Edge' eliminado de $rutaApps." 'OK'
        }
    }
    foreach ($rutaRun in $clavesRun) {
        if (-not (Test-Path -LiteralPath $rutaRun)) { continue }
        $claveRun = Get-Item -LiteralPath $rutaRun
        foreach ($nombre in @($claveRun.GetValueNames())) {
            $valor = [string]$claveRun.GetValue($nombre)
            if ($nombre -match '^MicrosoftEdgeAutoLaunch_' -or $valor -match '(?i)\\Microsoft\\(Edge|EdgeCore)\\msedge') {
                Remove-ItemProperty -Path $rutaRun -Name $nombre -Force -ErrorAction SilentlyContinue
                Write-Log "  Inicio automático de Edge eliminado: $rutaRun\$nombre." 'OK'
            }
        }
    }

    # 10) Eliminar tareas programadas de Edge.
    foreach ($tarea in @(Get-TareasEdge)) {
        try {
            Unregister-ScheduledTask -TaskName $tarea.TaskName -TaskPath $tarea.TaskPath -Confirm:$false -ErrorAction Stop
            Write-Log "  Tarea programada eliminada: $($tarea.TaskPath)$($tarea.TaskName)" 'OK'
        } catch {
            Write-Log "  No se pudo eliminar la tarea programada $($tarea.TaskName): $($_.Exception.Message)" 'AVISO'
        }
    }

    # 11) Bloquear reinstalaciones automáticas de Edge.
    Set-BloqueoReinstalacionEdge

    # 12) Comprobación final.
    $restos = @()
    foreach ($ruta in $rutasAEliminar) {
        if (Test-Path -LiteralPath $ruta) { $restos += $ruta }
    }
    foreach ($clave in $clavesRegistro) {
        if ($clave -in @('HKLM:\SOFTWARE\Microsoft\EdgeUpdate', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate')) { continue }
        if (Test-Path -LiteralPath $clave) { $restos += $clave }
    }
    foreach ($tarea in @(Get-TareasEdge)) {
        $restos += "Tarea programada $($tarea.TaskName)"
    }
    foreach ($nombre in $nombresServicios) {
        if (Get-Service -Name $nombre -ErrorAction SilentlyContinue) { $restos += "Servicio $nombre" }
    }
    foreach ($paquete in @(Get-PaquetesEdgeAppx)) {
        $restos += "Paquete $($paquete.PackageFullName)"
    }
    if (Get-Command 'msedge.exe' -ErrorAction SilentlyContinue) {
        $restos += 'Comando msedge.exe'
    }

    if ($restos.Count -eq 0) {
        Write-Log '  Microsoft Edge eliminado por completo del equipo.' 'OK'
    } else {
        Write-Log ("  Quedan restos de Edge: " + ($restos -join '; ')) 'AVISO'
        Write-Log '  Reinicia Windows y vuelve a ejecutar el script para completar la limpieza.' 'AVISO'
    }
    if (-not $script:QuitarWebView2 -and $hayWebView) {
        Write-Log '  Se conserva Microsoft Edge WebView2 Runtime porque lo usan Windows Search, Widgets, SupportAssist y otras aplicaciones. Usa -RemoveWebView2 si también quieres eliminarlo.' 'INFO'
    }
}

function Install-NanaZipFromStore {
    Write-Log 'Tarea: instalar NanaZip desde Microsoft Store.'

    $instalado = $null
    try {
        $instalado = Get-AppxPackage -Name '*NanaZip*' -ErrorAction SilentlyContinue | Select-Object -First 1
    } catch { }
    if ($instalado) {
        Write-Log "  NanaZip ya está instalado ($($instalado.PackageFullName))." 'OK'
        return
    }

    $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Log '  No se encontró winget.exe; instala NanaZip manualmente desde Microsoft Store (ID: 9N8G7TSCL18R).' 'AVISO'
        return
    }

    if ($script:EsDryRun) {
        Write-Log '  [DryRun] Se instalaría NanaZip desde Microsoft Store mediante: winget install --id 9N8G7TSCL18R --source msstore --silent --accept-package-agreements --accept-source-agreements' 'ACCION'
        return
    }

    try {
        Write-Log '  Ejecutando winget para instalar NanaZip (ID: 9N8G7TSCL18R)...'
        $argumentos = @(
            'install'
            '--id', '9N8G7TSCL18R'
            '--source', 'msstore'
            '--silent'
            '--accept-package-agreements'
            '--accept-source-agreements'
        )
        $proceso = Start-Process -FilePath $winget.Source -ArgumentList $argumentos -Wait -PassThru -NoNewWindow -ErrorAction Stop
        if ($proceso.ExitCode -eq 0) {
            Write-Log '  NanaZip se instaló correctamente desde Microsoft Store.' 'OK'
        } else {
            Write-Log "  winget terminó con código $($proceso.ExitCode) al instalar NanaZip." 'AVISO'
        }
    } catch {
        Write-Log "  No se pudo instalar NanaZip: $($_.Exception.Message)" 'AVISO'
    }
}

function Install-PhotosFromStore {
    Write-Log 'Tarea: asegurar que Fotos de Microsoft esté instalado desde Microsoft Store.'

    $instalado = $null
    try {
        $instalado = Get-AppxPackage -Name 'Microsoft.Windows.Photos' -ErrorAction SilentlyContinue | Select-Object -First 1
    } catch { }
    if ($instalado) {
        Write-Log "  Fotos de Microsoft ya está instalado ($($instalado.PackageFullName))." 'OK'
        return
    }

    $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Log '  No se encontró winget.exe; instala Fotos de Microsoft manualmente desde Microsoft Store (ID: 9WZDNCRFJBH4).' 'AVISO'
        return
    }

    if ($script:EsDryRun) {
        Write-Log '  [DryRun] Se instalaría Fotos de Microsoft desde Microsoft Store mediante: winget install --id 9WZDNCRFJBH4 --source msstore --silent --accept-package-agreements --accept-source-agreements' 'ACCION'
        return
    }

    try {
        Write-Log '  Ejecutando winget para instalar Fotos de Microsoft (ID: 9WZDNCRFJBH4)...'
        $argumentos = @(
            'install'
            '--id', '9WZDNCRFJBH4'
            '--source', 'msstore'
            '--silent'
            '--accept-package-agreements'
            '--accept-source-agreements'
        )
        $proceso = Start-Process -FilePath $winget.Source -ArgumentList $argumentos -Wait -PassThru -NoNewWindow -ErrorAction Stop
        if ($proceso.ExitCode -eq 0) {
            Write-Log '  Fotos de Microsoft se instaló correctamente desde Microsoft Store.' 'OK'
        } else {
            Write-Log "  winget terminó con código $($proceso.ExitCode) al instalar Fotos de Microsoft." 'AVISO'
        }
    } catch {
        Write-Log "  No se pudo instalar Fotos de Microsoft: $($_.Exception.Message)" 'AVISO'
    }
}

function Update-IconosEscritorio {
    if ($script:EsDryRun) {
        Write-Log '  [DryRun] Se refrescarían (actualizarían) los iconos del escritorio y el Explorador de archivos.' 'ACCION'
        return
    }
    try {
        if (-not ('PrepaShellNotify' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PrepaShellNotify {
    [DllImport("shell32.dll", CharSet = CharSet.Auto)]
    public static extern void SHChangeNotify(uint wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);
}
'@ -ErrorAction Stop
        }
        # SHCNE_ASSOCCHANGED (0x08000000) | SHCNF_IDLIST (0x0000)
        [PrepaShellNotify]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
        Write-Log '  Iconos del escritorio refrescados.' 'OK'
    } catch {
        Write-Log "  No se pudo refrescar automáticamente los iconos del escritorio: $($_.Exception.Message)" 'AVISO'
    }
}

function Set-EscritorioYExplorador {
    Write-Log 'Tarea: ajustar iconos del escritorio, Explorador de archivos, extensiones y opción Finalizar tarea.'

    # 1) Registro solicitado: ocultar el icono "Más información sobre esta imagen" (Windows Spotlight) del escritorio.
    Set-DwordRegistro -Ruta 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel' `
        -Nombre '{2cc5ca98-6485-489a-920e-b3e88a6ccce3}' -Valor 1 `
        -Descripcion 'Ocultar icono de contenido destacado ({2cc5ca98-6485-489a-920e-b3e88a6ccce3}) del escritorio'

    # 2) Quitar la Papelera de reciclaje del escritorio.
    Set-DwordRegistro -Ruta 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel' `
        -Nombre '{645FF040-5081-101B-9F08-00AA002F954E}' -Valor 1 `
        -Descripcion 'Ocultar Papelera de reciclaje del escritorio (NewStartPanel)'
    Set-DwordRegistro -Ruta 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\ClassicStartMenu' `
        -Nombre '{645FF040-5081-101B-9F08-00AA002F954E}' -Valor 1 `
        -Descripcion 'Ocultar Papelera de reciclaje del escritorio (ClassicStartMenu)'

    # 3) Mostrar la Papelera de reciclaje en el panel de navegación del Explorador de archivos.
    Set-DwordRegistro -Ruta 'HKCU:\Software\Classes\CLSID\{645FF040-5081-101B-9F08-00AA002F954E}' `
        -Nombre 'System.IsPinnedToNameSpaceTree' -Valor 1 `
        -Descripcion 'Mostrar Papelera de reciclaje en el Explorador de archivos'

    # 4) Quitar la sección "Galería" del panel de navegación del Explorador de archivos.
    Set-DwordRegistro -Ruta 'HKCU:\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}' `
        -Nombre 'System.IsPinnedToNameSpaceTree' -Valor 0 `
        -Descripcion 'Quitar sección Galería del Explorador de archivos'

    # 5) Mostrar extensiones de archivo.
    Set-DwordRegistro -Ruta 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' `
        -Nombre 'HideFileExt' -Valor 0 `
        -Descripcion 'Mostrar extensiones de archivo en el Explorador'

    # 6) Activar "Finalizar tarea" en el menú contextual de la barra de tareas.
    Set-DwordRegistro -Ruta 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings' `
        -Nombre 'TaskbarEndTask' -Valor 1 `
        -Descripcion 'Activar Finalizar tarea en la barra de tareas'

    # 7) Refrescar los iconos del escritorio.
    Update-IconosEscritorio
}

function Disable-TelemetriaYSugerencias {
    Write-Log 'Tarea: desactivar telemetría, resultados web, recomendaciones, sugerencias y consejos de Windows.'

    $ajustesDword = @(
        # Telemetría general y diagnóstico.
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Nombre = 'AllowTelemetry'; Valor = 0; Desc = 'Desactivar telemetría de Windows (directiva)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection'; Nombre = 'AllowTelemetry'; Valor = 0; Desc = 'Desactivar telemetría de Windows' }
        @{ Ruta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection'; Nombre = 'MaxTelemetryAllowed'; Valor = 0; Desc = 'Limitar telemetría máxima permitida a 0' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Nombre = 'DoNotShowFeedbackNotifications'; Valor = 1; Desc = 'Desactivar notificaciones de comentarios' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Siuf\Rules'; Nombre = 'NumberOfSIUFInPeriod'; Valor = 0; Desc = 'Desactivar solicitudes de comentarios de Windows' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo'; Nombre = 'DisabledByGroupPolicy'; Valor = 1; Desc = 'Desactivar identificador de publicidad (directiva)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; Nombre = 'Enabled'; Valor = 0; Desc = 'Desactivar identificador de publicidad (usuario)' }

        # Telemetría de aplicaciones y compatibilidad.
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat'; Nombre = 'AITEnable'; Valor = 0; Desc = 'Desactivar telemetría de inventario de aplicaciones' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat'; Nombre = 'DisableUAR'; Valor = 1; Desc = 'Desactivar grabadora de pasos de usuario (telemetría)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'; Nombre = 'LetAppsAccessDiagnosticInformation'; Valor = 2; Desc = 'Bloquear acceso de apps a información de diagnóstico' }

        # Experiencia personalizada.
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Privacy'; Nombre = 'TailoredExperiencesWithDiagnosticDataEnabled'; Valor = 0; Desc = 'Desactivar experiencias personalizadas (usuario)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Nombre = 'DisableTailoredExperiencesWithDiagnosticData'; Valor = 1; Desc = 'Desactivar experiencias personalizadas (directiva equipo)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Nombre = 'DisableTailoredExperiencesWithDiagnosticData'; Valor = 1; Desc = 'Desactivar experiencias personalizadas (directiva usuario)' }

        # Incluir resultados web al buscar.
        @{ Ruta = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer'; Nombre = 'DisableSearchBoxSuggestions'; Valor = 1; Desc = 'Desactivar sugerencias y resultados web al buscar (usuario)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'; Nombre = 'DisableSearchBoxSuggestions'; Valor = 1; Desc = 'Desactivar sugerencias y resultados web al buscar (equipo)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Search'; Nombre = 'BingSearchEnabled'; Valor = 0; Desc = 'Desactivar búsqueda web de Bing en la barra de búsqueda' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Search'; Nombre = 'CortanaConsent'; Valor = 0; Desc = 'Desactivar consentimiento de búsqueda en la nube' }

        # Recomendaciones.
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Nombre = 'Start_IrisRecommendations'; Valor = 0; Desc = 'Desactivar recomendaciones en el menú Inicio' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Nombre = 'ShowSyncProviderNotifications'; Valor = 0; Desc = 'Desactivar notificaciones/recomendaciones en el Explorador' }
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'; Nombre = 'HideRecommendedSection'; Valor = 1; Desc = 'Ocultar sección de recomendaciones (equipo)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer'; Nombre = 'HideRecommendedSection'; Valor = 1; Desc = 'Ocultar sección de recomendaciones (usuario)' }

        # Sugerencias de autoinstalación, contenido sugerido en Configuración y consejos de Windows.
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'ContentDeliveryAllowed'; Valor = 0; Desc = 'Desactivar entrega de contenido sugerido' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'FeatureManagementEnabled'; Valor = 0; Desc = 'Desactivar administración de funciones sugeridas' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SilentInstalledAppsEnabled'; Valor = 0; Desc = 'Desactivar sugerencias de autoinstalación silenciosa' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'PreInstalledAppsEnabled'; Valor = 0; Desc = 'Desactivar apps preinstaladas sugeridas' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'OemPreInstalledAppsEnabled'; Valor = 0; Desc = 'Desactivar apps preinstaladas del fabricante' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SystemPaneSuggestionsEnabled'; Valor = 0; Desc = 'Desactivar sugerencias del panel del sistema' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SoftLandingEnabled'; Valor = 0; Desc = 'Desactivar consejos y sugerencias de Windows' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SubscribedContent-338388Enabled'; Valor = 0; Desc = 'Desactivar sugerencias en el menú Inicio' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SubscribedContent-338389Enabled'; Valor = 0; Desc = 'Desactivar consejos y sugerencias al usar Windows' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SubscribedContent-338393Enabled'; Valor = 0; Desc = 'Desactivar contenido sugerido en Configuración (338393)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SubscribedContent-353694Enabled'; Valor = 0; Desc = 'Desactivar contenido sugerido en Configuración (353694)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SubscribedContent-353696Enabled'; Valor = 0; Desc = 'Desactivar contenido sugerido en Configuración (353696)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SubscribedContent-353698Enabled'; Valor = 0; Desc = 'Desactivar sugerencias en la configuración de Windows (353698)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Nombre = 'SubscribedContent-310093Enabled'; Valor = 0; Desc = 'Desactivar experiencia de bienvenida de Windows' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\UserProfileEngagement'; Nombre = 'ScoobeSystemSettingEnabled'; Valor = 0; Desc = 'Desactivar "Termina de configurar su dispositivo"' }

        # Consejos en línea y sugerencias por directiva.
        @{ Ruta = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Nombre = 'DisableSoftLanding'; Valor = 1; Desc = 'Desactivar consejos y sugerencias de Windows (directiva equipo)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Nombre = 'DisableSoftLanding'; Valor = 1; Desc = 'Desactivar consejos y sugerencias de Windows (directiva usuario)' }
        @{ Ruta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; Nombre = 'AllowOnlineTips'; Valor = 0; Desc = 'Desactivar consejos en línea en Configuración (equipo)' }
        @{ Ruta = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; Nombre = 'AllowOnlineTips'; Valor = 0; Desc = 'Desactivar consejos en línea en Configuración (usuario)' }
    )

    foreach ($ajuste in $ajustesDword) {
        Set-DwordRegistro -Ruta $ajuste.Ruta -Nombre $ajuste.Nombre -Valor $ajuste.Valor -Descripcion $ajuste.Desc
    }

    # Desactivar página de inicio de la aplicación de Configuración.
    Set-StringRegistro -Ruta 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' `
        -Nombre 'SettingsPageVisibility' -Valor 'hide:home' `
        -Descripcion 'Desactivar página de inicio en la aplicación de Configuración (usuario)'
    Set-StringRegistro -Ruta 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' `
        -Nombre 'SettingsPageVisibility' -Valor 'hide:home' `
        -Descripcion 'Desactivar página de inicio en la aplicación de Configuración (equipo)'

    # Deshabilitar servicios de telemetría.
    $serviciosTelemetria = @('DiagTrack', 'dmwappushservice')
    foreach ($nombreServicio in $serviciosTelemetria) {
        $svc = Get-Service -Name $nombreServicio -ErrorAction SilentlyContinue
        if (-not $svc) { continue }
        if ($svc.StartType -eq 'Disabled' -and $svc.Status -eq 'Stopped') {
            Write-Log "  Servicio de telemetría $nombreServicio ya estaba detenido y deshabilitado." 'OK'
            continue
        }
        if ($script:EsDryRun) {
            Write-Log "  [DryRun] Se detendría y deshabilitaría el servicio de telemetría $nombreServicio." 'ACCION'
            continue
        }
        try {
            Stop-Service -Name $nombreServicio -Force -ErrorAction SilentlyContinue
            Set-Service -Name $nombreServicio -StartupType Disabled -ErrorAction Stop
            Write-Log "  Servicio de telemetría $nombreServicio detenido y deshabilitado." 'OK'
        } catch {
            Write-Log "  No se pudo deshabilitar el servicio $nombreServicio`: $($_.Exception.Message)" 'AVISO'
        }
    }

    # Deshabilitar tareas programadas de telemetría.
    $tareasTelemetria = @(
        @{ Ruta = '\Microsoft\Windows\Application Experience\'; Nombre = 'Microsoft Compatibility Appraiser' }
        @{ Ruta = '\Microsoft\Windows\Application Experience\'; Nombre = 'ProgramDataUpdater' }
        @{ Ruta = '\Microsoft\Windows\Customer Experience Improvement Program\'; Nombre = 'Consolidator' }
        @{ Ruta = '\Microsoft\Windows\Customer Experience Improvement Program\'; Nombre = 'UsbCeip' }
        @{ Ruta = '\Microsoft\Windows\DiskDiagnostic\'; Nombre = 'Microsoft-Windows-DiskDiagnosticDataCollector' }
    )
    foreach ($item in $tareasTelemetria) {
        $tarea = Get-ScheduledTask -TaskPath $item.Ruta -TaskName $item.Nombre -ErrorAction SilentlyContinue
        if (-not $tarea) { continue }
        if ($tarea.State -eq 'Disabled') {
            Write-Log "  Tarea de telemetría '$($item.Nombre)' ya estaba deshabilitada." 'OK'
            continue
        }
        if ($script:EsDryRun) {
            Write-Log "  [DryRun] Se deshabilitaría la tarea programada de telemetría '$($item.Ruta)$($item.Nombre)'." 'ACCION'
            continue
        }
        try {
            Disable-ScheduledTask -TaskPath $item.Ruta -TaskName $item.Nombre -ErrorAction Stop | Out-Null
            Write-Log "  Tarea de telemetría '$($item.Nombre)' deshabilitada." 'OK'
        } catch {
            Write-Log "  No se pudo deshabilitar la tarea '$($item.Nombre)': $($_.Exception.Message)" 'AVISO'
        }
    }
}

function Get-NilesoftShellInfo {
    $claves = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($clave in $claves) {
        $items = Get-ItemProperty -Path $clave -ErrorAction SilentlyContinue |
            Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -match 'Nilesoft Shell' }
        foreach ($item in $items) {
            return [pscustomobject]@{
                DisplayName = [string]$item.DisplayName
                Version     = [string]$item.DisplayVersion
            }
        }
    }
    return $null
}

function Get-UltimaVersionNilesoftShell {
    $versionRespaldo = '1.9.18'
    $urlRespaldo = "https://nilesoft.org/download/shell/$versionRespaldo/setup-x64.msi"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $html = (Invoke-WebRequest -Uri 'https://nilesoft.org/download' -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop).Content
        $coincidencias = [regex]::Matches($html, 'download/shell/([0-9]+(?:\.[0-9]+)+)/setup-x64\.msi') |
            ForEach-Object { $_.Groups[1].Value } |
            Select-Object -Unique
        if ($coincidencias) {
            $ultima = $coincidencias | Sort-Object { try { [version]$_ } catch { [version]'0.0' } } -Descending | Select-Object -First 1
            return [pscustomobject]@{
                Version = [string]$ultima
                Url     = "https://nilesoft.org/download/shell/$ultima/setup-x64.msi"
                Origen  = 'nilesoft.org'
            }
        }
    } catch {
        Write-Log "  No se pudo consultar nilesoft.org para verificar la última versión de Nilesoft Shell: $($_.Exception.Message)" 'AVISO'
    }
    return [pscustomobject]@{
        Version = $versionRespaldo
        Url     = $urlRespaldo
        Origen  = 'respaldo'
    }
}

function Install-NilesoftShellFromWeb {
    Write-Log 'Tarea: descargar e instalar/actualizar Nilesoft Shell (verificando la última versión estable).'

    $infoInstalada = Get-NilesoftShellInfo
    $ultima = Get-UltimaVersionNilesoftShell
    Write-Log "  Última versión estable disponible de Nilesoft Shell: $($ultima.Version) (origen: $($ultima.Origen))." 'INFO'

    if ($infoInstalada) {
        $vInst = $null
        $vDisp = $null
        try { if ($infoInstalada.Version) { $vInst = [version]$infoInstalada.Version } } catch { }
        try { if ($ultima.Version) { $vDisp = [version]$ultima.Version } } catch { }

        if ($vInst -and $vDisp -and ($vDisp -le $vInst)) {
            Write-Log "  Nilesoft Shell ya está instalado en la última versión estable ($($infoInstalada.Version)). Se omite la instalación." 'OK'
            return
        }
        Write-Log "  Se encontró Nilesoft Shell $($infoInstalada.Version); se actualizará a $($ultima.Version)." 'AVISO'
    }

    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se descargaría $($ultima.Url), se instalaría en modo silencioso (msiexec /i ... /qn /norestart) y se eliminaría el archivo instalador al terminar." 'ACCION'
        return
    }

    $carpeta = Join-Path -Path $env:TEMP -ChildPath 'Preparar-Windows11-Nilesoft'
    $instalador = Join-Path -Path $carpeta -ChildPath 'setup-x64.msi'

    try {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
        }
        New-Item -Path $carpeta -ItemType Directory -Force | Out-Null

        Write-Log "  Descargando Nilesoft Shell $($ultima.Version) desde $($ultima.Url)..."
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $progresoAnterior = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri $ultima.Url -OutFile $instalador -UseBasicParsing -TimeoutSec 300
        } finally {
            $ProgressPreference = $progresoAnterior
        }

        if (-not (Test-Path -LiteralPath $instalador)) {
            throw 'No se descargó el instalador setup-x64.msi.'
        }
        $tamano = (Get-Item -LiteralPath $instalador).Length
        if ($tamano -lt 100KB) {
            throw "El archivo descargado es demasiado pequeño ($tamano bytes); no parece un instalador MSI válido."
        }
        Write-Log ("  Instalador descargado: {0:N1} MB." -f ($tamano / 1MB)) 'OK'

        Write-Log '  Instalando Nilesoft Shell en modo silencioso...'
        $proceso = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', "`"$instalador`"", '/qn', '/norestart') -Wait -PassThru -ErrorAction Stop
        if ($proceso.ExitCode -eq 0 -or $proceso.ExitCode -eq 3010) {
            Write-Log "  Nilesoft Shell $($ultima.Version) instalado correctamente (código $($proceso.ExitCode))." 'OK'
        } else {
            Write-Log "  msiexec terminó con código $($proceso.ExitCode) al instalar Nilesoft Shell." 'AVISO'
        }
    } catch {
        Write-Log "  Error al descargar o instalar Nilesoft Shell: $($_.Exception.Message)" 'ERROR'
    } finally {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $carpeta) {
                Write-Log "  No se pudo eliminar la carpeta temporal del instalador de Nilesoft Shell: $carpeta" 'AVISO'
            } else {
                Write-Log '  Archivo instalador de Nilesoft Shell eliminado.' 'OK'
            }
        }
    }
}

function Get-NvidiaAppInfo {
    $claves = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($clave in $claves) {
        $items = Get-ItemProperty -Path $clave -ErrorAction SilentlyContinue |
            Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -match '^NVIDIA App' }
        foreach ($item in $items) {
            return [pscustomobject]@{
                DisplayName = [string]$item.DisplayName
                Version     = [string]$item.DisplayVersion
            }
        }
    }
    return $null
}

function ConvertTo-NvidiaDriverVersion {
    param([string]$WindowsDriverVersion)
    if (-not $WindowsDriverVersion) { return $null }
    $partes = $WindowsDriverVersion.Trim() -split '\.'
    if ($partes.Count -lt 4) { return $null }
    $digitos = $partes[2] + $partes[3].PadLeft(4, '0')
    if ($digitos.Length -lt 5) { return $null }
    $ult5 = $digitos.Substring($digitos.Length - 5)
    return "$($ult5.Substring(0, 3)).$($ult5.Substring(3, 2))"
}

function Get-UltimaUrlNvidiaApp {
    $urlPagina = 'https://www.nvidia.com/es-la/software/nvidia-app/'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $html = (Invoke-WebRequest -Uri $urlPagina -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop).Content
        $coincidencias = [regex]::Matches($html, 'https://[^"''\s<>]*NVIDIA_app_v([0-9]+(?:\.[0-9]+)+)_x64\.exe')
        if ($coincidencias.Count -gt 0) {
            $mejor = $coincidencias |
                Sort-Object { try { [version]$_.Groups[1].Value } catch { [version]'0.0' } } -Descending |
                Select-Object -First 1
            return [pscustomobject]@{
                Version = [string]$mejor.Groups[1].Value
                Url     = [string]$mejor.Value
            }
        }
    } catch {
        Write-Log "  No se pudo consultar $urlPagina para obtener la última versión de NVIDIA App: $($_.Exception.Message)" 'AVISO'
    }
    return $null
}

function Get-UltimoDriverNvidiaGtx1660Super {
    # API oficial de NVIDIA: GeForce 16 Series (psid=107), GTX 1660 SUPER (pfid=910), Windows 11 64-bit (osID=135), DCH WHQL.
    $api = 'https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&psid=107&pfid=910&osID=135&languageCode=1033&beta=0&isWHQL=1&dltype=-1&dch=1&numberOfResults=1'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $respuesta = Invoke-RestMethod -Uri $api -TimeoutSec 20 -ErrorAction Stop
        if ($respuesta -and $respuesta.IDS -and $respuesta.IDS.Count -gt 0) {
            $info = $respuesta.IDS[0].downloadInfo
            if ($info -and $info.DownloadURL -and $info.Version) {
                return [pscustomobject]@{
                    Version = [string]$info.Version
                    Fecha   = [string]$info.ReleaseDateTime
                    Url     = [string]$info.DownloadURL
                }
            }
        }
    } catch {
        Write-Log "  No se pudo consultar la API oficial de controladores NVIDIA: $($_.Exception.Message)" 'AVISO'
    }
    return $null
}

function Install-NvidiaAppYDriver {
    Write-Log 'Tarea: detectar GPU NVIDIA e instalar NVIDIA App y la última versión oficial del controlador (GTX 1660 SUPER).'

    $gpusNvidia = @(
        Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'NVIDIA' -or $_.AdapterCompatibility -match 'NVIDIA' }
    )
    if ($gpusNvidia.Count -eq 0) {
        Write-Log '  No se detectó ninguna GPU NVIDIA en este equipo. Se omite la instalación de NVIDIA App y controladores.' 'INFO'
        return
    }

    foreach ($gpu in $gpusNvidia) {
        $verLegible = ConvertTo-NvidiaDriverVersion -WindowsDriverVersion $gpu.DriverVersion
        Write-Log "  GPU NVIDIA detectada: $($gpu.Name) (controlador actual: $($gpu.DriverVersion)$(if ($verLegible) { " / ~$verLegible" }))." 'INFO'
    }

    $carpeta = Join-Path -Path $env:TEMP -ChildPath 'Preparar-Windows11-NVIDIA'

    # 1) NVIDIA App
    $appInstalada = Get-NvidiaAppInfo
    $appRemota = Get-UltimaUrlNvidiaApp
    if ($appRemota) {
        Write-Log "  Última versión disponible de NVIDIA App: $($appRemota.Version)." 'INFO'
    }

    $instalarApp = $false
    if ($appInstalada -and $appRemota) {
        $vInst = $null; $vDisp = $null
        try { if ($appInstalada.Version) { $vInst = [version]$appInstalada.Version } } catch { }
        try { if ($appRemota.Version) { $vDisp = [version]$appRemota.Version } } catch { }
        if ($vInst -and $vDisp -and ($vDisp -le $vInst)) {
            Write-Log "  NVIDIA App ya está instalada en la última versión ($($appInstalada.Version))." 'OK'
        } else {
            $instalarApp = $true
            Write-Log "  NVIDIA App instalada ($($appInstalada.Version)) es anterior a $($appRemota.Version); se actualizará." 'AVISO'
        }
    } elseif (-not $appInstalada -and $appRemota) {
        $instalarApp = $true
    } elseif (-not $appRemota) {
        Write-Log '  No se pudo obtener la URL de descarga de NVIDIA App desde https://www.nvidia.com/es-la/software/nvidia-app/.' 'AVISO'
    }

    # 2) Último controlador oficial NVIDIA (GTX 1660 SUPER, Game Ready WHQL, DCH, Win11 64-bit)
    $driverRemoto = Get-UltimoDriverNvidiaGtx1660Super
    $instalarDriver = $false
    if ($driverRemoto) {
        Write-Log "  Último controlador oficial NVIDIA disponible: $($driverRemoto.Version) ($($driverRemoto.Fecha))." 'INFO'
        $verActual = ConvertTo-NvidiaDriverVersion -WindowsDriverVersion $gpusNvidia[0].DriverVersion
        $vDrvInst = $null; $vDrvDisp = $null
        try { if ($verActual) { $vDrvInst = [version]$verActual } } catch { }
        try { if ($driverRemoto.Version) { $vDrvDisp = [version]$driverRemoto.Version } } catch { }
        if ($vDrvInst -and $vDrvDisp -and ($vDrvDisp -le $vDrvInst)) {
            Write-Log "  El controlador NVIDIA ya está al día ($verActual)." 'OK'
        } else {
            $instalarDriver = $true
        }
    } else {
        Write-Log '  No se pudo obtener la URL del último controlador oficial NVIDIA.' 'AVISO'
    }

    if (-not $instalarApp -and -not $instalarDriver) {
        return
    }

    if ($script:EsDryRun) {
        if ($instalarApp) {
            Write-Log "  [DryRun] Se descargaría NVIDIA App desde $($appRemota.Url), se instalaría en modo silencioso (-s -noreboot) y se eliminaría el instalador." 'ACCION'
        }
        if ($instalarDriver) {
            Write-Log "  [DryRun] Se descargaría el controlador NVIDIA $($driverRemoto.Version) desde $($driverRemoto.Url), se instalaría en modo silencioso (-s -noreboot) y se eliminaría el instalador." 'ACCION'
        }
        return
    }

    try {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
        }
        New-Item -Path $carpeta -ItemType Directory -Force | Out-Null
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

        if ($instalarApp) {
            $exeApp = Join-Path -Path $carpeta -ChildPath 'NVIDIA_App_Setup.exe'
            Write-Log "  Descargando NVIDIA App $($appRemota.Version)..."
            $progresoAnterior = $ProgressPreference
            $ProgressPreference = 'SilentlyContinue'
            try {
                Invoke-WebRequest -Uri $appRemota.Url -OutFile $exeApp -UseBasicParsing -TimeoutSec 600
            } finally {
                $ProgressPreference = $progresoAnterior
            }
            Write-Log '  Instalando NVIDIA App en modo silencioso...'
            $procApp = Start-Process -FilePath $exeApp -ArgumentList @('-s', '-noreboot') -Wait -PassThru -ErrorAction Stop
            Write-Log "  Instalador de NVIDIA App terminó con código $($procApp.ExitCode)." 'INFO'
            Remove-Item -LiteralPath $exeApp -Force -ErrorAction SilentlyContinue
        }

        if ($instalarDriver) {
            $exeDriver = Join-Path -Path $carpeta -ChildPath 'NVIDIA_Driver_Setup.exe'
            Write-Log "  Descargando controlador NVIDIA $($driverRemoto.Version) (puede tardar varios minutos)..."
            $progresoAnterior = $ProgressPreference
            $ProgressPreference = 'SilentlyContinue'
            try {
                Invoke-WebRequest -Uri $driverRemoto.Url -OutFile $exeDriver -UseBasicParsing -TimeoutSec 900
            } finally {
                $ProgressPreference = $progresoAnterior
            }
            $tamano = (Get-Item -LiteralPath $exeDriver).Length
            if ($tamano -lt 50MB) {
                throw "El instalador del controlador NVIDIA es demasiado pequeño ($tamano bytes)."
            }
            Write-Log ("  Controlador NVIDIA descargado: {0:N1} MB. Instalando en modo silencioso..." -f ($tamano / 1MB)) 'OK'
            $procDrv = Start-Process -FilePath $exeDriver -ArgumentList @('-s', '-noreboot') -Wait -PassThru -ErrorAction Stop
            if ($procDrv.ExitCode -eq 0 -or $procDrv.ExitCode -eq 1) {
                Write-Log "  Controlador NVIDIA $($driverRemoto.Version) instalado correctamente (código $($procDrv.ExitCode))." 'OK'
            } else {
                Write-Log "  El instalador del controlador NVIDIA terminó con código $($procDrv.ExitCode)." 'AVISO'
            }
            Remove-Item -LiteralPath $exeDriver -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-Log "  Error al descargar o instalar software/controladores NVIDIA: $($_.Exception.Message)" 'ERROR'
    } finally {
        if (Test-Path -LiteralPath $carpeta) {
            Remove-Item -LiteralPath $carpeta -Recurse -Force -ErrorAction SilentlyContinue
            if (-not (Test-Path -LiteralPath $carpeta)) {
                Write-Log '  Archivos instaladores de NVIDIA eliminados.' 'OK'
            }
        }
    }
}

function Set-RegionYFormatoFechaHora {
    Write-Log 'Tarea: configurar región Español (Nicaragua) con fecha dd/MM/aaaa y hora en formato 12 horas (hh:mm tt / hh:mm:ss tt).'

    # Desactivar sincronización en la nube de "Preferencias de idioma y diccionario"
    # para que la cuenta Microsoft no sobrescriba los formatos de fecha y hora.
    Set-DwordRegistro -Ruta 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync\Groups\Language' `
        -Nombre 'Enabled' -Valor 0 `
        -Descripcion 'Desactivar copia de seguridad/sincronización de Preferencias de idioma y diccionario'
    Set-DwordRegistro -Ruta 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\SettingSync' `
        -Nombre 'DisableLanguageSettingSync' -Valor 2 `
        -Descripcion 'Impedir sincronización de preferencias de idioma (equipo)'
    Set-DwordRegistro -Ruta 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\SettingSync' `
        -Nombre 'DisableLanguageSettingSyncUserOverride' -Valor 1 `
        -Descripcion 'Bloquear cambio de sincronización de preferencias de idioma (equipo)'
    Set-DwordRegistro -Ruta 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\SettingSync' `
        -Nombre 'DisableLanguageSettingSync' -Valor 2 `
        -Descripcion 'Impedir sincronización de preferencias de idioma (usuario)'
    Set-DwordRegistro -Ruta 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\SettingSync' `
        -Nombre 'DisableLanguageSettingSyncUserOverride' -Valor 1 `
        -Descripcion 'Bloquear cambio de sincronización de preferencias de idioma (usuario)'

    $culturaDeseada = 'es-NI'
    $rutaIntl = 'HKCU:\Control Panel\International'
    $rutaIntlDefault = 'Registry::HKEY_USERS\.DEFAULT\Control Panel\International'
    $ajustesIntl = [ordered]@{
        'sShortDate'  = @{ Id = 0x001F; Valor = 'dd/MM/yyyy' }
        'sShortTime'  = @{ Id = 0x0079; Valor = 'hh:mm tt' }
        'sTimeFormat' = @{ Id = 0x1003; Valor = 'hh:mm:ss tt' }
        'iTime'       = @{ Id = 0x0023; Valor = '0' }
        'iTLZero'     = @{ Id = 0x0025; Valor = '1' }
        's1159'       = @{ Id = 0x0028; Valor = 'a. m.' }
        's2359'       = @{ Id = 0x0029; Valor = 'p. m.' }
    }

    try {
        $culturaActual = (Get-Culture).Name
        if ($culturaActual -ne $culturaDeseada) {
            if ($script:EsDryRun) {
                Write-Log "  [DryRun] Se cambiaría el formato regional de '$culturaActual' a '$culturaDeseada' (Español (Nicaragua))." 'ACCION'
            } else {
                Set-Culture -CultureInfo $culturaDeseada
                # Esperar un momento para que Windows no sobrescriba después los formatos personalizados.
                Start-Sleep -Seconds 2
                Write-Log "  Formato regional cambiado a $culturaDeseada (Español (Nicaragua))." 'OK'
            }
        } else {
            Write-Log "  El formato regional ya estaba en $culturaDeseada (Español (Nicaragua))." 'OK'
        }
    } catch {
        Write-Log "  No se pudo establecer la cultura $culturaDeseada`: $($_.Exception.Message)" 'AVISO'
    }

    if (-not $script:EsDryRun -and -not ('PrepaIntlNotify' -as [type])) {
        try {
            $codigoCs = 'using System; using System.Runtime.InteropServices; public static class PrepaIntlNotify { [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool SetLocaleInfo(uint Locale, uint LCType, string lpLCData); [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult); }'
            Add-Type -TypeDefinition $codigoCs -ErrorAction Stop
        } catch {
            Write-Log "  No se pudo cargar la API Win32 de configuración regional: $($_.Exception.Message)" 'AVISO'
        }
    }

    foreach ($nombre in $ajustesIntl.Keys) {
        $valorDeseado = $ajustesIntl[$nombre].Valor
        $lcType = [uint32]$ajustesIntl[$nombre].Id
        if ($script:EsDryRun) {
            Write-Log "  [DryRun] Se aplicaría $nombre = '$valorDeseado' mediante SetLocaleInfo, registro HKCU y .DEFAULT." 'ACCION'
            continue
        }
        try {
            $aplicadoWin32 = $false
            if ($lcType -ne 0 -and ('PrepaIntlNotify' -as [type])) {
                $aplicadoWin32 = [PrepaIntlNotify]::SetLocaleInfo(0x0400, $lcType, $valorDeseado)
            }
            if (-not (Test-Path -LiteralPath $rutaIntl)) { New-Item -Path $rutaIntl -Force | Out-Null }
            New-ItemProperty -Path $rutaIntl -Name $nombre -Value $valorDeseado -PropertyType String -Force | Out-Null
            if (Test-Path -LiteralPath $rutaIntlDefault) {
                New-ItemProperty -Path $rutaIntlDefault -Name $nombre -Value $valorDeseado -PropertyType String -Force -ErrorAction SilentlyContinue | Out-Null
            }
            if ($aplicadoWin32) {
                Write-Log "  Configurado (Win32 + registro): $nombre = '$valorDeseado'." 'OK'
            } else {
                Write-Log "  Configurado (registro): $nombre = '$valorDeseado'." 'OK'
            }
        } catch {
            Write-Log "  No se pudo configurar $nombre en $rutaIntl`: $($_.Exception.Message)" 'AVISO'
        }
    }

    if (-not $script:EsDryRun) {
        # Desactivar las tareas de mantenimiento de idioma que en Windows 11 restablecen
        # los formatos regionales de es-NI (HH:mm / 24h) al estar el equipo inactivo.
        foreach ($nombreTarea in @('Installation', 'ReconcileLanguageResources')) {
            try {
                $tarea = Get-ScheduledTask -TaskPath '\Microsoft\Windows\LanguageComponentsInstaller\' -TaskName $nombreTarea -ErrorAction SilentlyContinue
                if ($tarea -and $tarea.State -ne 'Disabled') {
                    Disable-ScheduledTask -TaskPath '\Microsoft\Windows\LanguageComponentsInstaller\' -TaskName $nombreTarea -ErrorAction Stop | Out-Null
                    Write-Log "  Tarea programada desactivada: LanguageComponentsInstaller\$nombreTarea" 'OK'
                }
            } catch {
                Write-Log "  No se pudo desactivar LanguageComponentsInstaller\$nombreTarea`: $($_.Exception.Message)" 'AVISO'
            }
        }

        # Copiar los ajustes regionales a la pantalla de bienvenida y nuevas cuentas (evita que Windows los revierta).
        if (Get-Command 'Copy-UserInternationalSettingsToSystem' -ErrorAction SilentlyContinue) {
            try {
                Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true -ErrorAction Stop
                Write-Log '  Ajustes regionales copiados a la pantalla de bienvenida y cuentas del sistema.' 'OK'
            } catch {
                Write-Log "  No se pudo copiar la configuración regional al sistema: $($_.Exception.Message)" 'AVISO'
            }
        }
        if ('PrepaIntlNotify' -as [type]) {
            try {
                $resultadoMsg = [UIntPtr]::Zero
                [void][PrepaIntlNotify]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, 'intl', 2, 5000, [ref]$resultadoMsg)
                Write-Log '  Notificación de cambio regional enviada a Windows (WM_SETTINGCHANGE).' 'OK'
            } catch {
                Write-Log "  Los cambios de fecha y hora se aplicarán al reiniciar sesión o Explorer: $($_.Exception.Message)" 'INFO'
            }
        }
    }
}
function Update-MicrosoftStoreApps {
    Write-Log 'Tarea: actualizar todas las aplicaciones de Microsoft Store antes de desinstalar las no deseadas.'

    if ($script:EsDryRun) {
        Write-Log '  [DryRun] Se actualizarían las aplicaciones de Microsoft Store (escaneo MDM + winget upgrade --all --source msstore).' 'ACCION'
        return
    }

    # 1) Disparar escaneo de actualizaciones en Microsoft Store mediante CIM (no bloqueante).
    try {
        $instanciaMdm = Get-CimInstance -Namespace 'root/cimv2/mdm/dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction SilentlyContinue
        if ($instanciaMdm) {
            Invoke-CimMethod -InputObject $instanciaMdm -MethodName 'UpdateScanMethod' -ErrorAction SilentlyContinue | Out-Null
            Write-Log '  Escaneo de actualizaciones de Microsoft Store iniciado.' 'INFO'
        }
    } catch { }

    # 2) Actualizar los paquetes de Microsoft Store mediante winget.
    $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Log '  No se encontró winget.exe; se omite la actualización de apps de la tienda por winget.' 'AVISO'
        return
    }

    try {
        Write-Log '  Actualizando orígenes de winget...'
        Start-Process -FilePath $winget.Source -ArgumentList @('source', 'update') -Wait -NoNewWindow -ErrorAction SilentlyContinue | Out-Null
    } catch { }

    try {
        Write-Log '  Ejecutando: winget upgrade --all --source msstore (puede tardar varios minutos)...'
        $argumentos = @(
            'upgrade'
            '--all'
            '--source', 'msstore'
            '--accept-package-agreements'
            '--accept-source-agreements'
            '--silent'
            '--disable-interactivity'
        )
        $proceso = Start-Process -FilePath $winget.Source -ArgumentList $argumentos -Wait -PassThru -NoNewWindow -ErrorAction Stop
        if ($proceso.ExitCode -eq 0) {
            Write-Log '  Todas las aplicaciones de Microsoft Store se actualizaron correctamente.' 'OK'
        } else {
            Write-Log "  winget terminó con código $($proceso.ExitCode) al actualizar apps de Microsoft Store." 'AVISO'
        }
    } catch {
        Write-Log "  No se pudieron actualizar las apps de Microsoft Store: $($_.Exception.Message)" 'AVISO'
    }
}

function Update-WingetPackages {
    Write-Log 'Tarea: actualizar todos los paquetes instalados mediante winget (aceptando todos los acuerdos).'

    $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Log '  No se encontró winget.exe; se omite la actualización de paquetes.' 'AVISO'
        return
    }

    $argumentos = @(
        'upgrade'
        '--all'
        '--accept-package-agreements'
        '--accept-source-agreements'
        '--silent'
        '--disable-interactivity'
    )

    if ($script:EsDryRun) {
        Write-Log "  [DryRun] Se ejecutaría: winget $($argumentos -join ' ')" 'ACCION'
        return
    }

    try {
        # Bloquear Microsoft.OneDrive y Microsoft 365 Copilot en winget para que "winget upgrade --all" nunca los reinstale.
        foreach ($idBloqueo in @('Microsoft.OneDrive', '9WZDNCRD29V9')) {
            Start-Process -FilePath $winget.Source -ArgumentList @('pin', 'add', '--id', $idBloqueo, '--blocking', '--accept-source-agreements') -Wait -NoNewWindow -ErrorAction SilentlyContinue | Out-Null
        }
        Write-Log '  Microsoft.OneDrive y Microsoft 365 Copilot (9WZDNCRD29V9) bloqueados en winget (pin --blocking).' 'INFO'
    } catch { }

    try {
        Write-Log "  Ejecutando: winget $($argumentos -join ' ') (puede tardar varios minutos)..."
        $proceso = Start-Process -FilePath $winget.Source -ArgumentList $argumentos -Wait -PassThru -NoNewWindow -ErrorAction Stop
        if ($proceso.ExitCode -eq 0) {
            Write-Log '  Todos los paquetes de winget se actualizaron correctamente.' 'OK'
        } else {
            Write-Log "  winget terminó con código $($proceso.ExitCode) al actualizar paquetes." 'AVISO'
        }
    } catch {
        Write-Log "  No se pudieron actualizar los paquetes con winget: $($_.Exception.Message)" 'AVISO'
    }
}

function Set-ConfiguracionBlocNotas {
    Write-Log 'Tarea: desactivar herramientas de escritura (IA) en el Bloc de notas y configurar inicio de sesión.'

    # Desactivar funciones de IA / herramientas de escritura (Rewrite, Summarize, Write).
    Set-DwordRegistro -Ruta 'HKLM:\SOFTWARE\Policies\WindowsNotepad' `
        -Nombre 'DisableAIFeatures' -Valor 1 `
        -Descripcion 'Desactivar herramientas de escritura e IA en el Bloc de notas (equipo)'
    Set-DwordRegistro -Ruta 'HKCU:\SOFTWARE\Policies\WindowsNotepad' `
        -Nombre 'DisableAIFeatures' -Valor 1 `
        -Descripcion 'Desactivar herramientas de escritura e IA en el Bloc de notas (usuario)'

    # La opción de sesión se almacena dentro del archivo binario settings.dat del paquete UWP del Bloc de notas.
    Write-Log '  Nota manual: el Bloc de notas de Windows 11 guarda la opción de sesión en el archivo settings.dat del paquete UWP (no en HKCU). Para descartar cambios no guardados al iniciar: abre Bloc de notas -> Configuración -> "Cuando se inicie el Bloc de notas" -> "Iniciar una nueva sesión y descartar los cambios no guardados".' 'AVISO'
}

#endregion Tareas

#region Ejecución

Write-Log '=== Inicio de Preparar-Windows11 ==='
if ($script:EsDryRun) {
    Write-Log 'Modo simulación (-DryRun): no se aplicará ningún cambio.' 'AVISO'
}

Disable-SmartAppControl
Enable-WindowsUpdateOptions
Install-NvidiaAppYDriver
Install-AllWindowsUpdates
Disable-OneDriveBackup
Install-OfficeFromWeb
Install-AutoGuardadoOffice
Uninstall-OneDrive
Remove-AccesosDirectosOneDrive
Install-ChromeFromWeb
Uninstall-Edge
Update-MicrosoftStoreApps
Remove-AppsNoDeseadas
Enable-StartMenuListMode
Set-StartPinnedApps
Set-TaskbarChromeFirst
Enable-DarkMode
Enable-NetworkDiscovery
Enable-ClipboardHistory
Install-NanaZipFromStore
Install-PhotosFromStore
Install-NilesoftShellFromWeb
Set-EscritorioYExplorador
Disable-TelemetriaYSugerencias
Set-ConfiguracionBlocNotas
Set-RegionYFormatoFechaHora
Update-WingetPackages

Write-Log '=== Fin de Preparar-Windows11 ==='

if ($script:EsDryRun) {
    Write-Log '[DryRun] Al finalizar se preguntaría al usuario si desea reiniciar Windows.' 'ACCION'
} else {
    Write-Host ''
    $respuestaReinicio = Read-Host '¿Deseas reiniciar Windows ahora para aplicar todos los cambios? (S/N)'
    if ($respuestaReinicio -match '^(s|si|sí|y|yes)$') {
        Write-Log 'El usuario eligió reiniciar Windows ahora.' 'INFO'
        Restart-Computer -Force
    } else {
        Write-Log 'El usuario decidió no reiniciar Windows por ahora.' 'INFO'
    }
}

#endregion Ejecución
