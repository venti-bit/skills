#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Безопасный сброс пароля доменного пользователя для администратора AD.

.DESCRIPTION
    Генерирует криптостойкий временный пароль, сбрасывает его для указанной
    учётной записи, при необходимости разблокирует аккаунт и требует смену
    пароля при следующем входе. Сам пароль НЕ пишется в журнал — он только
    выводится один раз в консоль для безопасной передачи пользователю через
    доверенный канал. Все действия записываются в журнал изменений.

    Предназначен для администратора, управляющего данной инфраструктурой,
    или для работы по заявке с разрешения владельца системы.

.PARAMETER Identity
    SamAccountName, DN, GUID или SID учётной записи.

.PARAMETER Unlock
    Снять блокировку учётной записи.

.PARAMETER ChangeAtLogon
    Потребовать смену пароля при следующем входе (рекомендуется для обычных
    пользователей; не используйте для сервисных учёток).

.PARAMETER Enable
    Включить учётную запись, если она отключена.

.PARAMETER Length
    Длина генерируемого пароля (по умолчанию 20, минимум 16).

.PARAMETER Server
    Конкретный контроллер домена (ускоряет применение, минуя репликацию).

.PARAMETER Ticket
    Номер заявки/инцидента для журнала.

.PARAMETER LogPath
    Файл журнала действий (по умолчанию .\ad-password-recovery.log).

.EXAMPLE
    .\Reset-DomainUserPassword.ps1 -Identity jdoe -Unlock -ChangeAtLogon -Ticket INC-1234
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Identity,

    [switch]$Unlock,
    [switch]$ChangeAtLogon,
    [switch]$Enable,

    [ValidateRange(16, 128)]
    [int]$Length = 20,

    [string]$Server,

    [string]$Ticket,

    [string]$LogPath = (Join-Path -Path (Get-Location) -ChildPath 'ad-password-recovery.log')
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

function Write-AuditLog {
    param([string]$Message)
    $line = '{0}  user={1}  by={2}  ticket={3}  {4}' -f (Get-Date -Format 'u'),
        $resolvedName, $env:USERNAME, ($Ticket ? $Ticket : '-'), $Message
    Add-Content -Path $LogPath -Value $line
}

function New-StrongPassword {
    param([int]$Len)
    # По одному символу каждой категории, остальное — случайно; затем перемешать.
    $lower = 'abcdefghijkmnpqrstuvwxyz'
    $upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $digit = '23456789'
    $spec  = '!@#$%^&*()-_=+[]{}'
    $all   = ($lower + $upper + $digit + $spec).ToCharArray()

    $bytes = [byte[]]::new($Len * 4)
    [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)

    $chars = [System.Collections.Generic.List[char]]::new()
    $chars.Add($lower[(Get-Random -Maximum $lower.Length)])
    $chars.Add($upper[(Get-Random -Maximum $upper.Length)])
    $chars.Add($digit[(Get-Random -Maximum $digit.Length)])
    $chars.Add($spec[(Get-Random -Maximum $spec.Length)])
    for ($i = $chars.Count; $i -lt $Len; $i++) {
        $idx = [BitConverter]::ToUInt32($bytes, $i * 4) % $all.Length
        $chars.Add($all[$idx])
    }
    # Перемешивание (Fisher–Yates)
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {
        $j = Get-Random -Maximum ($i + 1)
        $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
    }
    -join $chars
}

# --- Разрешение учётной записи ---
$getParams = @{ Identity = $Identity; Properties = 'LockedOut','Enabled','DistinguishedName' }
if ($Server) { $getParams.Server = $Server }
$user = Get-ADUser @getParams
$resolvedName = $user.SamAccountName

Write-Host "Учётная запись: $($user.DistinguishedName)" -ForegroundColor Cyan
Write-Host "Enabled=$($user.Enabled)  LockedOut=$($user.LockedOut)" -ForegroundColor Cyan

if (-not $PSCmdlet.ShouldProcess($resolvedName, 'Сброс пароля доменной учётной записи')) {
    return
}

# --- Генерация и установка пароля ---
$plain  = New-StrongPassword -Len $Length
$secure = ConvertTo-SecureString -String $plain -AsPlainText -Force

# Общие параметры (DN + опциональный сервер) для всех вызовов
$common = @{ Identity = $user.DistinguishedName }
if ($Server) { $common.Server = $Server }

Set-ADAccountPassword @common -Reset -NewPassword $secure
Write-AuditLog 'password reset'

if ($Enable)        { Enable-ADAccount @common;                               Write-AuditLog 'account enabled' }
if ($Unlock)        { Unlock-ADAccount @common;                               Write-AuditLog 'account unlocked' }
if ($ChangeAtLogon) { Set-ADUser @common -ChangePasswordAtLogon $true;        Write-AuditLog 'change-at-logon set' }

# --- Вывод (пароль показывается один раз, в журнал не пишется) ---
Write-Host ''
Write-Host 'Готово. Передайте пароль пользователю через доверенный канал и не сохраняйте его в открытом виде:' -ForegroundColor Green
Write-Host ''
Write-Host "    $plain" -ForegroundColor Yellow
Write-Host ''
Write-Host "Журнал действий: $LogPath" -ForegroundColor DarkGray

# Очистка переменной с паролем
$plain = $null
[System.GC]::Collect()
