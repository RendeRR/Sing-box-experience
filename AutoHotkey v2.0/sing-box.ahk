#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

; Принудительно устанавливаем кодировку UTF-8 для логов
FileEncoding "UTF-8"

; Запрос прав администратора
if not A_IsAdmin {
    Run('*RunAs "' A_ScriptFullPath '"')
    ExitApp
}

; --- Настройки путей ---
SingBoxExe := "C:\sing-box\sing-box.exe"
ConfigDir  := "C:\sing-box"
ConfigFile := "config.json"
LogFile    := "C:\sing-box\logs\ahk_debug.log"

; --- Ваши иконки ---
IconOn  := A_ScriptDir "\icon_on.ico"
IconOff := A_ScriptDir "\icon_off.ico"

Global IsUpdating := false
Global WasRunningBeforeUpdate := false

; --- Получение версии ---
RefreshVersion() {
    global SingBoxExe
    version := "sing-box"
    try {
        RunWait(A_ComSpec ' /c ""' SingBoxExe '" version > "' A_Temp '\sb_ver.txt""',, "Hide")
        versionText := FileRead(A_Temp "\sb_ver.txt")
        version := StrSplit(versionText, "`n")[1]
    }
    return version
}

SBVersion := RefreshVersion()

Tray := A_TrayMenu
Global LastState := -1
Global LastVersion := ""

SetTimer(UpdateMenu, 1000)
UpdateMenu()

; --- Логика обновления меню ---
UpdateMenu() {
    Global LastState, LastVersion
    currentState := ProcessExist("sing-box.exe") ? 1 : 0

    ; Перестраиваем меню не только при смене статуса, но и при смене версии,
    ; иначе новая версия после обновления так и не появится в трее
    if (currentState == LastState && SBVersion == LastVersion)
        return

    LastState := currentState
    LastVersion := SBVersion
    Tray.Delete()

    if (currentState) {
        if FileExist(IconOn)
            TraySetIcon(IconOn)

        ; Пункт меню активен, клик ничего не делает
        Tray.Add("Статус: Подключен", (*) => "")
        if FileExist(IconOn)
            Tray.SetIcon("Статус: Подключен", IconOn)

        Tray.Add("Отключить VPN", ToggleVPN)
    } else {
        if FileExist(IconOff)
            TraySetIcon(IconOff)

        ; Пункт меню активен, клик ничего не делает
        Tray.Add("Статус: Отключен", (*) => "")
        if FileExist(IconOff)
            Tray.SetIcon("Статус: Отключен", IconOff)

        Tray.Add("Включить VPN", ToggleVPN)
    }

    Tray.Add() ; Разделитель

    ; Версию можно оставить заблокированной, там нет иконки
    Tray.Add(SBVersion, (*) => "")
    Tray.Disable(SBVersion)

    Tray.Add("Обновить sing-box", UpdateSingBox)
    if (IsUpdating)
        Tray.Disable("Обновить sing-box")

    Tray.Add() ; Разделитель

    Tray.Add("Выход", QuitApp)
}

; --- Обновление sing-box ---
; Проверяет последний релиз на GitHub (SagerNet/sing-box),
; скачивает windows-amd64 / windows-arm64 zip под архитектуру,
; останавливает sing-box, заменяет exe (старый -> sing-box.exe.bak)
; и запускает обратно, если он был запущен.
UpdateSingBox(*) {
    global IsUpdating, WasRunningBeforeUpdate, SBVersion, LastState
    global SingBoxExe, ConfigDir, ConfigFile, LogFile

    if (IsUpdating)
        return
    IsUpdating := true
    WasRunningBeforeUpdate := false
    ; Сразу заблокировать повторный клик (меню перестроится при следующем тике таймера)
    try Tray.Disable("Обновить sing-box")

    try {
        FileAppend(A_Now " - Проверка обновлений sing-box...`n", LogFile)
        TrayTip("Проверяю обновления sing-box...", "sing-box")

        procArch := EnvGet("PROCESSOR_ARCHITECTURE")
        archSuffix := (procArch = "ARM64") ? "windows-arm64" : "windows-amd64"

        jsonFile := A_Temp "\sb_latest.json"
        if FileExist(jsonFile)
            FileDelete(jsonFile)

        RunWait('curl.exe -s -L -A "sing-box-updater" "https://api.github.com/repos/SagerNet/sing-box/releases/latest" -o "' jsonFile '"',, "Hide")
        if !FileExist(jsonFile)
            throw Error("Не удалось получить информацию о релизе с GitHub (нет ответа API)")

        json := FileRead(jsonFile)
        if !RegExMatch(json, '"tag_name":\s*"v?([0-9]+\.[0-9]+\.[0-9]+[^"]*)"', &mLatest)
            throw Error("Не удалось распознать tag_name в ответе GitHub API")
        latest := mLatest[1]
        latestNum := latest
        if RegExMatch(latest, '(\d+\.\d+\.\d+)', &mLn)
            latestNum := mLn[1]

        currentNum := ""
        if RegExMatch(SBVersion, '(\d+\.\d+\.\d+)', &mCur)
            currentNum := mCur[1]

        FileAppend(A_Now " - Текущая: " currentNum ", последняя: " latestNum "`n", LogFile)

        if (currentNum != "" && latestNum = currentNum) {
            TrayTip("Установлена последняя версия: " latestNum, "sing-box")
            FileAppend(A_Now " - Обновление не требуется`n", LogFile)
            return
        }

        if !RegExMatch(json, '"browser_download_url":\s*"([^"]*' archSuffix '\.zip)"', &mUrl)
            throw Error("Не найден ассет " archSuffix ".zip в последнем релизе")
        url := mUrl[1]

        ; Останавливаем перед заменой exe
        WasRunningBeforeUpdate := ProcessExist("sing-box.exe") ? true : false
        if (WasRunningBeforeUpdate) {
            FileAppend(A_Now " - Останавливаем sing-box перед обновлением...`n", LogFile)
            ProcessClose("sing-box.exe")
            ProcessWaitClose("sing-box.exe", 5)
        }

        zipFile := A_Temp "\sing-box-update.zip"
        extractDir := A_Temp "\sing-box-update"
        if FileExist(zipFile)
            FileDelete(zipFile)
        if DirExist(extractDir)
            DirDelete(extractDir, true)

        TrayTip("Скачиваю sing-box " latestNum "...", "sing-box")
        FileAppend(A_Now " - Скачивание: " url "`n", LogFile)
        RunWait('curl.exe -s -L -o "' zipFile '" "' url '"',, "Hide")
        if !FileExist(zipFile)
            throw Error("Не удалось скачать архив")

        DirCreate(extractDir)
        RunWait("powershell -NoProfile -Command `"Expand-Archive -LiteralPath '" zipFile "' -DestinationPath '" extractDir "' -Force`"",, "Hide")

        ; В zip exe лежит НЕ в корне, а во вложенной папке:
        ; sing-box-<версия>-windows-amd64\sing-box.exe — ищем рекурсивно
        newExe := ""
        Loop Files extractDir "\sing-box.exe", "R" {
            newExe := A_LoopFileFullPath
            break
        }
        if (newExe = "") {
            FileAppend(A_Now " - Содержимое распаковки:`n", LogFile)
            Loop Files extractDir "\*", "R" {
                FileAppend("    " A_LoopFileFullPath "`n", LogFile)
            }
            throw Error("В архиве не найден sing-box.exe")
        }
        FileAppend(A_Now " - Найден новый exe: " newExe "`n", LogFile)

        ; libcronet.dll — спутник exe в том же архиве, тоже ищем рекурсивно.
        ; В старых релизах её могло не быть — тогда просто пропускаем.
        newDll := ""
        Loop Files extractDir "\libcronet.dll", "R" {
            newDll := A_LoopFileFullPath
            break
        }
        if (newDll != "")
            FileAppend(A_Now " - Найдена новая dll: " newDll "`n", LogFile)

        ; Бэкап старого и замена
        bakFile := SingBoxExe ".bak"
        if FileExist(bakFile)
            FileDelete(bakFile)
        if FileExist(SingBoxExe)
            FileMove(SingBoxExe, bakFile)

        ; Сначала dll, потом exe — обе рядом, в папке exe
        dllTarget := ""
        dllBak := ""
        if (newDll != "") {
            SplitPath(SingBoxExe, , &exeDir)
            dllTarget := exeDir "\libcronet.dll"
            dllBak := dllTarget ".bak"
            if FileExist(dllBak)
                FileDelete(dllBak)
            if FileExist(dllTarget)
                FileMove(dllTarget, dllBak)
            try {
                FileMove(newDll, dllTarget)
            } catch as dllErr {
                if FileExist(dllBak)
                    FileMove(dllBak, dllTarget)
                ; exe ещё не тронут (только убран в .bak) — возвращаем его
                if FileExist(bakFile)
                    FileMove(bakFile, SingBoxExe)
                throw Error("Не удалось заменить libcronet.dll: " dllErr.Message)
            }
            FileAppend(A_Now " - libcronet.dll обновлена`n", LogFile)
        } else {
            FileAppend(A_Now " - libcronet.dll в архиве нет, пропускаю`n", LogFile)
        }

        try {
            FileMove(newExe, SingBoxExe)
        } catch as moveErr {
            ; Откат на бэкап (и dll тоже, если её уже заменили)
            if (dllTarget != "" && dllBak != "" && FileExist(dllBak)) {
                try FileDelete(dllTarget)
                FileMove(dllBak, dllTarget)
            }
            if FileExist(bakFile)
                FileMove(bakFile, SingBoxExe)
            throw Error("Не удалось заменить exe: " moveErr.Message)
        }

        ; Чистка временных файлов
        try FileDelete(zipFile)
        try DirDelete(extractDir, true)
        try FileDelete(jsonFile)

        SBVersion := RefreshVersion()
        FileAppend(A_Now " - Обновлено до " SBVersion "`n", LogFile)
        TrayTip("sing-box обновлён: " SBVersion, "sing-box")
    } catch as err {
        FileAppend(A_Now " - ОШИБКА обновления: " err.Message "`n", LogFile)
        MsgBox("Ошибка обновления sing-box:`n" err.Message, "sing-box", "Icon!")
    } finally {
        IsUpdating := false
        if (WasRunningBeforeUpdate && !ProcessExist("sing-box.exe")) {
            try Run('"' SingBoxExe '" run -c "' ConfigFile '"', ConfigDir, "Hide")
        }
        ; Сбросить состояние меню, чтобы сразу показать новую версию
        LastState := -1
        UpdateMenu()
    }
}

; --- Логика переключения ---
ToggleVPN(*) {
    if ProcessExist("sing-box.exe") {
        FileAppend(A_Now " - Останавливаем процесс...`n", LogFile)
        ProcessClose("sing-box.exe")
    } else {
        FileAppend(A_Now " - Пытаемся запустить...`n", LogFile)
        try {
            Run('"' SingBoxExe '" run -c "' ConfigFile '"', ConfigDir, "Hide")
            FileAppend(A_Now " - Команда Run отправлена успешно`n", LogFile)
        } catch as err {
            FileAppend(A_Now " - ОШИБКА AHK: " err.Message "`n", LogFile)
        }
    }
    UpdateMenu()
}

QuitApp(*) {
    if ProcessExist("sing-box.exe") {
        ProcessClose("sing-box.exe")
    }
    ExitApp()
}
