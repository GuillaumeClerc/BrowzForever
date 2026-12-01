@echo off
chcp 65001 >nul
rem Browz Forever Companion : fabrique BrowzClient.exe (un seul fichier, sans fenetre, sans Python chez les officiers).
rem A lancer une fois par Bellock apres chaque mise a jour du client. Il faut Python (py) sur ce PC.
cd /d "%~dp0"
echo Installation de PyInstaller...
py -m pip install --user --upgrade pyinstaller pillow pystray
if errorlevel 1 goto err
rem icone de la banque mobile (comme l addon) et nom/version affiches par Windows
py preparer_exe.py
if errorlevel 1 goto err
echo Fabrication de BrowzClient.exe...
py -m PyInstaller --onefile --noconsole --clean --name BrowzClient --icon browz.ico --add-data "browz.ico;." --add-data "browz.png;." --version-file version_info.txt --hidden-import pystray._win32 browz_client.py
if errorlevel 1 goto err
rem le client qui tourne bloque le remplacement de l exe : on le ferme (il est relance a la fin),
rem puis on attend qu il soit vraiment ferme et que l exe se laisse remplacer (on verifie chaque seconde, 30 fois au plus)
taskkill /im BrowzClient.exe /f >nul 2>&1
set /a tries=0
:replace
tasklist /fi "imagename eq BrowzClient.exe" 2>nul | find /i "BrowzClient.exe" >nul
if not errorlevel 1 goto notyet
copy /y "dist\BrowzClient.exe" "BrowzClient.exe" >nul 2>&1
if not errorlevel 1 goto replaced
:notyet
set /a tries+=1
if %tries% geq 30 (
  echo.
  echo ERREUR : impossible de remplacer BrowzClient.exe dans ce dossier. Il est sans doute encore ouvert :
  echo ferme BrowzClient dans le Gestionnaire des taches, puis relance ce fichier.
  pause
  exit /b 1
)
timeout /t 1 /nobreak >nul
goto replace
:replaced
fc /b "dist\BrowzClient.exe" "BrowzClient.exe" >nul
if errorlevel 1 (
  echo.
  echo ERREUR : BrowzClient.exe n a pas ete remplace par la nouvelle version. Relance ce fichier.
  pause
  exit /b 1
)
rmdir /s /q build 2>nul
del /q BrowzClient.spec 2>nul
if exist "signature_privee.json" (
  py signer.py BrowzClient.exe
  if errorlevel 1 goto err
) else (
  echo ATTENTION : signature_privee.json absent, BrowzClient.exe n est pas signe : les clients refuseront la mise a jour.
)
rem relance le client installe (celui du demarrage du PC) : il se mettra a jour tout seul apres la release
if exist "%LOCALAPPDATA%\BrowzForever\Client\BrowzClient.exe" start "" "%LOCALAPPDATA%\BrowzForever\Client\BrowzClient.exe"
echo.
echo OK : BrowzClient.exe et BrowzClient.exe.sig sont prets dans ce dossier.
echo Release GitHub : etiquette client-vNN, joindre LES DEUX fichiers (BrowzClient.exe et BrowzClient.exe.sig).
pause
exit /b 0
:err
echo.
echo ERREUR pendant la fabrication. Envoie une capture de cette fenetre a Claude.
pause
exit /b 1
