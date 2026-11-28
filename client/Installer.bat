@echo off
chcp 65001 >nul
rem Browz Forever Companion : installe le client pont (BrowzClient.exe) et le lance a chaque demarrage du PC.
rem Mets ce fichier dans le meme dossier que BrowzClient.exe (et config.json / etat.json si tu les as deja).
cd /d "%~dp0"
if not exist "BrowzClient.exe" (
  echo BrowzClient.exe est introuvable dans ce dossier.
  pause
  exit /b 1
)
set "DEST=%LOCALAPPDATA%\BrowzForever\Client"
taskkill /im BrowzClient.exe /f >nul 2>&1
if not exist "%DEST%" mkdir "%DEST%"
copy /y "BrowzClient.exe" "%DEST%\BrowzClient.exe" >nul
if exist "browz.ico" copy /y "browz.ico" "%DEST%\browz.ico" >nul
if exist "config.json" if not exist "%DEST%\config.json" copy /y "config.json" "%DEST%\config.json" >nul
if exist "etat.json" if not exist "%DEST%\etat.json" copy /y "etat.json" "%DEST%\etat.json" >nul
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Startup')+'\Browz Forever.lnk'); $s.TargetPath='%DEST%\BrowzClient.exe'; $s.WorkingDirectory='%DEST%'; $s.Description='Browz Forever - client pont'; $s.Save()"
rem raccourci sur le bureau : fenetre Browz Forever Companion (reglages, etat du client, mises a jour)
powershell -NoProfile -Command "$d=[Environment]::GetFolderPath('Desktop'); Get-ChildItem -LiteralPath $d -Filter 'Browz Forever - r*glages.lnk' | Remove-Item -ErrorAction SilentlyContinue; $s=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $d 'Browz Forever Companion.lnk')); $s.TargetPath='%DEST%\BrowzClient.exe'; $s.Arguments='--config'; $s.WorkingDirectory='%DEST%'; $s.Description='Browz Forever Companion'; if (Test-Path '%DEST%\browz.ico') { $s.IconLocation='%DEST%\browz.ico' }; $s.Save()"
rem rafraichit le cache des icones de Windows (sinon l ancienne icone reste affichee)
ie4uinit.exe -show >nul 2>&1
start "" "%DEST%\BrowzClient.exe" --config
echo.
echo Browz Forever Companion installe dans %DEST%
echo Il se lancera tout seul a chaque demarrage du PC (aucune fenetre).
echo Journal : %DEST%\browz_client.log
echo Reglages et etat du client : raccourci « Browz Forever Companion » sur le bureau.
pause
