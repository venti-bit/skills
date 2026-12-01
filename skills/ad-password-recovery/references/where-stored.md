# Где хранятся доменные имена и пароли

Справка для понимания, что именно восстанавливается и почему пароль можно
только **сбросить**, а не «узнать».

## База каталога на контроллере домена (AD DS)

На каждом DC:

| Что | Путь по умолчанию | Содержимое |
|-----|-------------------|-----------|
| База каталога | `C:\Windows\NTDS\ntds.dit` | все объекты домена: пользователи, их имена (`sAMAccountName`, `userPrincipalName`), группы, компьютеры, OU — и **хеши паролей** |
| Журналы транзакций | `C:\Windows\NTDS\edb*.log`, `edb.chk` | ESE/Jet-транзакции базы |
| SYSVOL | `C:\Windows\SYSVOL` | политики (GPO), logon-скрипты — **не** пароли |

`ntds.dit` — база Extensible Storage Engine (ESE/Jet). Имена и атрибуты учёток
читаются штатно через LDAP (`Get-ADUser`). Файл **реплицируется** между всеми DC
домена, поэтому единая точка отказа — весь набор DC, а не один сервер.

Точные пути на конкретном DC:

```cmd
reg query "HKLM\SYSTEM\CurrentControlSet\Services\NTDS\Parameters" /v "DSA Database file"
reg query "HKLM\SYSTEM\CurrentControlSet\Services\NTDS\Parameters" /v "Database log files path"
```

## Как хранятся пароли

Паролей в открытом виде в AD **нет**. Хранятся необратимые производные внутри
`ntds.dit`:

| Атрибут | Что это |
|---------|---------|
| `unicodePwd` | **NT-хеш** = `MD4(UTF-16LE(пароль))`, без соли. Используется при входе, в NTLM и как ключ RC4 для Kerberos |
| `ntPwdHistory` | история предыдущих NT-хешей (запрет повтора паролей) |
| `supplementalCredentials` | ключи Kerberos (AES128/AES256 и др.), сгенерированные от пароля |
| `dBCSPwd` | **LM-хеш** — устаревший, по умолчанию давно отключён |

Содержимое чувствительных атрибутов дополнительно зашифровано **ключом PEK
(Password Encryption Key)**, который сам защищён `BOOTKEY`/SYSKEY из куста
реестра `SYSTEM`. Поэтому для offline-доступа к хешам нужны одновременно
`ntds.dit` **и** `SYSTEM`-куст — защищай их вместе.

### Следствие для восстановления

NT-хеш несолёный и необратимый — пароль **невозможно расшифровать**, его можно
только **сбросить** (см. `user-reset.md`). Отсюда же риски: копия `ntds.dit` +
`SYSTEM` позволяет offline-перебор и pass-the-hash, поэтому эти файлы — самый
критичный актив домена. Храни резервные копии System State с тем же уровнем
защиты, что и сам DC.

## Связанные хранилища

| Хранилище | Где | Примечание |
|-----------|-----|-----------|
| Локальные учётки (не доменные) | `C:\Windows\System32\config\SAM` | хеши локальных пользователей хоста |
| Пароль **DSRM** | локальный SAM каждого DC | **не реплицируется**; используется в сценарии 3 |
| Кэш доменных входов | куст реестра `HKLM\SECURITY` (MS-CACHE v2) | вход без связи с DC; тоже хеши |
| GMSA/сервисные | атрибут `msDS-ManagedPassword` в AD | пароль выдаётся только разрешённым хостам, ротация автоматическая |
| Доверительные пароли | объекты `trustedDomain` в `ntds.dit` | между доменами/лесами |

## Samba AD (Linux DC)

| Что | Путь по умолчанию |
|-----|-------------------|
| База каталога | `/var/lib/samba/private/sam.ldb` (+ файлы `sam.ldb.d/`) |
| Конфигурация | `/etc/samba/smb.conf` |
| Kerberos keytab | `/var/lib/samba/private/secrets.keytab`, `secrets.ldb` |

Хеши паролей лежат в LDB-базе; принцип тот же — только сброс
(`samba-tool user setpassword`), см. `samba-ad.md`.

## Как посмотреть имена (легально, с правами администратора)

```powershell
# Имена и основные атрибуты пользователей
Get-ADUser -Filter * -Properties sAMAccountName, userPrincipalName, DistinguishedName |
  Select sAMAccountName, userPrincipalName, DistinguishedName

# Структура имён домена
Get-ADDomain | Select DNSRoot, NetBIOSName, DistinguishedName
```

Атрибуты с хешами (`unicodePwd`, `supplementalCredentials`) через обычный LDAP
**не читаются** — они доступны только внутренним процессам DC и защищены PEK.

## Резервное копирование и целостность

- Делай регулярный **System State** (или bare-metal) бэкап DC — именно он
  восстанавливает `ntds.dit`, реестр и SYSVOL (см. `privileged-recovery.md` §4).
- Проверяй целостность базы при подозрении на повреждение:
  ```cmd
  ntdsutil "activate instance ntds" "files" "integrity" q q
  ```
  (выполняется при остановленной службе AD DS / в DSRM).
- Защищай резервные копии и снапшоты DC так же строго, как сами DC: копия базы =
  копия всех хешей домена.
