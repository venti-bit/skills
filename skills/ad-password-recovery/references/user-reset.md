# Сброс пароля при наличии рабочего администратора

Это штатный, наименее инвазивный путь. Подходит для сценариев 1, 2, 7.

## 1. Графический интерфейс (ADUC)

1. `dsa.msc` → найти пользователя (ПКМ на домене → *Find*).
2. ПКМ → **Reset Password…**
3. Отметить *User must change password at next logon* (для обычных
   пользователей) и *Unlock the user's account*, если он заблокирован.

Через Active Directory Administrative Center (`dsac.exe`) — плитка
*Reset Password*.

## 2. PowerShell (модуль ActiveDirectory, RSAT)

```powershell
Import-Module ActiveDirectory

# Сброс пароля (ввод скрыт)
$new = Read-Host -AsSecureString "Новый пароль"
Set-ADAccountPassword -Identity <user> -Reset -NewPassword $new

# Разблокировать и потребовать смену при входе
Unlock-ADAccount -Identity <user>
Set-ADUser -Identity <user> -ChangePasswordAtLogon $true

# Включить, если аккаунт отключён
Enable-ADAccount -Identity <user>
```

Указать конкретный DC, чтобы не ждать репликации:

```powershell
Set-ADAccountPassword -Identity <user> -Reset -NewPassword $new -Server <dc01.domain.local>
```

### Диагностика

```powershell
Get-ADUser <user> -Properties LockedOut, Enabled, PasswordExpired, PasswordLastSet, BadLogonCount, LastBadPasswordAttempt, AccountExpirationDate

# Источник блокировки ищется на PDC Emulator по событию 4740
$pdc = (Get-ADDomain).PDCEmulator
Get-WinEvent -ComputerName $pdc -FilterHashtable @{LogName='Security'; Id=4740} -MaxEvents 50 |
  Where-Object { $_.Properties[0].Value -eq '<user>' } |
  Select-Object TimeCreated, @{n='CallerComputer';e={$_.Properties[1].Value}}

# Политика паролей, применённая к пользователю
Get-ADUserResultantPasswordPolicy <user>
Get-ADDefaultDomainPasswordPolicy
```

## 3. Командная строка (без RSAT)

```cmd
net user <user> * /domain
net user <user> /active:yes /domain
```

`*` запрашивает пароль без вывода на экран. Команда идёт на PDC Emulator.

Через `dsmod`:

```cmd
dsmod user "CN=<user>,OU=Users,DC=domain,DC=local" -pwd * -mustchpwd yes
```

## 4. Сброс пароля другого администратора

Если утерян пароль одного админа, но доступен другой член **Domain Admins /
Enterprise Admins** — сброс выполняется так же, как в п. 2.

Особенности:

- Учётки в защищённых группах (Domain Admins, Administrators и др.) защищены
  **AdminSDHolder**: делегированные helpdesk-права на них не действуют, сброс
  выполняет только член привилегированных групп.
- Членство в **Protected Users** запрещает NTLM и кэширование — после сброса
  вход только через Kerberos.
- Для встроенного `Administrator` (RID 500) проверь, что учётка включена:
  `Get-ADUser -Filter 'SID -like "*-500"' -Properties Enabled`.

Кто имеет право сбрасывать пароли в OU:

```powershell
(Get-Acl "AD:OU=Users,DC=domain,DC=local").Access |
  Where-Object { $_.ObjectType -eq '00299570-246d-11d0-a768-00aa006e0529' } |  # User-Force-Change-Password
  Select-Object IdentityReference, ActiveDirectoryRights, AccessControlType
```

## 5. Гибрид с Microsoft Entra ID

- **SSPR + Password Writeback** (Entra Connect / Cloud Sync): пользователь
  сбрасывает пароль на `https://aka.ms/sspr`, он записывается в локальный AD.
  Проверить: Entra admin center → Password reset → On-premises integration.
- Пароль облачного Global Administrator восстанавливается через SSPR для
  администраторов или через заранее созданный break-glass аккаунт.
- При Password Hash Sync хеш синхронизируется в AD за ~2 минуты; при
  PTA/федерации проверка идёт напрямую в локальный AD.

## 6. Проверка

```powershell
Get-ADUser <user> -Properties PasswordLastSet, LockedOut | Select Name, PasswordLastSet, LockedOut
repadmin /showobjmeta <dc01> "<DN пользователя>" | findstr /i "unicodePwd pwdLastSet"
```

Частые причины повторных блокировок после сброса: рассинхронизация времени на
клиенте (> 5 мин ломает Kerberos) и устаревшие сохранённые учётные данные
(Credential Manager, мапленные диски, мобильная почта, запланированные задачи,
службы, работающие от имени пользователя).
