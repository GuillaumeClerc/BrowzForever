@echo off
chcp 65001 >nul
rem Pour tester une version du client AVANT de la publier : remplace le client installe par BrowzClient.exe de ce dossier.
rem (Lancer l'exe de dist ou de ce dossier ouvre seulement le client deja installe.)
cd /d "%~dp0"
set "INST=%LOCALAPPDATA%\BrowzForever\Client\BrowzClient.exe"
if not exist "BrowzClient.exe" (
  echo ERREUR : BrowzClient.exe absent, lance d'abord "Construire l'exe.bat".
  pause
  exit /b 1
)
taskkill /im BrowzClient.exe /f >nul 2>&1
set /a tries=0
:wait
tasklist /fi "imagename eq BrowzClient.exe" 2>nul | find /i "BrowzClient.exe" >nul
if errorlevel 1 goto copy
set /a tries+=1
if %tries% geq 30 (
  echo ERREUR : BrowzClient est encore ouvert. Ferme-le dans le Gestionnaire des taches puis relance ce fichier.
  pause
  exit /b 1
)
timeout /t 1 /nobreak >nul
goto wait
:copy
copy /y "BrowzClient.exe" "%INST%" >nul
fc /b "BrowzClient.exe" "%INST%" >nul
if errorlevel 1 (
  echo ERREUR : le client installe n'a pas ete remplace. Relance ce fichier.
  pause
  exit /b 1
)
start "" "%INST%"
echo OK : le client installe est maintenant celui de ce dossier, il est relance.
pause
