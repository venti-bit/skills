# Samba AD DC (Linux)

Контроллер домена на Samba (роль AD DC). Команды выполняются с правами root на
DC.

## Сброс пароля пользователя

```bash
# Сбросить пароль (запросит интерактивно)
samba-tool user setpassword <user>

# Задать и потребовать смену при следующем входе
samba-tool user setpassword <user> --must-change-at-next-login

# Разблокировать и включить учётку
samba-tool user enable <user>
# В новых версиях для снятия блокировки по неудачным входам:
samba-tool user unlock <user>
```

Указать конкретный DC:

```bash
samba-tool user setpassword <user> -H ldap://<dc01.domain.local>
```

## Администратор домена

Встроенный `Administrator` сбрасывается так же:

```bash
samba-tool user setpassword Administrator
```

Если утерян пароль Administrator и нет другой учётки Domain Admins, но есть
root на DC, пароль задаётся той же командой `samba-tool user setpassword` —
локального root на DC достаточно, отдельный доменный пароль для этого не нужен.

## Диагностика

```bash
samba-tool user show <user>
samba-tool domain passwordsettings show        # политика паролей домена
pdbedit -L -v <user>                            # детали учётной записи
samba-tool processes                            # работает ли DC
```

Проверка репликации между DC:

```bash
samba-tool drs showrepl
samba-tool drs replicate <dest_dc> <src_dc> <NC>
```

## Время

Kerberos чувствителен к времени: убедись, что на DC и клиентах работает NTP/chrony
и расхождение < 5 минут (`chronyc tracking` / `timedatectl`).

## Krbtgt в Samba

Для ротации krbtgt используй официальный скрипт из поставки Samba
(`samba_kcc` не для этого; применяется скрипт `New-KrbtgtKeys`-эквивалент из
wiki Samba). Делай только при компрометации/плановой ротации, по процедуре с
двумя сменами и паузой.
